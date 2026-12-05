"""MCP Server for AGY Global Project Brain (FastMCP over stdio)."""

from __future__ import annotations

import inspect
import json
import sys
import types
from pathlib import Path
from typing import Any, Callable, Union, get_args, get_origin, get_type_hints

# Ensure plugin root is importable regardless of CWD
PLUGIN_ROOT = Path(__file__).resolve().parent.parent
if str(PLUGIN_ROOT) not in sys.path:
    sys.path.insert(0, str(PLUGIN_ROOT))

try:
    from fastmcp import FastMCP
except ImportError:
    class FastMCP:  # type: ignore[no-redef]
        """Lightweight pure-Python MCP JSON-RPC 2.0 stdio server fallback."""

        def __init__(self, name: str, version: str = "1.0.0") -> None:
            self.name = name
            self.version = version
            self._tools: dict[str, tuple[Callable[..., Any], dict[str, Any]]] = {}

        @staticmethod
        def _type_to_schema(annotation: Any) -> dict[str, Any]:
            if annotation is inspect.Parameter.empty or annotation is Any:
                return {"type": "string"}
            origin = get_origin(annotation)
            if origin in (Union, types.UnionType):
                non_none = [a for a in get_args(annotation) if a is not type(None)]
                if len(non_none) == 1:
                    return FastMCP._type_to_schema(non_none[0])
                return {"type": "string"}
            if origin is list:
                args = get_args(annotation)
                item_schema = FastMCP._type_to_schema(args[0]) if args else {"type": "string"}
                return {"type": "array", "items": item_schema}
            if origin is dict:
                return {"type": "object"}
            if annotation is str:
                return {"type": "string"}
            if annotation is bool:
                return {"type": "boolean"}
            if annotation is int:
                return {"type": "integer"}
            if annotation is float:
                return {"type": "number"}
            return {"type": "string"}

        def tool(self) -> Callable[[Callable[..., Any]], Callable[..., Any]]:
            def decorator(fn: Callable[..., Any]) -> Callable[..., Any]:
                sig = inspect.signature(fn)
                try:
                    hints = get_type_hints(fn)
                except Exception:
                    hints = {}
                properties: dict[str, Any] = {}
                required: list[str] = []
                for param_name, param in sig.parameters.items():
                    ann = hints.get(param_name, param.annotation)
                    prop_schema = self._type_to_schema(ann)
                    if param.default is inspect.Parameter.empty:
                        required.append(param_name)
                    elif param.default is not None:
                        prop_schema["default"] = param.default
                    properties[param_name] = prop_schema
                input_schema: dict[str, Any] = {
                    "type": "object",
                    "properties": properties,
                }
                if required:
                    input_schema["required"] = required
                spec = {
                    "name": fn.__name__,
                    "description": (inspect.getdoc(fn) or "").strip(),
                    "inputSchema": input_schema,
                }
                self._tools[fn.__name__] = (fn, spec)
                return fn
            return decorator

        def _handle_message(self, msg: dict[str, Any]) -> dict[str, Any] | None:
            method = msg.get("method")
            msg_id = msg.get("id")

            if method == "initialize":
                client_proto = (msg.get("params") or {}).get("protocolVersion") or "2024-11-05"
                return {
                    "jsonrpc": "2.0",
                    "id": msg_id,
                    "result": {
                        "protocolVersion": client_proto,
                        "capabilities": {"tools": {}},
                        "serverInfo": {"name": self.name, "version": self.version},
                    },
                }
            if method == "ping":
                return {"jsonrpc": "2.0", "id": msg_id, "result": {}}
            if method and method.startswith("notifications/"):
                return None
            if msg_id is None:
                return None
            if method == "tools/list":
                return {
                    "jsonrpc": "2.0",
                    "id": msg_id,
                    "result": {"tools": [spec for _, spec in self._tools.values()]},
                }
            if method == "tools/call":
                params = msg.get("params") or {}
                tool_name = params.get("name")
                arguments = params.get("arguments") or {}
                entry = self._tools.get(tool_name)
                if entry is None:
                    return {
                        "jsonrpc": "2.0",
                        "id": msg_id,
                        "result": {
                            "content": [{"type": "text", "text": f"Unknown tool: {tool_name}"}],
                            "isError": True,
                        },
                    }
                fn, _ = entry
                try:
                    result = fn(**arguments)
                    text = result if isinstance(result, str) else json.dumps(result, indent=2)
                    return {
                        "jsonrpc": "2.0",
                        "id": msg_id,
                        "result": {"content": [{"type": "text", "text": text}]},
                    }
                except Exception as exc:
                    return {
                        "jsonrpc": "2.0",
                        "id": msg_id,
                        "result": {
                            "content": [{"type": "text", "text": f"Error: {exc}"}],
                            "isError": True,
                        },
                    }
            return {
                "jsonrpc": "2.0",
                "id": msg_id,
                "error": {"code": -32601, "message": f"Method not found: {method}"},
            }

        def run(self) -> None:
            for line in sys.stdin:
                line = line.strip()
                if not line:
                    continue
                try:
                    req = json.loads(line)
                    resp = self._handle_message(req)
                    if resp is not None:
                        sys.stdout.write(json.dumps(resp) + "\n")
                        sys.stdout.flush()
                except Exception as exc:
                    err_resp = {
                        "jsonrpc": "2.0",
                        "id": None,
                        "error": {"code": -32700, "message": f"Parse error: {exc}"},
                    }
                    sys.stdout.write(json.dumps(err_resp) + "\n")
                    sys.stdout.flush()

