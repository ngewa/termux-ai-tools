"""Synchronization Engine: deduplicated queue, retries, crash recovery, Git reconciliation, and consistency validation."""

from __future__ import annotations

import json
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any

from .config import get_project_dir
from .db import brain_lock, get_intelligence_conn, get_registry_conn, transaction
from .discovery import discover_and_register, get_git_info, resolve_project, utc_now
from .intelligence import index_project, index_single_file
from .memory import (
    initialize_project_memory,
    sync_intelligence_to_memory,
    update_project_memory,
    validate_memory,
)


def _save_sync_state(project_id: str, state: dict[str, Any]) -> None:
    p = get_project_dir(project_id) / "sync_state.json"
    tmp = p.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(state, indent=2), encoding="utf-8")
    tmp.replace(p)


def enqueue_event(
    project_id: str,
    event_type: str,
    file_path: str = "",
    old_path: str = "",
) -> int | None:
    """Enqueue a change event with deduplication for pending jobs."""
    now = utc_now()
    with brain_lock("queue"):
        conn = get_registry_conn()
        try:
            existing = conn.execute(
                """
                SELECT id FROM sync_queue
                WHERE project_id = ? AND event_type = ? AND file_path = ? AND status = 'pending'
                """,
                (project_id, event_type, file_path),
            ).fetchone()
            if existing:
                return int(existing["id"])
            with transaction(conn):
                cur = conn.execute(
                    """
                    INSERT INTO sync_queue (
                        project_id, event_type, file_path, old_path,
                        status, attempts, max_retries, created_at, updated_at, next_retry_at
                    ) VALUES (?, ?, ?, ?, 'pending', 0, 3, ?, ?, ?)
                    """,
                    (project_id, event_type, file_path, old_path, now, now, now),
                )
                return int(cur.lastrowid)
        finally:
            conn.close()


def recover_crashed_jobs() -> int:
    """Reset any jobs left in 'processing' state after a crash back to 'pending'."""
    now = utc_now()
    with brain_lock("queue"):
        conn = get_registry_conn()
        try:
            with transaction(conn):
                cur = conn.execute(
                    "UPDATE sync_queue SET status = 'pending', updated_at = ? WHERE status = 'processing'",
                    (now,),
                )
                return cur.rowcount
        finally:
            conn.close()


def process_queue(limit: int = 50) -> dict[str, Any]:
    """Process pending and retryable jobs from sync_queue."""
    now = utc_now()
    processed = 0
    failed = 0

    with brain_lock("queue"):
        conn = get_registry_conn()
        try:
            rows = conn.execute(
                """
                SELECT * FROM sync_queue
                WHERE status = 'pending' AND (next_retry_at = '' OR next_retry_at <= ?)
                ORDER BY id ASC
                LIMIT ?
                """,
                (now, limit),
            ).fetchall()
            if not rows:
                return {"processed": 0, "failed": 0}
            job_ids = [r["id"] for r in rows]
            with transaction(conn):
                placeholders = ",".join("?" for _ in job_ids)
                conn.execute(
                    f"UPDATE sync_queue SET status = 'processing', updated_at = ? WHERE id IN ({placeholders})",
                    [now, *job_ids],
                )
        finally:
            conn.close()

    for row in rows:
        job = dict(row)
        jid = job["id"]
        pid = job["project_id"]
        try:
            proj = resolve_project(pid)
            root = Path(proj["canonical_path"])
            etype = job["event_type"]
            if etype in {"file_created", "file_modified", "file_deleted"} and job["file_path"]:
                index_single_file(pid, root, job["file_path"])
                sync_intelligence_to_memory(pid)
            elif etype == "file_renamed" and job["file_path"]:
                if job["old_path"]:
                    index_single_file(pid, root, job["old_path"])
                index_single_file(pid, root, job["file_path"])
                sync_intelligence_to_memory(pid)
            else:
                sync_project(pid, full=False)

            with brain_lock("queue"):
                conn = get_registry_conn()
                try:
                    with transaction(conn):
                        conn.execute(
                            "UPDATE sync_queue SET status = 'done', updated_at = ? WHERE id = ?",
                            (utc_now(), jid),
                        )
                finally:
                    conn.close()
            processed += 1
        except Exception as exc:
            failed += 1
            attempts = job["attempts"] + 1
            new_status = "failed" if attempts >= job["max_retries"] else "pending"
            backoff_sec = 5 * (2 ** attempts)
            next_retry = (datetime.now(timezone.utc) + timedelta(seconds=backoff_sec)).isoformat()
            with brain_lock("queue"):
                conn = get_registry_conn()
                try:
                    with transaction(conn):
                        conn.execute(
                            """
                            UPDATE sync_queue
                            SET status = ?, attempts = ?, last_error = ?, updated_at = ?, next_retry_at = ?
                            WHERE id = ?
                            """,
                            (new_status, attempts, str(exc)[:500], utc_now(), next_retry, jid),
                        )
                finally:
                    conn.close()

    return {"processed": processed, "failed": failed}


