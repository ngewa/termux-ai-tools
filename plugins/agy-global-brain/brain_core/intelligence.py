"""Project Intelligence Engine: incremental SHA-256 indexing, FTS5 search, call graph, and impact analysis."""

from __future__ import annotations

import hashlib
import json
import os
import re
from pathlib import Path
from typing import Any

from .config import MAX_FILE_SIZE_BYTES, scrub_secrets, should_ignore_path
from .db import brain_lock, get_intelligence_conn, transaction
from .discovery import resolve_project, utc_now
from .parser import parse_file


def _file_sha256(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def _load_gitignore(root: Path) -> list[str]:
    gi = root / ".gitignore"
    if gi.is_file():
        try:
            return gi.read_text(errors="ignore").splitlines()
        except Exception:
            pass
    return []


def _upsert_file_records(
    conn: Any,
    rel_path: str,
    sha256: str,
    size_bytes: int,
    mtime: float,
    content: str,
    parsed: dict[str, Any],
) -> int:
    """Atomically replace all intelligence records for rel_path. Returns symbol count."""
    line_count = content.count("\n") + 1
    now = utc_now()

    conn.execute("DELETE FROM code_fts WHERE rel_path = ?", (rel_path,))
    conn.execute("DELETE FROM files WHERE rel_path = ?", (rel_path,))

    conn.execute(
        """
        INSERT INTO files (rel_path, sha256, language, size_bytes, line_count, mtime, status, indexed_at)
        VALUES (?, ?, ?, ?, ?, ?, 'indexed', ?)
        """,
        (rel_path, sha256, parsed["language"], size_bytes, line_count, mtime, now),
    )

    scrubbed_content, _ = scrub_secrets(content)
    lines = scrubbed_content.splitlines()

    for sym in parsed["symbols"]:
        conn.execute(
            """
            INSERT INTO symbols (
                rel_path, name, qualified_name, kind, signature, docstring,
                start_line, end_line, parent_name, body_hash
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                rel_path,
                sym["name"],
                sym["qualified_name"],
                sym["kind"],
                sym["signature"],
                sym["docstring"],
                sym["start_line"],
                sym["end_line"],
                sym["parent_name"],
                sym["body_hash"],
            ),
        )
        snippet = "\n".join(lines[max(0, sym["start_line"] - 1):min(len(lines), sym["end_line"])])[:1500]
        conn.execute(
            "INSERT INTO code_fts (rel_path, symbol_name, kind, signature, docstring, content) VALUES (?, ?, ?, ?, ?, ?)",
            (rel_path, sym["qualified_name"], sym["kind"], sym["signature"], sym["docstring"], snippet),
        )

    if not parsed["symbols"]:
        conn.execute(
            "INSERT INTO code_fts (rel_path, symbol_name, kind, signature, docstring, content) VALUES (?, ?, ?, ?, ?, ?)",
            (rel_path, Path(rel_path).name, "file", "", "", scrubbed_content[:4000]),
        )

    for imp in parsed["imports"]:
        conn.execute(
            "INSERT INTO imports (rel_path, source_module, imported_names, line_number) VALUES (?, ?, ?, ?)",
            (rel_path, imp["source_module"], json.dumps(imp["imported_names"]), imp["line_number"]),
        )

    for call in parsed["calls"]:
        conn.execute(
            "INSERT INTO calls (rel_path, caller_name, callee_name, line_number) VALUES (?, ?, ?, ?)",
            (rel_path, call["caller_name"], call["callee_name"], call["line_number"]),
        )

    for schema in parsed["db_schemas"]:
        conn.execute(
            "INSERT INTO db_schemas (rel_path, table_name, columns_json, line_number) VALUES (?, ?, ?, ?)",
            (rel_path, schema["table_name"], json.dumps(schema["columns"]), schema["line_number"]),
        )

    for ep in parsed["api_endpoints"]:
        conn.execute(
            "INSERT INTO api_endpoints (rel_path, method, route_path, handler_name, line_number) VALUES (?, ?, ?, ?, ?)",
            (rel_path, ep["method"], ep["route_path"], ep["handler_name"], ep["line_number"]),
        )

    for cfg in parsed["config_entries"]:
        conn.execute(
            "INSERT INTO config_entries (rel_path, key_name, value_preview) VALUES (?, ?, ?)",
            (rel_path, cfg["key_name"], cfg["value_preview"]),
        )

    return len(parsed["symbols"])


def index_project(project_ref: str | None = None, full: bool = False) -> dict[str, Any]:
    """Incrementally index (or fully rebuild) a project's code intelligence."""
    proj = resolve_project(project_ref)
    project_id = proj["project_id"]
    root = Path(proj["canonical_path"])
    if not root.is_dir():
        return {"error": f"Project path not found: {root}", "project_id": project_id}

    extra_ignores = _load_gitignore(root)
    disk_files: dict[str, Path] = {}

    for dirpath, dirnames, filenames in os.walk(root):
        rel_dir = Path(dirpath).relative_to(root)
        dirnames[:] = [d for d in dirnames if not should_ignore_path(rel_dir / d, extra_ignores)]
        for fname in filenames:
            rel_file = rel_dir / fname if str(rel_dir) != "." else Path(fname)
            if should_ignore_path(rel_file, extra_ignores):
                continue
            full_path = root / rel_file
            try:
                if full_path.is_symlink() or full_path.stat().st_size > MAX_FILE_SIZE_BYTES:
                    continue
            except OSError:
                continue
            disk_files[str(rel_file)] = full_path

    added = 0
    updated = 0
    deleted = 0
    unchanged = 0
    symbols_indexed = 0

    with brain_lock(f"intel_{project_id}"):
        conn = get_intelligence_conn(project_id)
        try:
            existing = {
                r["rel_path"]: r["sha256"]
                for r in conn.execute("SELECT rel_path, sha256 FROM files").fetchall()
            }

            with transaction(conn):
                if full:
                    conn.execute("DELETE FROM code_fts")
                    conn.execute("DELETE FROM files")
                    existing = {}

                # Remove deleted files
                for old_path in set(existing.keys()) - set(disk_files.keys()):
                    conn.execute("DELETE FROM code_fts WHERE rel_path = ?", (old_path,))
                    conn.execute("DELETE FROM files WHERE rel_path = ?", (old_path,))
                    deleted += 1

                # Add or update changed files
                for rel_path, full_path in disk_files.items():
                    try:
                        sha = _file_sha256(full_path)
                        st = full_path.stat()
                    except OSError:
                        continue

                    if rel_path in existing and existing[rel_path] == sha:
                        unchanged += 1
                        continue

                    try:
                        content = full_path.read_text(encoding="utf-8", errors="replace")
                    except OSError:
                        continue

                    parsed = parse_file(rel_path, content)
                    sym_count = _upsert_file_records(
                        conn, rel_path, sha, st.st_size, st.st_mtime, content, parsed
                    )
                    symbols_indexed += sym_count
                    if rel_path in existing:
                        updated += 1
                    else:
                        added += 1
        finally:
            conn.close()

    return {
        "project_id": project_id,
        "name": proj["name"],
        "added": added,
        "updated": updated,
        "deleted": deleted,
        "unchanged": unchanged,
        "symbols_indexed": symbols_indexed,
        "total_disk_files": len(disk_files),
    }


def index_single_file(project_id: str, root: Path, rel_path: str) -> dict[str, Any]:
    """Incrementally index or remove a single file."""
    full_path = root / rel_path
    with brain_lock(f"intel_{project_id}"):
        conn = get_intelligence_conn(project_id)
        try:
            with transaction(conn):
                if not full_path.is_file() or should_ignore_path(rel_path, _load_gitignore(root)):
                    conn.execute("DELETE FROM code_fts WHERE rel_path = ?", (rel_path,))
                    conn.execute("DELETE FROM files WHERE rel_path = ?", (rel_path,))
                    return {"action": "deleted", "rel_path": rel_path, "symbols": 0}

                st = full_path.stat()
                if st.st_size > MAX_FILE_SIZE_BYTES:
                    return {"action": "skipped_large", "rel_path": rel_path, "symbols": 0}

                sha = _file_sha256(full_path)
                row = conn.execute("SELECT sha256 FROM files WHERE rel_path = ?", (rel_path,)).fetchone()
                if row and row["sha256"] == sha:
                    return {"action": "unchanged", "rel_path": rel_path, "symbols": 0}

                content = full_path.read_text(encoding="utf-8", errors="replace")
                parsed = parse_file(rel_path, content)
                sym_count = _upsert_file_records(conn, rel_path, sha, st.st_size, st.st_mtime, content, parsed)
                return {
                    "action": "updated" if row else "added",
                    "rel_path": rel_path,
                    "symbols": sym_count,
                }
        finally:
            conn.close()


def _sanitize_fts_query(query: str) -> str:
    tokens = re.findall(r"[A-Za-z0-9_]+", query)
    if not tokens:
        return '""'
    return " OR ".join(f'"{t}"*' for t in tokens[:10])


def search_code(project_ref: str | None, query: str, limit: int = 20) -> dict[str, Any]:
    proj = resolve_project(project_ref)
    conn = get_intelligence_conn(proj["project_id"])
    try:
        fts_q = _sanitize_fts_query(query)
        rows = conn.execute(
            """
            SELECT rel_path, symbol_name, kind, signature, docstring,
                   snippet(code_fts, 5, '[', ']', '...', 24) AS snippet
            FROM code_fts
            WHERE code_fts MATCH ?
            ORDER BY rank
            LIMIT ?
            """,
            (fts_q, limit),
        ).fetchall()
        return {"project_id": proj["project_id"], "query": query, "results": [dict(r) for r in rows]}
    finally:
        conn.close()


def find_symbol(project_ref: str | None, name: str, kind: str | None = None) -> dict[str, Any]:
    proj = resolve_project(project_ref)
    conn = get_intelligence_conn(proj["project_id"])
    try:
        if kind:
            rows = conn.execute(
                "SELECT * FROM symbols WHERE (name LIKE ? OR qualified_name LIKE ?) AND kind = ? LIMIT 50",
                (f"%{name}%", f"%{name}%", kind),
            ).fetchall()
        else:
            rows = conn.execute(
                "SELECT * FROM symbols WHERE name LIKE ? OR qualified_name LIKE ? LIMIT 50",
                (f"%{name}%", f"%{name}%"),
            ).fetchall()
        return {"project_id": proj["project_id"], "query": name, "symbols": [dict(r) for r in rows]}
    finally:
        conn.close()


def get_dependencies(project_ref: str | None, target: str) -> dict[str, Any]:
    proj = resolve_project(project_ref)
    conn = get_intelligence_conn(proj["project_id"])
    try:
        imports = conn.execute(
            "SELECT rel_path, source_module, line_number FROM imports WHERE rel_path LIKE ?",
            (f"%{target}%",),
        ).fetchall()
        calls = conn.execute(
            "SELECT rel_path, caller_name, callee_name, line_number FROM calls WHERE rel_path LIKE ? OR caller_name LIKE ?",
            (f"%{target}%", f"%{target}%"),
        ).fetchall()
        return {
            "project_id": proj["project_id"],
            "target": target,
            "imports": [dict(r) for r in imports],
            "calls": [dict(r) for r in calls],
        }
    finally:
        conn.close()


def get_callers(project_ref: str | None, symbol_name: str) -> dict[str, Any]:
    proj = resolve_project(project_ref)
    conn = get_intelligence_conn(proj["project_id"])
    try:
        rows = conn.execute(
            "SELECT rel_path, caller_name, callee_name, line_number FROM calls WHERE callee_name = ?",
            (symbol_name,),
        ).fetchall()
        return {"project_id": proj["project_id"], "symbol": symbol_name, "callers": [dict(r) for r in rows]}
    finally:
        conn.close()


def analyze_impact(project_ref: str | None, target: str) -> dict[str, Any]:
    """Compute direct and transitive callers/importers impacted by a file or symbol change."""
    proj = resolve_project(project_ref)
    conn = get_intelligence_conn(proj["project_id"])
    try:
        stem = Path(target).stem
        importers = conn.execute(
            "SELECT DISTINCT rel_path, source_module, line_number FROM imports WHERE source_module LIKE ?",
            (f"%{stem}%",),
        ).fetchall()

        visited_symbols: set[str] = set()
        queue = [target.split(".")[-1]]
        impacted_calls: list[dict[str, Any]] = []
        while queue and len(visited_symbols) < 50:
            sym = queue.pop(0)
            if sym in visited_symbols:
                continue
            visited_symbols.add(sym)
            callers = conn.execute(
                "SELECT rel_path, caller_name, callee_name, line_number FROM calls WHERE callee_name = ?",
                (sym,),
            ).fetchall()
            for c in callers:
                d = dict(c)
                impacted_calls.append(d)
                caller_short = d["caller_name"].split(".")[-1]
                if caller_short not in visited_symbols:
                    queue.append(caller_short)

        impacted_files = sorted(
            {r["rel_path"] for r in importers} | {c["rel_path"] for c in impacted_calls}
        )
        return {
            "project_id": proj["project_id"],
            "target": target,
            "importers": [dict(r) for r in importers],
            "impacted_calls": impacted_calls,
            "impacted_files": impacted_files,
        }
    finally:
        conn.close()


def inspect_architecture(project_ref: str | None = None) -> dict[str, Any]:
    proj = resolve_project(project_ref)
    conn = get_intelligence_conn(proj["project_id"])
    try:
        file_count = conn.execute("SELECT COUNT(*) FROM files").fetchone()[0]
        sym_count = conn.execute("SELECT COUNT(*) FROM symbols").fetchone()[0]
        langs = conn.execute(
            "SELECT language, COUNT(*) AS cnt FROM files GROUP BY language ORDER BY cnt DESC"
        ).fetchall()
        schemas = conn.execute("SELECT rel_path, table_name, columns_json FROM db_schemas").fetchall()
        endpoints = conn.execute("SELECT rel_path, method, route_path, line_number FROM api_endpoints").fetchall()
        top_files = conn.execute(
            "SELECT rel_path, language, line_count FROM files ORDER BY line_count DESC LIMIT 15"
        ).fetchall()
        return {
            "project_id": proj["project_id"],
            "name": proj["name"],
            "canonical_path": proj["canonical_path"],
            "indexed_files": file_count,
            "indexed_symbols": sym_count,
            "languages": [dict(r) for r in langs],
            "db_schemas": [dict(r) for r in schemas],
            "api_endpoints": [dict(r) for r in endpoints],
            "largest_files": [dict(r) for r in top_files],
        }
    finally:
        conn.close()


def detect_duplicates(project_ref: str | None = None) -> dict[str, Any]:
    proj = resolve_project(project_ref)
    conn = get_intelligence_conn(proj["project_id"])
    try:
        dups = conn.execute(
            """
            SELECT body_hash, COUNT(*) AS cnt
            FROM symbols
            WHERE body_hash != ''
            GROUP BY body_hash
            HAVING cnt > 1
            LIMIT 30
            """
        ).fetchall()
        groups = []
        for d in dups:
            members = conn.execute(
                "SELECT rel_path, qualified_name, kind, start_line, end_line FROM symbols WHERE body_hash = ?",
                (d["body_hash"],),
            ).fetchall()
            groups.append({"body_hash": d["body_hash"], "count": d["cnt"], "occurrences": [dict(m) for m in members]})
        return {"project_id": proj["project_id"], "duplicate_groups": groups}
    finally:
        conn.close()
