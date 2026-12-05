"""End-to-end test suite for AGY Global Project Brain (Phase 11: All 10 Scenarios)."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

PLUGIN_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(PLUGIN_ROOT))


def run_tests() -> None:
    tmp_root = Path(tempfile.mkdtemp(prefix="agy_brain_test_"))
    brain_home = tmp_root / "brain_home"
    os.environ["AGY_BRAIN_HOME"] = str(brain_home)

    from brain_core import (
        discovery,
        intelligence,
        memory,
        skill_manager,
        sync_engine,
    )
    from brain_core.db import get_intelligence_conn, get_registry_conn, transaction

    try:
        # Setup Project A (Git + Python + SQL)
        proj_a = tmp_root / "project_alpha"
        proj_a.mkdir()
        subprocess.run(["git", "init", "-q"], cwd=proj_a, check=True)
        (proj_a / "pyproject.toml").write_text('[project]\nname = "alpha"\ndependencies = ["fastapi"]\n')
        (proj_a / "app.py").write_text(
            "from utils import helper_fn\n\n"
            "def main_handler():\n"
            '    """Main entrypoint."""\n'
            "    return helper_fn(42)\n"
        )
        (proj_a / "utils.py").write_text(
            "def helper_fn(x: int) -> int:\n"
            "    return x * 2\n"
        )
        (proj_a / "schema.sql").write_text(
            "CREATE TABLE users (\n"
            "    id INTEGER PRIMARY KEY,\n"
            "    username TEXT NOT NULL\n"
            ");\n"
        )
        subprocess.run(["git", "add", "."], cwd=proj_a, check=True)
        subprocess.run(
            ["git", "-c", "user.name=Test", "-c", "user.email=t@t.com", "commit", "-q", "-m", "init"],
            cwd=proj_a,
            check=True,
        )

        # TEST 1: Open a project for the first time
        sync_res = sync_engine.sync_project(str(proj_a))
        pid_a = sync_res["project_id"]
        assert sync_res["last_index_result"]["added"] == 4, f"Expected 4 added files, got {sync_res}"
        mem_a = memory.get_project_memory(pid_a)
        assert mem_a["entry_count"] >= 2, "Expected initial project_profile and database_knowledge"
        print("[PASS] TEST 1: First-time project discovery & initial knowledge generation")

        # TEST 2: Modify an existing function -> incremental indexing
        (proj_a / "utils.py").write_text(
            "def helper_fn(x: int, factor: int = 3) -> int:\n"
            '    """Updated multiplier."""\n'
            "    return x * factor\n"
        )
        sync_2 = sync_engine.sync_project(pid_a)
        assert sync_2["last_index_result"]["updated"] == 1
        assert sync_2["last_index_result"]["unchanged"] == 3
        syms = intelligence.find_symbol(pid_a, "helper_fn")
        assert any("factor" in s["signature"] for s in syms["symbols"])
        print("[PASS] TEST 2: Modify existing function -> incremental indexing")

        # TEST 3: Create a new source file
        (proj_a / "routes.py").write_text(
            "from fastapi import FastAPI\napp = FastAPI()\n\n"
            '@app.get("/health")\n'
            "def health_check():\n"
            "    return {'ok': True}\n"
        )
        sync_3 = sync_engine.sync_project(pid_a)
        assert sync_3["last_index_result"]["added"] == 1
        arch = intelligence.inspect_architecture(pid_a)
        assert any(ep["route_path"] == "/health" for ep in arch["api_endpoints"])
        print("[PASS] TEST 3: Create new source file -> symbols & API endpoints indexed")

        # TEST 4: Delete an existing source file -> stale symbols removed & stale memory detected
        memory.update_project_memory(
            pid_a, "architecture", "Routes Module", "Health endpoint lives in routes.py",
            source_refs=["routes.py"],
        )
        (proj_a / "routes.py").unlink()
        sync_4 = sync_engine.sync_project(pid_a)
        assert sync_4["last_index_result"]["deleted"] == 1
        assert not intelligence.find_symbol(pid_a, "health_check")["symbols"]
        val_4 = memory.validate_memory(pid_a)
        assert val_4["stale_count"] >= 1, "Expected deleted routes.py to mark memory stale"
        print("[PASS] TEST 4: Delete source file -> stale symbols removed & stale memory detected")

        # TEST 5: Rename a source file -> path & dependency relationships updated
        (proj_a / "utils.py").rename(proj_a / "helpers.py")
        sync_5 = sync_engine.sync_project(pid_a)
        assert sync_5["last_index_result"]["added"] == 1
        assert sync_5["last_index_result"]["deleted"] == 1
        syms_5 = intelligence.find_symbol(pid_a, "helper_fn")
        assert len(syms_5["symbols"]) == 1 and syms_5["symbols"][0]["rel_path"] == "helpers.py"
        print("[PASS] TEST 5: Rename source file -> path & symbols updated")

        # TEST 6: Restart AGY (fresh subprocess query) -> persistent knowledge remains available
        out = subprocess.check_output(
            [sys.executable, str(PLUGIN_ROOT / "brain_core" / "cli.py"), "status", str(proj_a)],
            env=os.environ.copy(),
            text=True,
        )
        assert pid_a in out
        print("[PASS] TEST 6: Persistent knowledge survives process restart")

        # TEST 7: Open a different project -> isolated project context
        proj_b = tmp_root / "project_beta"
        proj_b.mkdir()
        (proj_b / "index.js").write_text("function betaOnlyFunc() { return 1; }\n")
        sync_b = sync_engine.sync_project(str(proj_b))
        pid_b = sync_b["project_id"]
        assert pid_a != pid_b
        assert not intelligence.find_symbol(pid_b, "helper_fn")["symbols"], "Project A leaked into B!"
        assert not intelligence.find_symbol(pid_a, "betaOnlyFunc")["symbols"], "Project B leaked into A!"
        print("[PASS] TEST 7: Isolated project context across different projects")

        # TEST 8: Simulate synchronization failure & crash recovery without corrupting index
        conn = get_registry_conn()
        with transaction(conn):
            conn.execute(
                """
                INSERT INTO sync_queue (project_id, event_type, file_path, status, attempts, max_retries, created_at, updated_at, next_retry_at)
                VALUES (?, 'file_modified', 'app.py', 'processing', 0, 3, '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z', '')
                """,
                (pid_a,),
            )
            conn.execute(
                """
                INSERT INTO sync_queue (project_id, event_type, file_path, status, attempts, max_retries, created_at, updated_at, next_retry_at)
                VALUES ('nonexistent_id', 'file_modified', 'x.py', 'pending', 0, 1, '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z', '')
                """
            )
        conn.close()
        recovered = sync_engine.recover_crashed_jobs()
        assert recovered == 1, f"Expected 1 crashed job recovered, got {recovered}"
        q_res = sync_engine.process_queue()
        assert q_res["processed"] >= 1
        assert intelligence.find_symbol(pid_a, "main_handler")["symbols"], "Index corrupted after failure!"
        print("[PASS] TEST 8: Crash recovery & failed job handling without index corruption")

        # TEST 9: Modify a database schema -> database knowledge & intelligence updated
        (proj_a / "schema.sql").write_text(
            "CREATE TABLE users (id INTEGER PRIMARY KEY, username TEXT NOT NULL);\n"
            "CREATE TABLE sessions (id TEXT PRIMARY KEY, user_id INTEGER);\n"
        )
        sync_engine.sync_project(pid_a)
        mem_db = memory.get_project_memory(pid_a, category="database_knowledge")
        assert any("sessions" in e["content"] for e in mem_db["entries"])
        print("[PASS] TEST 9: Modify database schema -> database memory & intelligence updated")

        # TEST 10: Run offline (FTS5 search, impact analysis, secret scrubbing, skill staging)
        search_res = intelligence.search_code(pid_a, "main_handler")
        assert len(search_res["results"]) >= 1
        impact_res = intelligence.analyze_impact(pid_a, "helper_fn")
        assert "app.py" in impact_res["impacted_files"]

        sec_res = memory.update_project_memory(
            pid_a, "constraints", "Secret Test", "api_key=AIzaSyDummySecretKey123456789012345"
        )
        assert "google_api_key" in sec_res["redacted_secrets"]
        stored_sec = memory.search_memory(pid_a, "Secret Test")["results"][0]["content"]
        assert "AIzaSyDummy" not in stored_sec

        opp = skill_manager.discover_skill_opportunities(pid_a)
        assert len(opp["opportunities"]) >= 1
        print("[PASS] TEST 10: Offline FTS5 search, impact analysis, secret scrubbing & skill discovery")

        print("\nALL 10 E2E TESTS PASSED!")
    finally:
        shutil.rmtree(tmp_root, ignore_errors=True)


if __name__ == "__main__":
    run_tests()
