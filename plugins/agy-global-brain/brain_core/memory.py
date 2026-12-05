"""Project Memory Engine: 9-category persistent memory, versioning, secret scrubbing, and freshness validation."""

from __future__ import annotations

import hashlib
import json
import shutil
from pathlib import Path
from typing import Any

from .config import get_project_dir, scrub_secrets
from .db import brain_lock, get_intelligence_conn
from .discovery import resolve_project, utc_now

MEMORY_CATEGORIES = {
    "project_profile": ("01_project_profile.md", "Project Profile"),
    "architecture": ("02_architecture.md", "Architecture Memory"),
    "technical_decisions": ("03_technical_decisions.md", "Technical Decisions"),
    "coding_conventions": ("04_coding_conventions.md", "Coding Conventions"),
    "database_knowledge": ("05_database_knowledge.md", "Database Knowledge"),
    "api_knowledge": ("06_api_knowledge.md", "API Knowledge"),
    "bug_solutions": ("07_bug_solutions.md", "Bug and Solution History"),
    "change_history": ("08_change_history.md", "Change History"),
    "constraints": ("09_constraints.md", "Project Constraints"),
}


def _memory_dir(project_id: str) -> Path:
    d = get_project_dir(project_id) / "memory"
    d.mkdir(parents=True, exist_ok=True)
    return d


def _history_dir(project_id: str) -> Path:
    d = get_project_dir(project_id) / "memory_history"
    d.mkdir(parents=True, exist_ok=True)
    return d


def _load_index(project_id: str) -> dict[str, Any]:
    idx_path = _memory_dir(project_id) / "memory_index.json"
    if idx_path.is_file():
        try:
            return json.loads(idx_path.read_text(encoding="utf-8"))
        except Exception:
            pass
    return {"version": 1, "entries": {}}


def _save_index(project_id: str, index: dict[str, Any]) -> None:
    idx_path = _memory_dir(project_id) / "memory_index.json"
    tmp_path = idx_path.with_suffix(".json.tmp")
    tmp_path.write_text(json.dumps(index, indent=2), encoding="utf-8")
    tmp_path.replace(idx_path)


def _render_category_md(project_id: str, category: str, index: dict[str, Any]) -> None:
    fname, heading = MEMORY_CATEGORIES[category]
    entries = [
        e for e in index["entries"].values()
        if e["category"] == category
    ]
    entries.sort(key=lambda x: (x.get("fact_type") != "current", x.get("updated_at", "")), reverse=False)

    lines = [f"# {heading}", ""]
    if not entries:
        lines.append("_No verified entries recorded yet._")
    else:
        for e in entries:
            badge = f"[{e['fact_type'].upper()} | {e['verification_status']} | conf:{e['confidence']} | v{e['version']}]"
            lines.append(f"## {e['title']}")
            lines.append(f"*{badge}* — Updated: `{e['updated_at']}`")
            if e.get("source_refs"):
                lines.append(f"Sources: {', '.join(f'`{s}`' for s in e['source_refs'])}")
            lines.append("")
            lines.append(e["content"].strip())
            lines.append("")

    md_path = _memory_dir(project_id) / fname
    tmp_path = md_path.with_suffix(".md.tmp")
    tmp_path.write_text("\n".join(lines).rstrip() + "\n", encoding="utf-8")
    tmp_path.replace(md_path)


def _snapshot_category(project_id: str, category: str) -> None:
    fname, _ = MEMORY_CATEGORIES[category]
    src = _memory_dir(project_id) / fname
    if not src.is_file():
        return
    ts = utc_now().replace(":", "-").replace("+", "_")
    dst = _history_dir(project_id) / f"{ts}__{fname}"
    shutil.copy2(src, dst)


