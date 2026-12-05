#!/usr/bin/env python3
"""CLI entrypoint for AGY Global Project Brain (`agy-brain`)."""

from __future__ import annotations

import argparse
import json
import os
import shutil
import signal
import subprocess
import sys
from pathlib import Path

PLUGIN_ROOT = Path(__file__).resolve().parent.parent
if str(PLUGIN_ROOT) not in sys.path:
    sys.path.insert(0, str(PLUGIN_ROOT))

from brain_core import daemon, discovery, intelligence, memory, sync_engine
from brain_core.config import get_brain_home


def _cmd_daemon_start() -> int:
    st = daemon.get_daemon_status()
    if st["running"]:
        print(json.dumps({"status": "already_running", "pid": st["pid"]}))
        return 0
    log_path = get_brain_home() / "daemon.log"
    with open(log_path, "a") as log_f:
        proc = subprocess.Popen(
            [sys.executable, "-m", "brain_core.cli", "_daemon_run"],
            cwd=str(PLUGIN_ROOT),
            stdout=log_f,
            stderr=log_f,
            start_new_session=True,
        )
    print(json.dumps({"status": "started", "pid": proc.pid, "log": str(log_path)}))
    return 0


def _cmd_daemon_stop() -> int:
    import time
    st = daemon.get_daemon_status()
    if not st["running"] or not st["pid"]:
        print(json.dumps({"status": "not_running"}))
        return 0
    pid = st["pid"]
    os.kill(pid, signal.SIGTERM)
    for _ in range(30):
        try:
            os.kill(pid, 0)
            time.sleep(0.1)
        except ProcessLookupError:
            break
    print(json.dumps({"status": "stopped", "pid": pid}))
    return 0


def _cmd_backup(dest: str) -> int:
    home = get_brain_home()
    out = shutil.make_archive(dest.removesuffix(".tar.gz"), "gztar", root_dir=str(home.parent), base_dir=home.name)
    print(json.dumps({"status": "backed_up", "archive": out}))
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="agy-brain", description="AGY Global Project Brain CLI")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_disc = sub.add_parser("discover", help="Discover and register a project")
    p_disc.add_argument("path", nargs="?", default=None)

    p_sync = sub.add_parser("sync", help="Synchronize a project")
    p_sync.add_argument("path", nargs="?", default=None)
    p_sync.add_argument("--full", action="store_true")

    sub.add_parser("list", help="List all registered projects")

    p_status = sub.add_parser("status", help="Show project & sync status")
    p_status.add_argument("path", nargs="?", default=None)

    p_search = sub.add_parser("search", help="Search code in a project")
    p_search.add_argument("query")
    p_search.add_argument("--project", default=None)

    p_enq = sub.add_parser("enqueue", help="Enqueue a sync event (used by hooks)")
    p_enq.add_argument("event_type")
    p_enq.add_argument("--project", default=None)
    p_enq.add_argument("--file", default="")

    p_daemon = sub.add_parser("daemon", help="Manage background sync daemon")
    p_daemon.add_argument("action", choices=["start", "stop", "status"])

    p_backup = sub.add_parser("backup", help="Create tar.gz backup of global-brain")
    p_backup.add_argument("dest", help="Output archive path (without .tar.gz)")

    sub.add_parser("_daemon_run", help=argparse.SUPPRESS)

    args = parser.parse_args(argv)

    if args.cmd == "discover":
        print(json.dumps(discovery.discover_and_register(args.path), indent=2))
    elif args.cmd == "sync":
        print(json.dumps(sync_engine.sync_project(args.path, full=args.full), indent=2))
    elif args.cmd == "list":
        print(json.dumps(discovery.list_all_projects(), indent=2))
    elif args.cmd == "status":
        print(json.dumps(sync_engine.get_sync_status(args.path), indent=2))
    elif args.cmd == "search":
        print(json.dumps(intelligence.search_code(args.project, args.query), indent=2))
    elif args.cmd == "enqueue":
        proj = discovery.resolve_project(args.project)
        jid = sync_engine.enqueue_event(proj["project_id"], args.event_type, args.file)
        print(json.dumps({"queued_job_id": jid, "project_id": proj["project_id"]}))
    elif args.cmd == "daemon":
        if args.action == "start":
            return _cmd_daemon_start()
        elif args.action == "stop":
            return _cmd_daemon_stop()
        else:
            print(json.dumps(daemon.get_daemon_status(), indent=2))
    elif args.cmd == "backup":
        return _cmd_backup(args.dest)
    elif args.cmd == "_daemon_run":
        daemon.run_daemon()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
