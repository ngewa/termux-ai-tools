"""Multi-language source code parser using tree-sitter with regex fallbacks."""

from __future__ import annotations

import ast
import hashlib
import json
import re
from pathlib import Path
from typing import Any

from .config import EXT_TO_LANGUAGE, scrub_secrets

try:
    from tree_sitter_language_pack import get_parser as _ts_get_parser
    HAS_TREE_SITTER = True
except Exception:
    HAS_TREE_SITTER = False
    _ts_get_parser = None  # type: ignore


TS_LANG_MAP = {
    "python": "python",
    "javascript": "javascript",
    "typescript": "typescript",
    "tsx": "tsx",
    "go": "go",
    "rust": "rust",
    "java": "java",
    "kotlin": "kotlin",
    "php": "php",
    "ruby": "ruby",
    "c": "c",
    "cpp": "cpp",
    "c_sharp": "c_sharp",
    "bash": "bash",
    "lua": "lua",
    "sql": "sql",
}

FUNC_NODE_TYPES = {
    "function_definition",
    "function_declaration",
    "method_definition",
    "method_declaration",
    "arrow_function",
    "function_item",
    "func_literal",
}

CLASS_NODE_TYPES = {
    "class_definition",
    "class_declaration",
    "interface_declaration",
    "struct_item",
    "struct_specifier",
    "enum_declaration",
    "enum_item",
    "type_declaration",
    "trait_item",
}

IMPORT_NODE_TYPES = {
    "import_statement",
    "import_from_statement",
    "import_declaration",
    "use_declaration",
    "include_directive",
    "preproc_include",
}

CALL_NODE_TYPES = {
    "call",
    "call_expression",
    "method_invocation",
    "function_call_expression",
}


def _node_text(node: Any, src: bytes) -> str:
    return src[node.start_byte:node.end_byte].decode("utf-8", errors="replace")


def _normalize_body_hash(text: str) -> str:
    """Normalize whitespace/comments for duplicate code detection."""
    lines = [ln.strip() for ln in text.splitlines() if ln.strip() and not ln.strip().startswith(("#", "//", "/*"))]
    if len(lines) < 3:
        return ""
    norm = "\n".join(lines)
    return hashlib.sha256(norm.encode("utf-8")).hexdigest()[:16]


def _extract_name(node: Any, src: bytes) -> str:
    for field in ("name", "declarator", "identifier"):
        child = node.child_by_field_name(field)
        if child is not None:
            if child.type in ("identifier", "type_identifier", "property_identifier", "field_identifier"):
                return _node_text(child, src)
            nested = _extract_name(child, src)
            if nested:
                return nested
    for child in node.children:
        if child.type in ("identifier", "type_identifier", "property_identifier", "name"):
            return _node_text(child, src)
    return ""


def _extract_docstring(node: Any, src: bytes, language: str) -> str:
    if language == "python":
        body = node.child_by_field_name("body")
        if body and body.children:
            first = body.children[0]
            if first.type == "expression_statement" and first.children:
                expr = first.children[0]
                if expr.type == "string":
                    return _node_text(expr, src).strip("\"' \n")[:300]
    return ""


def _parse_with_tree_sitter(rel_path: str, text: str, language: str) -> dict[str, Any] | None:
    if not HAS_TREE_SITTER or language not in TS_LANG_MAP:
        return None
    try:
        parser = _ts_get_parser(TS_LANG_MAP[language])
    except Exception:
        return None

    src = text.encode("utf-8", errors="replace")
    tree = parser.parse(src)
    symbols: list[dict[str, Any]] = []
    imports: list[dict[str, Any]] = []
    calls: list[dict[str, Any]] = []

    def walk(node: Any, current_class: str = "", current_func: str = "") -> None:
        ntype = node.type

        if ntype in CLASS_NODE_TYPES:
            cname = _extract_name(node, src)
            if cname:
                sig = _node_text(node, src).splitlines()[0][:200]
                symbols.append({
                    "name": cname,
                    "qualified_name": f"{current_class}.{cname}" if current_class else cname,
                    "kind": "interface" if "interface" in ntype else ("struct" if "struct" in ntype else "class"),
                    "signature": sig,
                    "docstring": _extract_docstring(node, src, language),
                    "start_line": node.start_point[0] + 1,
                    "end_line": node.end_point[0] + 1,
                    "parent_name": current_class,
                    "body_hash": _normalize_body_hash(_node_text(node, src)),
                })
                for ch in node.children:
                    walk(ch, cname, current_func)
                return

        if ntype in FUNC_NODE_TYPES:
            fname = _extract_name(node, src)
            if fname:
                qname = f"{current_class}.{fname}" if current_class else fname
                sig = _node_text(node, src).splitlines()[0][:200]
                symbols.append({
                    "name": fname,
                    "qualified_name": qname,
                    "kind": "method" if current_class else "function",
                    "signature": sig,
                    "docstring": _extract_docstring(node, src, language),
                    "start_line": node.start_point[0] + 1,
                    "end_line": node.end_point[0] + 1,
                    "parent_name": current_class,
                    "body_hash": _normalize_body_hash(_node_text(node, src)),
                })
                for ch in node.children:
                    walk(ch, current_class, qname)
                return

        if ntype in IMPORT_NODE_TYPES:
            raw = _node_text(node, src).strip()
            imports.append({
                "source_module": raw[:200],
                "imported_names": [],
                "line_number": node.start_point[0] + 1,
            })

        if ntype in CALL_NODE_TYPES and current_func:
            fn_node = node.child_by_field_name("function") or (node.children[0] if node.children else None)
            if fn_node is not None:
                callee = _node_text(fn_node, src).split(".")[-1].split("::")[-1].strip()
                if callee and len(callee) < 80 and callee.isidentifier():
                    calls.append({
                        "caller_name": current_func,
                        "callee_name": callee,
                        "line_number": node.start_point[0] + 1,
                    })

        for ch in node.children:
            walk(ch, current_class, current_func)

    walk(tree.root_node)
    return {"symbols": symbols, "imports": imports, "calls": calls}