def update_project_memory(
    project_ref: str | None,
    category: str,
    title: str,
    content: str,
    source_refs: list[str] | None = None,
    fact_type: str = "current",
    confidence: str = "high",
    verification_status: str = "verified",
) -> dict[str, Any]:
    """Create or incrementally update a single memory entry with secret scrubbing and versioning."""
    if category not in MEMORY_CATEGORIES:
        return {"error": f"Unknown category '{category}'. Valid: {list(MEMORY_CATEGORIES.keys())}"}

    proj = resolve_project(project_ref)
    project_id = proj["project_id"]

    clean_title, t_redacted = scrub_secrets(title.strip())
    clean_content, c_redacted = scrub_secrets(content.strip())
    redacted = sorted(set(t_redacted + c_redacted))

    entry_id = hashlib.sha256(f"{category}:{clean_title.lower()}".encode("utf-8")).hexdigest()[:12]
    now = utc_now()

    with brain_lock(f"mem_{project_id}"):
        index = _load_index(project_id)
        existing = index["entries"].get(entry_id)

        if existing and existing["content"] == clean_content and existing.get("fact_type") == fact_type:
            return {
                "project_id": project_id,
                "entry_id": entry_id,
                "status": "unchanged",
                "redacted_secrets": redacted,
            }

        if existing:
            _snapshot_category(project_id, category)
            version = existing.get("version", 1) + 1
            created_at = existing.get("created_at", now)
        else:
            version = 1
            created_at = now

        index["entries"][entry_id] = {
            "entry_id": entry_id,
            "category": category,
            "title": clean_title,
            "content": clean_content,
            "fact_type": fact_type if fact_type in {"current", "historical"} else "current",
            "confidence": confidence if confidence in {"high", "medium", "low"} else "medium",
            "verification_status": verification_status if verification_status in {"verified", "inferred", "stale"} else "verified",
            "source_refs": source_refs or [],
            "created_at": created_at,
            "updated_at": now,
            "version": version,
        }
        _save_index(project_id, index)
        _render_category_md(project_id, category, index)

    return {
        "project_id": project_id,
        "entry_id": entry_id,
        "category": category,
        "version": version,
        "status": "updated" if existing else "created",
        "redacted_secrets": redacted,
    }


def initialize_project_memory(project_ref: str | None = None) -> dict[str, Any]:
    """Bootstrap initial verified memory from discovered project metadata & intelligence."""
    proj = resolve_project(project_ref)
    project_id = proj["project_id"]
    root = Path(proj["canonical_path"])
    meta_path = get_project_dir(project_id) / "meta.json"
    meta = json.loads(meta_path.read_text()) if meta_path.is_file() else {}

    # Ensure all 9 files exist
    with brain_lock(f"mem_{project_id}"):
        index = _load_index(project_id)
        for cat in MEMORY_CATEGORIES:
            fname, _ = MEMORY_CATEGORIES[cat]
            if not (_memory_dir(project_id) / fname).is_file():
                _render_category_md(project_id, cat, index)

    langs = ", ".join(meta.get("languages", [])) or "Unknown"
    fws = ", ".join(meta.get("frameworks", [])) or "None detected"
    configs = ", ".join(meta.get("config_files", [])[:10]) or "None"
    profile_body = (
        f"- **Name**: {proj['name']}\n"
        f"- **Canonical Path**: `{proj['canonical_path']}`\n"
        f"- **Languages**: {langs}\n"
        f"- **Frameworks**: {fws}\n"
        f"- **Key Configs**: {configs}"
    )
    update_project_memory(
        project_id,
        "project_profile",
        "Discovered Project Overview",
        profile_body,
        source_refs=meta.get("config_files", [])[:5],
        fact_type="current",
        confidence="high",
        verification_status="verified",
    )

    # Sync database & API memory from intelligence if available
    sync_intelligence_to_memory(project_id)
    return {"project_id": project_id, "status": "initialized"}