from brain_core import (
    agent_router,
    daemon,
    discovery,
    intelligence,
    memory,
    skill_manager,
    sync_engine,
)

mcp = FastMCP("agy-global-brain")


# --- PROJECT MANAGEMENT ---

@mcp.tool()
def discover_project(path: str | None = None) -> str:
    """Discover a project at path (or CWD), detect languages/frameworks/git, and register it globally."""
    return json.dumps(discovery.discover_and_register(path), indent=2)


@mcp.tool()
def register_project(path: str) -> str:
    """Explicitly register a project directory and run initial sync."""
    return json.dumps(sync_engine.sync_project(path, full=False), indent=2)


@mcp.tool()
def list_projects() -> str:
    """List all globally registered projects."""
    return json.dumps({"projects": discovery.list_all_projects()}, indent=2)


@mcp.tool()
def get_project_status(project: str | None = None) -> str:
    """Get combined discovery, intelligence, memory, and sync status for a project."""
    proj = discovery.resolve_project(project)
    pid = proj["project_id"]
    return json.dumps(
        {
            "project": proj,
            "architecture": intelligence.inspect_architecture(pid),
            "sync": sync_engine.get_sync_status(pid),
            "daemon": daemon.get_daemon_status(),
        },
        indent=2,
    )


# --- MEMORY ---

@mcp.tool()
def search_memory(query: str, project: str | None = None, category: str | None = None) -> str:
    """Search persistent project memory entries by keyword."""
    return json.dumps(memory.search_memory(project, query, category), indent=2)


@mcp.tool()
def get_project_memory(project: str | None = None, category: str | None = None) -> str:
    """Retrieve persistent project memory entries (optionally filtered by category)."""
    return json.dumps(memory.get_project_memory(project, category), indent=2)


@mcp.tool()
def update_project_memory(
    category: str,
    title: str,
    content: str,
    source_refs: list[str] | None = None,
    fact_type: str = "current",
    confidence: str = "high",
    project: str | None = None,
) -> str:
    """Create or incrementally update a project memory entry (with secret scrubbing & versioning)."""
    return json.dumps(
        memory.update_project_memory(
            project, category, title, content, source_refs, fact_type, confidence
        ),
        indent=2,
    )


@mcp.tool()
def validate_memory(project: str | None = None) -> str:
    """Validate project memory freshness against actual source files and mark stale entries."""
    return json.dumps(memory.validate_memory(project), indent=2)


@mcp.tool()
def get_memory_history(category: str | None = None, project: str | None = None) -> str:
    """List versioned snapshots of project memory."""
    return json.dumps(memory.get_memory_history(project, category), indent=2)


# --- INTELLIGENCE ---

@mcp.tool()
def search_code(query: str, project: str | None = None, limit: int = 20) -> str:
    """Search indexed source code symbols, signatures, docstrings, and snippets."""
    return json.dumps(intelligence.search_code(project, query, limit), indent=2)


