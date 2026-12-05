"""Project discovery, stable identity resolution, and global project registry."""

from __future__ import annotations

import hashlib
import json
import os
import subprocess
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from .config import EXT_TO_LANGUAGE, get_project_dir, should_ignore_path
from .db import brain_lock, get_registry_conn, transaction

ROOT_MARKERS = [
    ".git",
    "pyproject.toml",
    "package.json",
    "Cargo.toml",
    "go.mod",
    "composer.json",
    "pom.xml",
    "build.gradle",
    "build.gradle.kts",
    "Gemfile",
    "mix.exs",
    "CMakeLists.txt",
]

IMPORTANT_CONFIG_FILES = {
    "package.json", "pyproject.toml", "setup.py", "requirements.txt",
    "Cargo.toml", "go.mod", "composer.json", "pom.xml", "build.gradle",
    "tsconfig.json", "docker-compose.yml", "docker-compose.yaml", "Dockerfile",
    ".env.example", ".env.template", "Makefile", "AGENTS.md", "GEMINI.md", "README.md",
}


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _run_git(repo_path: Path, args: list[str]) -> str:
    try:
        res = subprocess.run(
            ["git", "-C", str(repo_path), *args],
            capture_output=True,
            text=True,
            timeout=5,
        )
        if res.returncode == 0:
            return res.stdout.strip()
    except Exception:
        pass
    return ""


def find_project_root(start_path: str | Path | None = None) -> Path:
    """Walk up from start_path (or CWD) to locate the project root."""
    p = Path(start_path or os.getcwd()).resolve()
    if p.is_file():
        p = p.parent

    # First pass: look for .git
    curr = p
    while True:
        if (curr / ".git").exists():
            return curr
        if curr.parent == curr:
            break
        curr = curr.parent

    # Second pass: look for language/build markers
    curr = p
    while True:
        for marker in ROOT_MARKERS:
            if (curr / marker).exists():
                return curr
        if curr.parent == curr:
            break
        curr = curr.parent

    return p


def get_git_info(root: Path) -> dict[str, str]:
    """Extract Git repository metadata if root is a git repo."""
    if not (root / ".git").exists():
        return {"is_git": False, "remote": "", "root_commit": "", "branch": "", "head": ""}
    remote = _run_git(root, ["config", "--get", "remote.origin.url"])
    # Normalize remote URL (strip .git suffix and trailing slash)
    if remote.endswith(".git"):
        remote = remote[:-4]
    remote = remote.rstrip("/")
    root_commit = _run_git(root, ["rev-list", "--max-parents=0", "HEAD"]).splitlines()
    first_commit = root_commit[0] if root_commit else ""
    branch = _run_git(root, ["rev-parse", "--abbrev-ref", "HEAD"])
    head = _run_git(root, ["rev-parse", "HEAD"])
    return {
        "is_git": True,
        "remote": remote,
        "root_commit": first_commit,
        "branch": branch,
        "head": head,
    }


def compute_project_id(root: Path, git_info: dict[str, Any]) -> str:
    """Compute a stable 16-char project ID from canonical git identity or canonical path."""
    if git_info.get("remote") and git_info.get("root_commit"):
        seed = f"git:{git_info['remote']}|{git_info['root_commit']}"
    elif git_info.get("root_commit"):
        seed = f"gitroot:{git_info['root_commit']}|{root.name}"
    else:
        seed = f"path:{root.resolve()}"
    return hashlib.sha256(seed.encode("utf-8")).hexdigest()[:16]


def detect_languages_and_frameworks(root: Path) -> dict[str, Any]:
    """Scan top-level & shallow project files to detect languages, frameworks, and key configs."""
    lang_counts: dict[str, int] = {}
    config_files: list[str] = []
    docs: list[str] = []
    frameworks: set[str] = set()

    gitignore_patterns: list[str] = []
    gi = root / ".gitignore"
    if gi.is_file():
        try:
            gitignore_patterns = gi.read_text(errors="ignore").splitlines()
        except Exception:
            pass

    file_count = 0
    for dirpath, dirnames, filenames in os.walk(root):
        rel_dir = Path(dirpath).relative_to(root)
        dirnames[:] = [
            d for d in dirnames
            if not should_ignore_path(rel_dir / d, gitignore_patterns)
        ]
        for fname in filenames:
            rel_file = rel_dir / fname if str(rel_dir) != "." else Path(fname)
            if should_ignore_path(rel_file, gitignore_patterns):
                continue
            file_count += 1
            rel_str = str(rel_file)
            if fname in IMPORTANT_CONFIG_FILES:
                config_files.append(rel_str)
            if fname.lower().endswith(".md"):
                docs.append(rel_str)
            lang = EXT_TO_LANGUAGE.get(Path(fname).suffix.lower())
            if lang and lang not in {"json", "yaml", "toml", "markdown"}:
                lang_counts[lang] = lang_counts.get(lang, 0) + 1

    # Framework heuristics from manifest files
    pkg_json = root / "package.json"
    if pkg_json.is_file():
        try:
            data = json.loads(pkg_json.read_text(errors="ignore"))
            deps = {**data.get("dependencies", {}), **data.get("devDependencies", {})}
            for fw, pkg in [
                ("Next.js", "next"), ("React", "react"), ("Vue", "vue"),
                ("Express", "express"), ("Fastify", "fastify"), ("NestJS", "@nestjs/core"),
                ("Prisma", "prisma"), ("TypeORM", "typeorm"), ("TailwindCSS", "tailwindcss"),
            ]:
                if pkg in deps:
                    frameworks.add(fw)
        except Exception:
            pass

    pyproj = root / "pyproject.toml"
    reqs = root / "requirements.txt"
    py_text = ""
    if pyproj.is_file():
        py_text += pyproj.read_text(errors="ignore").lower()
    if reqs.is_file():
        py_text += "\n" + reqs.read_text(errors="ignore").lower()
    for fw, key in [
        ("FastAPI", "fastapi"), ("Django", "django"), ("Flask", "flask"),
        ("SQLAlchemy", "sqlalchemy"), ("FastMCP", "fastmcp"), ("Pydantic", "pydantic"),
    ]:
        if key in py_text:
            frameworks.add(fw)

    if (root / "composer.json").is_file():
        comp = (root / "composer.json").read_text(errors="ignore").lower()
        if "laravel" in comp:
            frameworks.add("Laravel")
        if "symfony" in comp:
            frameworks.add("Symfony")

    if (root / "go.mod").is_file():
        gomod = (root / "go.mod").read_text(errors="ignore").lower()
        if "gin-gonic" in gomod:
            frameworks.add("Gin")
        if "labstack/echo" in gomod:
            frameworks.add("Echo")

    sorted_langs = [k for k, _ in sorted(lang_counts.items(), key=lambda x: -x[1])]
    return {
        "languages": sorted_langs,
        "language_counts": lang_counts,
        "frameworks": sorted(frameworks),
        "config_files": sorted(config_files)[:50],
        "docs": sorted(docs)[:50],
        "total_files": file_count,
    }


