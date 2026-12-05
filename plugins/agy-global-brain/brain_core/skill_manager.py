"""Self Skill Manager: discover reusable workflow opportunities, propose, evaluate, version, and rollback skills."""

from __future__ import annotations

import json
import shutil
from pathlib import Path
from typing import Any

from .config import DEFAULT_SKILLS_DIR, get_skills_state_dir
from .db import brain_lock, get_registry_conn, transaction
from .discovery import resolve_project, utc_now
from .intelligence import inspect_architecture
from .memory import get_project_memory


def discover_skill_opportunities(project_ref: str | None = None) -> dict[str, Any]:
    """Analyze project architecture & bug/change history to suggest reusable skills."""
    proj = resolve_project(project_ref)
    arch = inspect_architecture(proj["project_id"])
    mem = get_project_memory(proj["project_id"])
    suggestions: list[dict[str, str]] = []

    langs = [l["language"] for l in arch.get("languages", [])]
    if arch.get("db_schemas"):
        suggestions.append({
            "skill_name": "schema-migration-guard",
            "reason": f"Project has {len(arch['db_schemas'])} database tables; a reusable schema-migration checklist skill can prevent breaking changes.",
        })
    if arch.get("api_endpoints"):
        suggestions.append({
            "skill_name": "api-contract-verifier",
            "reason": f"Project exposes {len(arch['api_endpoints'])} API endpoints; a contract-verification workflow ensures route/docs parity.",
        })
    bug_entries = [e for e in mem.get("entries", []) if e["category"] == "bug_solutions"]
    if len(bug_entries) >= 2:
        suggestions.append({
            "skill_name": f"{proj['name']}-troubleshooting",
            "reason": f"Found {len(bug_entries)} recorded bug-solution pairs that could be distilled into a repeatable diagnostic skill.",
        })

    return {
        "project_id": proj["project_id"],
        "languages": langs,
        "opportunities": suggestions,
    }


def _validate_skill_markdown(content: str) -> tuple[bool, list[str]]:
    """Isolated static validation of proposed SKILL.md (never executes untrusted code)."""
    errors: list[str] = []
    if not content.startswith("---"):
        errors.append("Missing YAML frontmatter ('---') at top of SKILL.md")
    if "name:" not in content[:500]:
        errors.append("Missing 'name:' field in frontmatter")
    if "description:" not in content[:800]:
        errors.append("Missing 'description:' field in frontmatter")
    if len(content.strip()) < 50:
        errors.append("Skill content too short (<50 chars)")
    return len(errors) == 0, errors


def propose_skill_update(
    skill_name: str,
    content: str,
    rationale: str,
    auto_apply: bool = False,
) -> dict[str, Any]:
    """Stage a proposed skill or skill update in global-brain/skills/proposals/ (requires approval unless explicitly applied)."""
    ok, errors = _validate_skill_markdown(content)
    if not ok:
        return {"status": "rejected", "errors": errors}

    state_dir = get_skills_state_dir()
    proposal_dir = state_dir / "proposals" / skill_name
    proposal_dir.mkdir(parents=True, exist_ok=True)
    now = utc_now()

    (proposal_dir / "SKILL.md").write_text(content, encoding="utf-8")
    (proposal_dir / "proposal.json").write_text(
        json.dumps({"skill_name": skill_name, "rationale": rationale, "proposed_at": now, "status": "staged"}, indent=2),
        encoding="utf-8",
    )

    if not auto_apply:
        return {
            "status": "staged_for_approval",
            "skill_name": skill_name,
            "proposal_path": str(proposal_dir / "SKILL.md"),
            "note": "Staged safely. Review and approve before activating in global skills.",
        }

    # Version existing skill before overwriting
    target_dir = DEFAULT_SKILLS_DIR / skill_name
    version = 1
    with brain_lock("skills"):
        conn = get_registry_conn()
        try:
            row = conn.execute("SELECT version FROM skill_registry WHERE skill_name = ?", (skill_name,)).fetchone()
            if row:
                version = int(row["version"]) + 1
            if (target_dir / "SKILL.md").is_file():
                ver_dir = state_dir / "versions" / skill_name / f"v{version - 1}"
                ver_dir.mkdir(parents=True, exist_ok=True)
                shutil.copy2(target_dir / "SKILL.md", ver_dir / "SKILL.md")

            target_dir.mkdir(parents=True, exist_ok=True)
            shutil.copy2(proposal_dir / "SKILL.md", target_dir / "SKILL.md")

            with transaction(conn):
                conn.execute(
                    """
                    INSERT INTO skill_registry (skill_name, version, status, last_evaluated_at, metadata)
                    VALUES (?, ?, 'active', ?, ?)
                    ON CONFLICT(skill_name) DO UPDATE SET version = excluded.version, status = 'active', last_evaluated_at = excluded.last_evaluated_at
                    """,
                    (skill_name, version, now, json.dumps({"rationale": rationale})),
                )
        finally:
            conn.close()

    return {"status": "applied", "skill_name": skill_name, "version": version, "path": str(target_dir / "SKILL.md")}