@mcp.tool()
def find_symbol(name: str, kind: str | None = None, project: str | None = None) -> str:
    """Find functions, methods, classes, interfaces, or structs by name."""
    return json.dumps(intelligence.find_symbol(project, name, kind), indent=2)


@mcp.tool()
def get_dependencies(file_or_symbol: str, project: str | None = None) -> str:
    """Inspect imports and outgoing calls for a file or symbol."""
    return json.dumps(intelligence.get_dependencies(project, file_or_symbol), indent=2)


@mcp.tool()
def get_callers(symbol_name: str, project: str | None = None) -> str:
    """Find all call sites invoking a given symbol."""
    return json.dumps(intelligence.get_callers(project, symbol_name), indent=2)


@mcp.tool()
def analyze_impact(file_or_symbol: str, project: str | None = None) -> str:
    """Analyze direct and transitive callers/importers affected by changing a file or symbol."""
    return json.dumps(intelligence.analyze_impact(project, file_or_symbol), indent=2)


@mcp.tool()
def inspect_architecture(project: str | None = None) -> str:
    """Inspect language breakdown, DB schemas, API endpoints, and largest files."""
    return json.dumps(intelligence.inspect_architecture(project), indent=2)


@mcp.tool()
def detect_duplicates(project: str | None = None) -> str:
    """Detect duplicate functions or classes across the codebase by normalized body hash."""
    return json.dumps(intelligence.detect_duplicates(project), indent=2)


# --- SYNCHRONIZATION ---

@mcp.tool()
def get_sync_status(project: str | None = None) -> str:
    """Get synchronization status, pending/failed queue jobs, and recent sync history."""
    return json.dumps(sync_engine.get_sync_status(project), indent=2)


@mcp.tool()
def sync_project(project: str | None = None, full: bool = False) -> str:
    """Run incremental (or full) discovery, indexing, memory sync, and validation."""
    return json.dumps(sync_engine.sync_project(project, full=full), indent=2)


@mcp.tool()
def rebuild_index(project: str | None = None) -> str:
    """Force a full rebuild of the project's code intelligence index."""
    return json.dumps(sync_engine.sync_project(project, full=True), indent=2)


@mcp.tool()
def reconcile_changes(project: str | None = None) -> str:
    """Reconcile Git branch/HEAD state and filesystem fingerprints."""
    return json.dumps(sync_engine.reconcile_changes(project), indent=2)


@mcp.tool()
def validate_consistency(project: str | None = None) -> str:
    """Validate consistency between disk files, intelligence.db, and memory."""
    return json.dumps(sync_engine.validate_consistency(project), indent=2)


# --- SKILLS ---

@mcp.tool()
def discover_skill_opportunities(project: str | None = None) -> str:
    """Analyze project patterns to propose reusable global skills."""
    return json.dumps(skill_manager.discover_skill_opportunities(project), indent=2)


@mcp.tool()
def evaluate_skill(skill_name: str, success: bool | None = None) -> str:
    """Validate a skill's structure and record/inspect its performance metrics."""
    return json.dumps(skill_manager.evaluate_skill(skill_name, success), indent=2)


@mcp.tool()
def propose_skill_update(
    skill_name: str,
    content: str,
    rationale: str,
    auto_apply: bool = False,
) -> str:
    """Stage a new or updated skill proposal (requires approval unless auto_apply=True)."""
    return json.dumps(skill_manager.propose_skill_update(skill_name, content, rationale, auto_apply), indent=2)


@mcp.tool()
def rollback_skill(skill_name: str, version: int | None = None) -> str:
    """Roll back an active skill to a previous saved version."""
    return json.dumps(skill_manager.rollback_skill(skill_name, version), indent=2)


# --- AGENT DISCOVERY & AUTO-ROUTING ---

@mcp.tool()
def list_available_agents() -> str:
    """Dynamically list all global agents in ~/.gemini/config/agents/ and builtin subagents."""
    return json.dumps(agent_router.list_available_agents(), indent=2)


@mcp.tool()
def route_task(task_description: str, top_k: int = 3) -> str:
    """Recommend the best specialist subagent(s) to invoke for a given task."""
    return json.dumps(agent_router.route_task(task_description, top_k), indent=2)


if __name__ == "__main__":
    mcp.run()