def discover_and_register(path: str | Path | None = None) -> dict[str, Any]:
    """Discover a project at path (or CWD) and register/update it in the global registry."""
    root = find_project_root(path)
    canonical = str(root.resolve())
    git_info = get_git_info(root)
    project_id = compute_project_id(root, git_info)
    details = detect_languages_and_frameworks(root)
    now = utc_now()

    with brain_lock("registry"):
        conn = get_registry_conn()
        try:
            existing = conn.execute(
                "SELECT * FROM projects WHERE project_id = ?", (project_id,)
            ).fetchone()
            with transaction(conn):
                if existing:
                    conn.execute(
                        """
                        UPDATE projects
                        SET canonical_path = ?, git_remote = ?, git_root_commit = ?,
                            git_branch = ?, git_head = ?, languages = ?, frameworks = ?,
                            last_accessed_at = ?
                        WHERE project_id = ?
                        """,
                        (
                            canonical,
                            git_info["remote"],
                            git_info["root_commit"],
                            git_info["branch"],
                            git_info["head"],
                            json.dumps(details["languages"]),
                            json.dumps(details["frameworks"]),
                            now,
                            project_id,
                        ),
                    )
                    is_new = False
                else:
                    conn.execute(
                        """
                        INSERT INTO projects (
                            project_id, name, canonical_path, git_remote, git_root_commit,
                            git_branch, git_head, languages, frameworks, status,
                            registered_at, last_synced_at, last_accessed_at
                        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'active', ?, '', ?)
                        """,
                        (
                            project_id,
                            root.name,
                            canonical,
                            git_info["remote"],
                            git_info["root_commit"],
                            git_info["branch"],
                            git_info["head"],
                            json.dumps(details["languages"]),
                            json.dumps(details["frameworks"]),
                            now,
                            now,
                        ),
                    )
                    is_new = True

                conn.execute(
                    "INSERT OR REPLACE INTO project_aliases (path, project_id) VALUES (?, ?)",
                    (canonical, project_id),
                )
        finally:
            conn.close()

    proj_dir = get_project_dir(project_id)
    meta = {
        "project_id": project_id,
        "name": root.name,
        "canonical_path": canonical,
        "git": git_info,
        **details,
        "is_new": is_new,
        "has_code_review_graph": (root / ".code-review-graph").is_dir(),
        "updated_at": now,
    }
    (proj_dir / "meta.json").write_text(json.dumps(meta, indent=2))
    return meta


def resolve_project(project_ref: str | None = None) -> dict[str, Any]:
    """Resolve a project_id, path, or CWD to its registered project record."""
    conn = get_registry_conn()
    try:
        if project_ref:
            row = conn.execute(
                "SELECT * FROM projects WHERE project_id = ?", (project_ref,)
            ).fetchone()
            if row:
                return dict(row)
            resolved = str(Path(project_ref).resolve())
            alias = conn.execute(
                "SELECT p.* FROM project_aliases a JOIN projects p ON a.project_id = p.project_id WHERE a.path = ?",
                (resolved,),
            ).fetchone()
            if alias:
                return dict(alias)
    finally:
        conn.close()

    # Fallback: discover at project_ref or CWD
    meta = discover_and_register(project_ref)
    conn = get_registry_conn()
    try:
        row = conn.execute(
            "SELECT * FROM projects WHERE project_id = ?", (meta["project_id"],)
        ).fetchone()
        return dict(row) if row else meta
    finally:
        conn.close()


def list_all_projects() -> list[dict[str, Any]]:
    """Return all globally registered projects."""
    conn = get_registry_conn()
    try:
        rows = conn.execute(
            "SELECT * FROM projects ORDER BY last_accessed_at DESC"
        ).fetchall()
        out = []
        for r in rows:
            d = dict(r)
            d["languages"] = json.loads(d.get("languages") or "[]")
            d["frameworks"] = json.loads(d.get("frameworks") or "[]")
            out.append(d)
        return out
    finally:
        conn.close()