def _extract_db_schemas(text: str) -> list[dict[str, Any]]:
    schemas: list[dict[str, Any]] = []
    # SQL CREATE TABLE
    for m in re.finditer(r"(?is)CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?[`\"']?(\w+)[`\"']?\s*\((.*?)\);", text):
        tname = m.group(1)
        body = m.group(2)
        cols = []
        for line in body.splitlines():
            line = line.strip().rstrip(",")
            if not line or line.upper().startswith(("PRIMARY ", "FOREIGN ", "UNIQUE ", "INDEX ", "KEY ", "CONSTRAINT ")):
                continue
            parts = line.split()
            if len(parts) >= 2:
                cols.append({"name": parts[0].strip("`\"'"), "type": parts[1]})
        line_no = text[:m.start()].count("\n") + 1
        schemas.append({"table_name": tname, "columns": cols, "line_number": line_no})

    # Prisma model
    for m in re.finditer(r"(?ms)^model\s+(\w+)\s*\{(.*?)\}", text):
        tname = m.group(1)
        cols = []
        for line in m.group(2).splitlines():
            line = line.strip()
            if not line or line.startswith(("//", "@@")):
                continue
            parts = line.split()
            if len(parts) >= 2:
                cols.append({"name": parts[0], "type": parts[1]})
        line_no = text[:m.start()].count("\n") + 1
        schemas.append({"table_name": tname, "columns": cols, "line_number": line_no})

    # SQLAlchemy __tablename__
    for m in re.finditer(r"(?ms)class\s+(\w+)\([^)]*\):.*?__tablename__\s*=\s*['\"](\w+)['\"]", text):
        line_no = text[:m.start()].count("\n") + 1
        schemas.append({"table_name": m.group(2), "columns": [], "line_number": line_no})

    return schemas


def _extract_api_endpoints(text: str) -> list[dict[str, Any]]:
    endpoints: list[dict[str, Any]] = []
    patterns = [
        # FastAPI / Flask: @app.get("/users") or @router.post("/items")
        re.compile(r"@\w+\.(get|post|put|patch|delete|options|head)\(\s*['\"]([^'\"]+)['\"]", re.IGNORECASE),
        # Express / Fastify: app.get('/users', handler) or router.post("/items", ...)
        re.compile(r"\b(?:app|router|fastify)\.(get|post|put|patch|delete)\(\s*['\"]([^'\"]+)['\"]", re.IGNORECASE),
        # Laravel: Route::get('/users', ...)
        re.compile(r"Route::(get|post|put|patch|delete|any)\(\s*['\"]([^'\"]+)['\"]", re.IGNORECASE),
        # Go Gin / Echo: r.GET("/users", ...)
        re.compile(r"\.\b(GET|POST|PUT|PATCH|DELETE)\(\s*['\"]([^'\"]+)['\"]"),
    ]
    for pat in patterns:
        for m in pat.finditer(text):
            line_no = text[:m.start()].count("\n") + 1
            endpoints.append({
                "method": m.group(1).upper(),
                "route_path": m.group(2),
                "handler_name": "",
                "line_number": line_no,
            })
    return endpoints


def _extract_config_entries(rel_path: str, text: str, language: str) -> list[dict[str, Any]]:
    entries: list[dict[str, Any]] = []
    name = Path(rel_path).name
    if language == "json" and name in {"package.json", "tsconfig.json", "composer.json"}:
        try:
            data = json.loads(text)
            if isinstance(data, dict):
                for k, v in data.items():
                    preview, _ = scrub_secrets(str(v)[:120])
                    entries.append({"key_name": k, "value_preview": preview})
        except Exception:
            pass
    elif name.startswith(".env"):
        for line in text.splitlines():
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            preview, _ = scrub_secrets(f"{k.strip()}={v.strip()}")
            entries.append({"key_name": k.strip(), "value_preview": preview[:120]})
    return entries