def sync_intelligence_to_memory(project_id: str) -> None:
    """Update database_knowledge and api_knowledge from intelligence.db."""
    conn = get_intelligence_conn(project_id)
    try:
        schemas = conn.execute("SELECT rel_path, table_name, columns_json FROM db_schemas").fetchall()
        endpoints = conn.execute("SELECT rel_path, method, route_path, line_number FROM api_endpoints").fetchall()
    finally:
        conn.close()

    if schemas:
        lines = []
        refs = set()
        for s in schemas:
            refs.add(s["rel_path"])
            cols = json.loads(s["columns_json"] or "[]")
            col_str = ", ".join(f"{c['name']}:{c['type']}" for c in cols[:15])
            lines.append(f"- **`{s['table_name']}`** ({s['rel_path']}): {col_str or 'columns parsed dynamically'}")
        update_project_memory(
            project_id,
            "database_knowledge",
            "Discovered Database Schemas",
            "\n".join(lines),
            source_refs=sorted(refs)[:10],
            fact_type="current",
            confidence="high",
            verification_status="verified",
        )

    if endpoints:
        lines = []
        refs = set()
        for ep in endpoints:
            refs.add(ep["rel_path"])
            lines.append(f"- `{ep['method']} {ep['route_path']}` ({ep['rel_path']}:{ep['line_number']})")
        update_project_memory(
            project_id,
            "api_knowledge",
            "Discovered API Endpoints",
            "\n".join(lines),
            source_refs=sorted(refs)[:10],
            fact_type="current",
            confidence="high",
            verification_status="verified",
        )


def get_project_memory(project_ref: str | None = None, category: str | None = None) -> dict[str, Any]:
    proj = resolve_project(project_ref)
    project_id = proj["project_id"]
    index = _load_index(project_id)
    entries = list(index["entries"].values())
    if category:
        if category not in MEMORY_CATEGORIES:
            return {"error": f"Unknown category '{category}'"}
        entries = [e for e in entries if e["category"] == category]
    return {
        "project_id": project_id,
        "name": proj["name"],
        "entry_count": len(entries),
        "entries": entries,
    }


def search_memory(project_ref: str | None, query: str, category: str | None = None) -> dict[str, Any]:
    proj = resolve_project(project_ref)
    project_id = proj["project_id"]
    index = _load_index(project_id)
    q_terms = [t.lower() for t in query.split() if t.strip()]
    matches = []
    for e in index["entries"].values():
        if category and e["category"] != category:
            continue
        hay = f"{e['title']} {e['content']} {' '.join(e.get('source_refs', []))}".lower()
        score = sum(1 for t in q_terms if t in hay)
        if score > 0:
            matches.append((score, e))
    matches.sort(key=lambda x: -x[0])
    return {
        "project_id": project_id,
        "query": query,
        "results": [m[1] for m in matches[:20]],
    }


def validate_memory(project_ref: str | None = None) -> dict[str, Any]:
    """Validate memory entries against actual filesystem & intelligence index; mark stale entries."""
    proj = resolve_project(project_ref)
    project_id = proj["project_id"]
    root = Path(proj["canonical_path"])
    stale_entries: list[str] = []
    verified_entries: list[str] = []

    with brain_lock(f"mem_{project_id}"):
        index = _load_index(project_id)
        changed_cats: set[str] = set()
        for eid, entry in index["entries"].items():
            if entry.get("fact_type") == "historical":
                continue
            refs = entry.get("source_refs") or []
            missing = [r for r in refs if not (root / r).exists()]
            if missing:
                if entry.get("verification_status") != "stale":
                    entry["verification_status"] = "stale"
                    entry["updated_at"] = utc_now()
                    changed_cats.add(entry["category"])
                stale_entries.append(f"{entry['category']}:{entry['title']} (missing: {missing})")
            else:
                verified_entries.append(f"{entry['category']}:{entry['title']}")

        if changed_cats:
            _save_index(project_id, index)
            for cat in changed_cats:
                _render_category_md(project_id, cat, index)

    return {
        "project_id": project_id,
        "verified_count": len(verified_entries),
        "stale_count": len(stale_entries),
        "stale_entries": stale_entries,
    }


def get_memory_history(project_ref: str | None = None, category: str | None = None) -> dict[str, Any]:
    proj = resolve_project(project_ref)
    hdir = _history_dir(proj["project_id"])
    files = sorted(hdir.glob("*.md"), reverse=True)
    if category and category in MEMORY_CATEGORIES:
        suffix = MEMORY_CATEGORIES[category][0]
        files = [f for f in files if f.name.endswith(suffix)]
    return {
        "project_id": proj["project_id"],
        "snapshots": [{"filename": f.name, "size": f.stat().st_size} for f in files[:30]],
    }
