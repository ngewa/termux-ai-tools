"""Configuration, paths, ignore patterns, and secret-scrubbing utilities for AGY Global Project Brain."""

from __future__ import annotations

import os
import re
from pathlib import Path
from typing import Iterable

BRAIN_VERSION = "1.0.0"

DEFAULT_BRAIN_HOME = Path.home() / ".gemini" / "global-brain"
DEFAULT_SKILLS_DIR = Path.home() / ".gemini" / "skills"
DEFAULT_AGENTS_DIR = Path.home() / ".gemini" / "config" / "agents"
PLUGIN_ROOT = Path(__file__).resolve().parent.parent


def get_brain_home() -> Path:
    """Return the root directory for global brain storage (overridable via AGY_BRAIN_HOME)."""
    override = os.environ.get("AGY_BRAIN_HOME")
    root = Path(override).expanduser() if override else DEFAULT_BRAIN_HOME
    root.mkdir(parents=True, exist_ok=True)
    return root


def get_projects_dir() -> Path:
    d = get_brain_home() / "projects"
    d.mkdir(parents=True, exist_ok=True)
    return d


def get_project_dir(project_id: str) -> Path:
    d = get_projects_dir() / project_id
    d.mkdir(parents=True, exist_ok=True)
    return d


def get_registry_db_path() -> Path:
    return get_brain_home() / "registry.db"


def get_skills_state_dir() -> Path:
    d = get_brain_home() / "skills"
    d.mkdir(parents=True, exist_ok=True)
    (d / "proposals").mkdir(parents=True, exist_ok=True)
    (d / "versions").mkdir(parents=True, exist_ok=True)
    return d


# Directories and files always ignored during discovery/indexing
IGNORE_DIRS = {
    ".git",
    ".hg",
    ".svn",
    "node_modules",
    "__pycache__",
    ".pytest_cache",
    ".mypy_cache",
    ".ruff_cache",
    "venv",
    ".venv",
    "env",
    ".env",
    "dist",
    "build",
    "target",
    ".next",
    ".nuxt",
    ".output",
    "vendor",
    "coverage",
    ".code-review-graph",
    ".gradle",
    ".idea",
    ".vscode",
    "tmp",
    ".tmp",
}

IGNORE_EXTENSIONS = {
    ".pyc", ".pyo", ".pyd", ".so", ".dll", ".dylib", ".exe", ".bin", ".o", ".a",
    ".class", ".jar", ".war", ".apk", ".dex", ".ipa",
    ".png", ".jpg", ".jpeg", ".gif", ".webp", ".ico", ".svg", ".bmp", ".tiff",
    ".mp3", ".mp4", ".wav", ".avi", ".mov", ".mkv", ".flv",
    ".zip", ".tar", ".gz", ".bz2", ".xz", ".7z", ".rar",
    ".pdf", ".woff", ".woff2", ".ttf", ".eot", ".otf",
    ".db", ".sqlite", ".sqlite3", ".db-wal", ".db-shm",
    ".lock",
}

MAX_FILE_SIZE_BYTES = 1024 * 1024  # 1 MB limit to avoid indexing generated/binary blobs

# Language mapping by file extension
EXT_TO_LANGUAGE = {
    ".py": "python",
    ".pyw": "python",
    ".js": "javascript",
    ".mjs": "javascript",
    ".cjs": "javascript",
    ".jsx": "javascript",
    ".ts": "typescript",
    ".mts": "typescript",
    ".tsx": "tsx",
    ".go": "go",
    ".rs": "rust",
    ".java": "java",
    ".kt": "kotlin",
    ".kts": "kotlin",
    ".php": "php",
    ".rb": "ruby",
    ".c": "c",
    ".h": "c",
    ".cpp": "cpp",
    ".cc": "cpp",
    ".hpp": "cpp",
    ".cs": "c_sharp",
    ".sh": "bash",
    ".bash": "bash",
    ".zsh": "bash",
    ".sql": "sql",
    ".lua": "lua",
    ".json": "json",
    ".yaml": "yaml",
    ".yml": "yaml",
    ".toml": "toml",
    ".md": "markdown",
    ".html": "html",
    ".css": "css",
    ".prisma": "prisma",
}

CODE_LANGUAGES = {
    "python", "javascript", "typescript", "tsx", "go", "rust",
    "java", "kotlin", "php", "ruby", "c", "cpp", "c_sharp", "bash", "lua", "sql",
}

# Secret detection & redaction patterns (Phase 9 Security)
SECRET_PATTERNS: list[tuple[str, re.Pattern[str]]] = [
    ("google_api_key", re.compile(r"AIza[0-9A-Za-z\-_]{20,}")),
    ("openai_key", re.compile(r"sk-[0-9A-Za-z\-_]{20,}")),
    ("github_token", re.compile(r"(?:ghp|gho|ghu|ghs|ghr)_[0-9A-Za-z]{20,}")),
    ("aws_access_key", re.compile(r"AKIA[0-9A-Z]{16}")),
    ("private_key_block", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----")),
    ("jwt_token", re.compile(r"eyJ[A-Za-z0-9\-_]+\.eyJ[A-Za-z0-9\-_]+\.[A-Za-z0-9\-_]+")),
    (
        "generic_secret_assignment",
        re.compile(
            r"(?i)\b(password|passwd|secret|api_key|apikey|access_token|auth_token|private_key|client_secret|db_pass)\b\s*[:=]\s*['\"]?([^\s'\",;]{6,})['\"]?"
        ),
    ),
]


def scrub_secrets(text: str) -> tuple[str, list[str]]:
    """Redact potential secrets from text. Returns (scrubbed_text, list_of_redacted_types)."""
    if not text:
        return text, []
    redacted_types: list[str] = []
    result = text
    for name, pattern in SECRET_PATTERNS:
        if name == "generic_secret_assignment":
            def _repl(m: re.Match[str]) -> str:
                val = m.group(2)
                if val.lower() in {"placeholder", "changeme", "example", "your_key_here", "none", "null", "true", "false"}:
                    return m.group(0)
                redacted_types.append(name)
                return f"{m.group(1)}=[REDACTED]"
            result = pattern.sub(_repl, result)
        else:
            if pattern.search(result):
                redacted_types.append(name)
                result = pattern.sub(f"[REDACTED:{name}]", result)
    return result, sorted(set(redacted_types))


def should_ignore_path(rel_path: str | Path, extra_ignores: Iterable[str] = ()) -> bool:
    """Check whether a relative path should be excluded from indexing."""
    p = Path(rel_path)
    parts = set(p.parts)
    if parts & IGNORE_DIRS:
        return True
    if p.suffix.lower() in IGNORE_EXTENSIONS:
        return True
    name = p.name
    if name.startswith(".env") and name not in {".env.example", ".env.template", ".env.sample"}:
        return True
    for pat in extra_ignores:
        pat = pat.strip()
        if not pat or pat.startswith("#"):
            continue
        if p.match(pat) or pat.rstrip("/") in parts:
            return True
    return False