def _parse_python_ast(text: str) -> dict[str, Any] | None:
    """Stdlib AST fallback for Python when tree-sitter is unavailable."""
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return None
    lines = text.splitlines()
    symbols: list[dict[str, Any]] = []
    imports: list[dict[str, Any]] = []
    calls: list[dict[str, Any]] = []

    def visit(node: ast.AST, current_class: str = "", current_func: str = "") -> None:
        if isinstance(node, ast.ClassDef):
            qname = f"{current_class}.{node.name}" if current_class else node.name
            start = node.lineno
            end = getattr(node, "end_lineno", start) or start
            sig = lines[start - 1].strip() if 1 <= start <= len(lines) else f"class {node.name}"
            body_text = "\n".join(lines[start - 1 : end])
            symbols.append({
                "name": node.name,
                "qualified_name": qname,
                "kind": "class",
                "signature": sig[:240],
                "docstring": (ast.get_docstring(node) or "")[:300],
                "start_line": start,
                "end_line": end,
                "parent_name": current_class,
                "body_hash": _normalize_body_hash(body_text),
            })
            for ch in ast.iter_child_nodes(node):
                visit(ch, node.name, current_func)
            return

        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            qname = f"{current_class}.{node.name}" if current_class else node.name
            start = node.lineno
            end = getattr(node, "end_lineno", start) or start
            sig = lines[start - 1].strip() if 1 <= start <= len(lines) else f"def {node.name}"
            body_text = "\n".join(lines[start - 1 : end])
            symbols.append({
                "name": node.name,
                "qualified_name": qname,
                "kind": "method" if current_class else "function",
                "signature": sig[:240],
                "docstring": (ast.get_docstring(node) or "")[:300],
                "start_line": start,
                "end_line": end,
                "parent_name": current_class,
                "body_hash": _normalize_body_hash(body_text),
            })
            for ch in ast.iter_child_nodes(node):
                visit(ch, current_class, qname)
            return

        if isinstance(node, ast.Import):
            for alias in node.names:
                imports.append({
                    "source_module": alias.name,
                    "imported_names": [alias.asname or alias.name],
                    "line_number": node.lineno,
                })
        elif isinstance(node, ast.ImportFrom):
            mod = ("." * node.level) + (node.module or "")
            imports.append({
                "source_module": mod,
                "imported_names": [alias.name for alias in node.names],
                "line_number": node.lineno,
            })
        elif isinstance(node, ast.Call):
            callee = ""
            if isinstance(node.func, ast.Name):
                callee = node.func.id
            elif isinstance(node.func, ast.Attribute):
                callee = node.func.attr
            if callee:
                calls.append({
                    "caller_name": current_func or "<module>",
                    "callee_name": callee,
                    "line_number": node.lineno,
                })

        for ch in ast.iter_child_nodes(node):
            visit(ch, current_class, current_func)

    visit(tree)
    return {"symbols": symbols, "imports": imports, "calls": calls}


def parse_file(rel_path: str, content: str) -> dict[str, Any]:
    """Parse a source/config file and return extracted intelligence records."""
    ext = Path(rel_path).suffix.lower()
    language = EXT_TO_LANGUAGE.get(ext, "text")

    parsed = _parse_with_tree_sitter(rel_path, content, language)
    if parsed is None and language == "python":
        parsed = _parse_python_ast(content)
    if parsed is None:
        parsed = {"symbols": [], "imports": [], "calls": []}
        # Lightweight regex fallback for unsupported languages
        for m in re.finditer(r"^[ \t]*(?:export\s+)?(?:async\s+)?(def|function|fn|func|class|interface|struct)\s+([A-Za-z_]\w*)[^\n]*", content, re.MULTILINE):
            line_no = content[:m.start()].count("\n") + 1
            kw = m.group(1)
            kind = "class" if kw in {"class", "interface", "struct"} else "function"
            parsed["symbols"].append({
                "name": m.group(2),
                "qualified_name": m.group(2),
                "kind": kind,
                "signature": m.group(0).strip()[:240],
                "docstring": "",
                "start_line": line_no,
                "end_line": line_no,
                "parent_name": "",
                "body_hash": "",
            })

    db_schemas = _extract_db_schemas(content)
    api_endpoints = _extract_api_endpoints(content)
    config_entries = _extract_config_entries(rel_path, content, language)

    return {
        "language": language,
        "symbols": parsed["symbols"],
        "imports": parsed["imports"],
        "calls": parsed["calls"],
        "db_schemas": db_schemas,
        "api_endpoints": api_endpoints,
        "config_entries": config_entries,
    }
