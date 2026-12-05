"""SQLite persistence layer, file locking, and atomic transaction helpers."""

from __future__ import annotations

import fcntl
import sqlite3
from contextlib import contextmanager
from pathlib import Path
from typing import Iterator

from .config import get_brain_home, get_project_dir, get_registry_db_path


@contextmanager
def brain_lock(name: str = "global") -> Iterator[None]:
    """Acquire an exclusive advisory file lock for safe concurrent access."""
    lock_path = get_brain_home() / f".{name}.lock"
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    with open(lock_path, "w") as f:
        fcntl.flock(f.fileno(), fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(f.fileno(), fcntl.LOCK_UN)


def _connect(db_path: Path) -> sqlite3.Connection:
    db_path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(db_path), timeout=30.0, isolation_level=None)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute("PRAGMA synchronous=NORMAL;")
    conn.execute("PRAGMA foreign_keys=ON;")
    conn.execute("PRAGMA busy_timeout=10000;")
    return conn


@contextmanager
def transaction(conn: sqlite3.Connection) -> Iterator[sqlite3.Connection]:
    """Execute an atomic SQLite transaction."""
    conn.execute("BEGIN IMMEDIATE;")
    try:
        yield conn
        conn.execute("COMMIT;")
    except Exception:
        conn.execute("ROLLBACK;")
        raise


def get_registry_conn() -> sqlite3.Connection:
    conn = _connect(get_registry_db_path())
    init_registry_schema(conn)
    return conn


def init_registry_schema(conn: sqlite3.Connection) -> None:
    conn.executescript(
        """
        CREATE TABLE IF NOT EXISTS projects (
            project_id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            canonical_path TEXT NOT NULL,
            git_remote TEXT DEFAULT '',
            git_root_commit TEXT DEFAULT '',
            git_branch TEXT DEFAULT '',
            git_head TEXT DEFAULT '',
            languages TEXT DEFAULT '[]',
            frameworks TEXT DEFAULT '[]',
            status TEXT DEFAULT 'active',
            registered_at TEXT NOT NULL,
            last_synced_at TEXT DEFAULT '',
            last_accessed_at TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS project_aliases (
            path TEXT PRIMARY KEY,
            project_id TEXT NOT NULL,
            FOREIGN KEY (project_id) REFERENCES projects(project_id) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS sync_queue (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id TEXT NOT NULL,
            event_type TEXT NOT NULL,
            file_path TEXT DEFAULT '',
            old_path TEXT DEFAULT '',
            status TEXT DEFAULT 'pending',
            attempts INTEGER DEFAULT 0,
            max_retries INTEGER DEFAULT 3,
            last_error TEXT DEFAULT '',
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            next_retry_at TEXT DEFAULT ''
        );

        CREATE INDEX IF NOT EXISTS idx_sync_queue_status
            ON sync_queue(status, next_retry_at);

        CREATE TABLE IF NOT EXISTS sync_history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id TEXT NOT NULL,
            sync_type TEXT NOT NULL,
            files_processed INTEGER DEFAULT 0,
            symbols_updated INTEGER DEFAULT 0,
            status TEXT NOT NULL,
            details TEXT DEFAULT '',
            started_at TEXT NOT NULL,
            finished_at TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS skill_registry (
            skill_name TEXT PRIMARY KEY,
            version INTEGER DEFAULT 1,
            status TEXT DEFAULT 'active',
            success_count INTEGER DEFAULT 0,
            failure_count INTEGER DEFAULT 0,
            last_evaluated_at TEXT DEFAULT '',
            metadata TEXT DEFAULT '{}'
        );
        """
    )


def get_intelligence_db_path(project_id: str) -> Path:
    return get_project_dir(project_id) / "intelligence.db"


def get_intelligence_conn(project_id: str) -> sqlite3.Connection:
    conn = _connect(get_intelligence_db_path(project_id))
    init_intelligence_schema(conn)
    return conn


def init_intelligence_schema(conn: sqlite3.Connection) -> None:
    conn.executescript(
        """
        CREATE TABLE IF NOT EXISTS files (
            rel_path TEXT PRIMARY KEY,
            sha256 TEXT NOT NULL,
            language TEXT NOT NULL,
            size_bytes INTEGER NOT NULL,
            line_count INTEGER NOT NULL,
            mtime REAL NOT NULL,
            status TEXT DEFAULT 'indexed',
            indexed_at TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS symbols (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            rel_path TEXT NOT NULL,
            name TEXT NOT NULL,
            qualified_name TEXT NOT NULL,
            kind TEXT NOT NULL,
            signature TEXT DEFAULT '',
            docstring TEXT DEFAULT '',
            start_line INTEGER NOT NULL,
            end_line INTEGER NOT NULL,
            parent_name TEXT DEFAULT '',
            body_hash TEXT DEFAULT '',
            FOREIGN KEY (rel_path) REFERENCES files(rel_path) ON DELETE CASCADE
        );

        CREATE INDEX IF NOT EXISTS idx_symbols_name ON symbols(name);
        CREATE INDEX IF NOT EXISTS idx_symbols_path ON symbols(rel_path);
        CREATE INDEX IF NOT EXISTS idx_symbols_hash ON symbols(body_hash);

        CREATE TABLE IF NOT EXISTS imports (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            rel_path TEXT NOT NULL,
            source_module TEXT NOT NULL,
            imported_names TEXT DEFAULT '[]',
            line_number INTEGER DEFAULT 0,
            FOREIGN KEY (rel_path) REFERENCES files(rel_path) ON DELETE CASCADE
        );

        CREATE INDEX IF NOT EXISTS idx_imports_path ON imports(rel_path);
        CREATE INDEX IF NOT EXISTS idx_imports_module ON imports(source_module);

        CREATE TABLE IF NOT EXISTS calls (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            rel_path TEXT NOT NULL,
            caller_name TEXT NOT NULL,
            callee_name TEXT NOT NULL,
            line_number INTEGER DEFAULT 0,
            FOREIGN KEY (rel_path) REFERENCES files(rel_path) ON DELETE CASCADE
        );

        CREATE INDEX IF NOT EXISTS idx_calls_callee ON calls(callee_name);
        CREATE INDEX IF NOT EXISTS idx_calls_path ON calls(rel_path);

        CREATE TABLE IF NOT EXISTS db_schemas (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            rel_path TEXT NOT NULL,
            table_name TEXT NOT NULL,
            columns_json TEXT DEFAULT '[]',
            line_number INTEGER DEFAULT 0,
            FOREIGN KEY (rel_path) REFERENCES files(rel_path) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS api_endpoints (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            rel_path TEXT NOT NULL,
            method TEXT NOT NULL,
            route_path TEXT NOT NULL,
            handler_name TEXT DEFAULT '',
            line_number INTEGER DEFAULT 0,
            FOREIGN KEY (rel_path) REFERENCES files(rel_path) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS config_entries (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            rel_path TEXT NOT NULL,
            key_name TEXT NOT NULL,
            value_preview TEXT DEFAULT '',
            FOREIGN KEY (rel_path) REFERENCES files(rel_path) ON DELETE CASCADE
        );

        CREATE VIRTUAL TABLE IF NOT EXISTS code_fts USING fts5(
            rel_path,
            symbol_name,
            kind,
            signature,
            docstring,
            content
        );
        """
    )
