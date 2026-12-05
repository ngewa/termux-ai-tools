"""Background Synchronization Daemon: debounced watchdog file watcher + periodic Git reconciliation."""

from __future__ import annotations

import os
import signal
import sys
import threading
import time
from pathlib import Path
from typing import Any

from watchdog.events import FileSystemEvent, FileSystemEventHandler
from watchdog.observers import Observer

from .config import get_brain_home, should_ignore_path
from .discovery import list_all_projects, utc_now
from .sync_engine import enqueue_event, process_queue, reconcile_changes, recover_crashed_jobs


class DebouncedProjectHandler(FileSystemEventHandler):
    """Watchdog handler that debounces rapid filesystem events into sync_queue."""

    def __init__(self, project_id: str, root: Path, debounce_sec: float = 1.0) -> None:
        self.project_id = project_id
        self.root = root
        self.debounce_sec = debounce_sec
        self._timers: dict[str, threading.Timer] = {}
        self._lock = threading.Lock()

    def _schedule(self, event_type: str, src_path: str, old_path: str = "") -> None:
        try:
            rel = str(Path(src_path).resolve().relative_to(self.root))
        except Exception:
            return
        if should_ignore_path(rel):
            return

        key = f"{event_type}:{rel}"
        with self._lock:
            existing = self._timers.pop(key, None)
            if existing:
                existing.cancel()
            t = threading.Timer(
                self.debounce_sec,
                enqueue_event,
                args=(self.project_id, event_type, rel, old_path),
            )
            t.daemon = True
            t.start()
            self._timers[key] = t

    def on_created(self, event: FileSystemEvent) -> None:
        if not event.is_directory:
            self._schedule("file_created", event.src_path)

    def on_modified(self, event: FileSystemEvent) -> None:
        if not event.is_directory:
            self._schedule("file_modified", event.src_path)

    def on_deleted(self, event: FileSystemEvent) -> None:
        if not event.is_directory:
            self._schedule("file_deleted", event.src_path)

    def on_moved(self, event: FileSystemEvent) -> None:
        if not event.is_directory:
            old_rel = ""
            try:
                old_rel = str(Path(event.src_path).resolve().relative_to(self.root))
            except Exception:
                pass
            self._schedule("file_renamed", event.dest_path, old_rel)


def run_daemon(poll_interval: float = 2.0, reconcile_interval: float = 120.0) -> None:
    """Run the background sync daemon until SIGTERM/SIGINT."""
    home = get_brain_home()
    pid_file = home / "daemon.pid"
    pid_file.write_text(str(os.getpid()))

    running = True

    def _stop(_sig: int, _frame: Any) -> None:
        nonlocal running
        running = False

    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)

    recovered = recover_crashed_jobs()
    observer = Observer()
    watched: dict[str, Any] = {}

    def _refresh_watches() -> None:
        for proj in list_all_projects():
            pid = proj["project_id"]
            root = Path(proj["canonical_path"])
            if pid not in watched and root.is_dir():
                handler = DebouncedProjectHandler(pid, root)
                watch = observer.schedule(handler, str(root), recursive=True)
                watched[pid] = watch

    _refresh_watches()
    observer.start()
    last_reconcile = time.monotonic()

    try:
        while running:
            process_queue(limit=50)
            now_mono = time.monotonic()
            if now_mono - last_reconcile >= reconcile_interval:
                _refresh_watches()
                for proj in list_all_projects():
                    if Path(proj["canonical_path"]).is_dir():
                        try:
                            reconcile_changes(proj["project_id"])
                        except Exception:
                            pass
                last_reconcile = now_mono
            time.sleep(poll_interval)
    finally:
        observer.stop()
        observer.join(timeout=5)
        if pid_file.exists() and pid_file.read_text().strip() == str(os.getpid()):
            pid_file.unlink(missing_ok=True)


def get_daemon_status() -> dict[str, Any]:
    pid_file = get_brain_home() / "daemon.pid"
    if not pid_file.is_file():
        return {"running": False, "pid": None}
    try:
        pid = int(pid_file.read_text().strip())
        os.kill(pid, 0)
        return {"running": True, "pid": pid}
    except Exception:
        return {"running": False, "pid": None, "stale_pid_file": True}