def evaluate_skill(skill_name: str, success: bool | None = None) -> dict[str, Any]:
    """Evaluate a skill's validity and optionally record a success/failure outcome."""
    skill_path = DEFAULT_SKILLS_DIR / skill_name / "SKILL.md"
    proposal_path = get_skills_state_dir() / "proposals" / skill_name / "SKILL.md"
    target = skill_path if skill_path.is_file() else proposal_path
    if not target.is_file():
        return {"error": f"Skill '{skill_name}' not found in active skills or proposals."}

    valid, errors = _validate_skill_markdown(target.read_text(encoding="utf-8", errors="replace"))
    with brain_lock("skills"):
        conn = get_registry_conn()
        try:
            if success is not None:
                with transaction(conn):
                    conn.execute(
                        """
                        INSERT INTO skill_registry (skill_name, version, status, success_count, failure_count, last_evaluated_at)
                        VALUES (?, 1, 'active', ?, ?, ?)
                        ON CONFLICT(skill_name) DO UPDATE SET
                            success_count = success_count + ?,
                            failure_count = failure_count + ?,
                            last_evaluated_at = excluded.last_evaluated_at
                        """,
                        (
                            skill_name,
                            1 if success else 0,
                            0 if success else 1,
                            utc_now(),
                            1 if success else 0,
                            0 if success else 1,
                        ),
                    )
            row = conn.execute("SELECT * FROM skill_registry WHERE skill_name = ?", (skill_name,)).fetchone()
        finally:
            conn.close()

    return {
        "skill_name": skill_name,
        "valid_syntax": valid,
        "errors": errors,
        "metrics": dict(row) if row else {},
    }


def rollback_skill(skill_name: str, version: int | None = None) -> dict[str, Any]:
    """Roll back an active skill to a previous saved version."""
    versions_dir = get_skills_state_dir() / "versions" / skill_name
    if not versions_dir.is_dir():
        return {"error": f"No version history found for skill '{skill_name}'"}

    available = sorted(
        [d for d in versions_dir.iterdir() if d.is_dir() and d.name.startswith("v")],
        key=lambda d: int(d.name[1:]) if d.name[1:].isdigit() else 0,
    )
    if not available:
        return {"error": f"No snapshots available for '{skill_name}'"}

    chosen = versions_dir / f"v{version}" if version is not None else available[-1]
    src = chosen / "SKILL.md"
    if not src.is_file():
        return {"error": f"Snapshot not found: {src}"}

    target_dir = DEFAULT_SKILLS_DIR / skill_name
    target_dir.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, target_dir / "SKILL.md")
    return {"status": "rolled_back", "skill_name": skill_name, "restored_version": chosen.name}
