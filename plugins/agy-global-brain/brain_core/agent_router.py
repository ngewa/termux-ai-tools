"""Dynamic agent discovery and task-to-subagent routing for AGY Global Project Brain."""

from __future__ import annotations

import re
from pathlib import Path
from typing import Any

import yaml

from .config import DEFAULT_AGENTS_DIR

BUILTIN_SUBAGENTS = [
    {
        "name": "research",
        "source": "builtin",
        "description": "Read-only codebase and web research subagent for broad exploration without cluttering main context.",
        "keywords": ["research", "explore", "survey", "investigate", "docs", "web", "search"],
    },
    {
        "name": "image-generator",
        "source": "builtin",
        "description": "Generates or edits images from a brief and replies with saved file paths.",
        "keywords": ["image", "gambar", "logo", "banner", "icon", "photo", "illustration", "edit image"],
    },
    {
        "name": "self",
        "source": "builtin",
        "description": "Subagent inheriting full parent configuration for isolated parallel work.",
        "keywords": ["parallel", "isolated", "subtask", "branch"],
    },
]


def _parse_frontmatter(md_path: Path) -> dict[str, Any]:
    text = md_path.read_text(encoding="utf-8", errors="replace")
    m = re.match(r"^---\s*\n(.*?)\n---", text, re.DOTALL)
    if not m:
        return {}
    try:
        data = yaml.safe_load(m.group(1))
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def list_available_agents() -> dict[str, Any]:
    """Dynamically discover all global agents in ~/.gemini/config/agents/ plus builtin subagents."""
    agents: list[dict[str, Any]] = []
    if DEFAULT_AGENTS_DIR.is_dir():
        for d in sorted(DEFAULT_AGENTS_DIR.iterdir()):
            agent_md = d / "agent.md"
            if not d.is_dir() or not agent_md.is_file():
                continue
            fm = _parse_frontmatter(agent_md)
            agents.append({
                "name": fm.get("name", d.name),
                "source": "global",
                "mainAgent": bool(fm.get("mainAgent", False)),
                "description": str(fm.get("description", "")).strip(),
                "tools": fm.get("tools", []),
                "path": str(agent_md),
            })

    for b in BUILTIN_SUBAGENTS:
        agents.append({
            "name": b["name"],
            "source": "builtin",
            "mainAgent": False,
            "description": b["description"],
            "tools": [],
            "path": "builtin",
        })

    return {"total": len(agents), "agents": agents}


def route_task(task_description: str, top_k: int = 3) -> dict[str, Any]:
    """Score and recommend the best specialist subagent(s) for a given task description."""
    q = task_description.lower()
    q_tokens = set(re.findall(r"[a-z0-9_]+", q))
    all_agents = list_available_agents()["agents"]

    domain_hints: dict[str, list[str]] = {
        "brain-memory": ["memory", "memori", "remember", "decision", "architecture", "history", "bug", "database"],
        "brain-intelligence": ["symbol", "callers", "impact", "dependency", "dependencies", "code", "ast", "duplicate", "search"],
        "brain-sync": ["sync", "sinkron", "daemon", "watcher", "reconcile", "index", "rebuild"],
        "brain-validator": ["validate", "stale", "consistency", "verify", "audit", "obsolete"],
        "brain-skill-manager": ["skill", "workflow", "propose", "rollback", "evaluate"],
        "termux-architect": ["termux", "installer", "glibc", "bionic", "freebuff", "openclaude", "ai-tools", "launcher", "cli"],
        "termux-smali-dev": ["smali", "apk", "dex", "dalvik", "android", "repack", "sign", "room", "verifyerror"],
        "reqable-patcher": ["reqable", "enhanced mode", "ssl", "mitm"],
        "toolkit-dev": [".so", "elf", "binary", "patch", "cave", "arm64", "toolkit.py", "lib"],
        "roblox-engineer": ["roblox", "luau", "delta", "executor", "decompile", "gui", "script"],
        "bagi-session-refresh": ["bagi.co.in", "cloudflare", "cf_clearance", "phpsessid", "cookie", "403"],
    }

    scored: list[dict[str, Any]] = []
    for ag in all_agents:
        name = ag["name"]
        if name in {"auto-orchestrator", "project-brain"}:
            continue
        desc_tokens = set(re.findall(r"[a-z0-9_]+", ag["description"].lower()))
        overlap = len(q_tokens & desc_tokens)
        hint_hits = [kw for kw in domain_hints.get(name, []) if kw in q]
        builtin_hits = []
        for b in BUILTIN_SUBAGENTS:
            if b["name"] == name:
                builtin_hits = [kw for kw in b["keywords"] if kw in q]

        score = overlap + (len(hint_hits) * 3) + (len(builtin_hits) * 3)
        if score > 0:
            scored.append({
                "agent": name,
                "score": score,
                "matched_hints": hint_hits or builtin_hits,
                "description": ag["description"],
                "source": ag["source"],
            })

    scored.sort(key=lambda x: -x["score"])
    recommended = scored[:top_k]
    return {
        "task": task_description,
        "recommended": recommended,
        "fallback": "self" if not recommended else None,
        "mode": "parallel_subagents" if len(recommended) > 1 and recommended[0]["score"] - recommended[1]["score"] <= 2 else "single_subagent",
    }