def sync_project(project_ref: str | None = None, full: bool = False) -> dict[str, Any]:
    """Run full synchronization pipeline for a project: discovery -> intelligence -> memory -> validation."""
    started_at = utc_now()
    meta = discover_and_register(project_ref if project_ref and Path(str(project_ref)).exists() else resolve_project(project_ref)["canonical_path"])
    project_id = meta["project_id"]

    intel_res = index_project(project_id, full=full)
    if meta.get("is_new"):
        initialize_project_memory(project_id)
    else:
        sync_intelligence_to_memory(project_id)

    changes_count = intel_res.get("added", 0) + intel_res.get("updated", 0) + intel_res.get("deleted", 0)
    if changes_count > 0:
        update_project_memory(
            project_id,
            "change_history",
            f"Sync {started_at[:19]}",
            f"Added: {intel_res.get('added', 0)}, Updated: {intel_res.get('updated', 0)}, Deleted: {intel_res.get('deleted', 0)}, Symbols indexed: {intel_res.get('symbols_indexed', 0)}",
            fact_type="historical",
            confidence="high",
            verification_status="verified",
        )

    mem_val = validate_memory(project_id)
    finished_at = utc_now()

    with brain_lock("registry"):
        conn = get_registry_conn()
        try:
            with transaction(conn):
                conn.execute(
                    "UPDATE projects SET last_synced_at = ? WHERE project_id = ?",
                    (finished_at, project_id),
                )
                conn.execute(
                    """
                    INSERT INTO sync_history (
                        project_id, sync_type, files_processed, symbols_updated,
                        status, details, started_at, finished_at
                    ) VALUES (?, ?, ?, ?, 'success', ?, ?, ?)
                    """,
                    (
                        project_id,
                        "full" if full else "incremental",
                        changes_count,
                        intel_res.get("symbols_indexed", 0),
                        json.dumps({"stale_memory": mem_val.get("stale_count", 0)}),
                        started_at,
                        finished_at,
                    ),
                )
        finally:
            conn.close()

    state = {
        "project_id": project_id,
        "last_synced_at": finished_at,
        "git_branch": meta["git"].get("branch", ""),
        "git_head": meta["git"].get("head", ""),
        "last_index_result": intel_res,
        "memory_validation": mem_val,
    }
    _save_sync_state(project_id, state)
    return state


def reconcile_changes(project_ref: str | None = None) -> dict[str, Any]:
    """Reconcile Git state and filesystem fingerprints against stored index."""
    proj = resolve_project(project_ref)
    project_id = proj["project_id"]
    root = Path(proj["canonical_path"])
    git_now = get_git_info(root)
    branch_changed = git_now.get("branch", "") != proj.get("git_branch", "")
    head_changed = git_now.get("head", "") != proj.get("git_head", "")
    res = sync_project(project_id, full=False)
    res["branch_changed"] = branch_changed
    res["head_changed"] = head_changed
    return res


def validate_consistency(project_ref: str | None = None) -> dict[str, Any]:
    """Verify consistency between filesystem, intelligence.db, memory, and registry."""
    proj = resolve_project(project_ref)
    project_id = proj["project_id"]
    root = Path(proj["canonical_path"])
    issues: list[str] = []

    if not root.is_dir():
        issues.append(f"Project root missing: {root}")

    conn = get_intelligence_conn(project_id)
    try:
        rows = conn.execute("SELECT rel_path FROM files").fetchall()
        missing_on_disk = [r["rel_path"] for r in rows if not (root / r["rel_path"]).is_file()]
        if missing_on_disk:
            issues.append(f"{len(missing_on_disk)} indexed files missing on disk: {missing_on_disk[:5]}")
    finally:
        conn.close()

    mem_val = validate_memory(project_id)
    if mem_val.get("stale_count", 0) > 0:
        issues.append(f"{mem_val['stale_count']} stale memory entries detected")

    return {
        "project_id": project_id,
        "consistent": len(issues) == 0,
        "issues": issues,
        "memory_validation": mem_val,
    }


def get_sync_status(project_ref: str | None = None) -> dict[str, Any]:
    proj = resolve_project(project_ref)
    project_id = proj["project_id"]
    conn = get_registry_conn()
    try:
        pending = conn.execute(
            "SELECT COUNT(*) FROM sync_queue WHERE project_id = ? AND status = 'pending'",
            (project_id,),
        ).fetchone()[0]
        failed = conn.execute(
            "SELECT COUNT(*) FROM sync_queue WHERE project_id = ? AND status = 'failed'",
            (project_id,),
        ).fetchone()[0]
        history = conn.execute(
            "SELECT * FROM sync_history WHERE project_id = ? ORDER BY id DESC LIMIT 5",
            (project_id,),
        ).fetchall()
    finally:
        conn.close()

    state_file = get_project_dir(project_id) / "sync_state.json"
    state = json.loads(state_file.read_text()) if state_file.is_file() else {}
    return {
        "project_id": project_id,
        "name": proj["name"],
        "last_synced_at": proj.get("last_synced_at", ""),
        "pending_jobs": pending,
        "failed_jobs": failed,
        "recent_syncs": [dict(h) for h in history],
        "state": state,
    }
