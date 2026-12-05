---
name: project-brain-intelligence
description: Query tree-sitter code intelligence, symbol definitions, call graphs, dependency impact, architecture, and duplicate code.
---

# Project Intelligence Workflow

Use `search_code`, `find_symbol`, `get_dependencies`, `get_callers`, `analyze_impact`, `inspect_architecture`, and `detect_duplicates` from the `project-brain` MCP server.

## Before Refactoring or Editing
1. Run `find_symbol` or `search_code` to locate exact definitions.
2. Run `analyze_impact` on the target file or symbol to find all importers and transitive callers.
3. Read the affected source files directly before applying edits.
4. Complement with `code-review-graph` MCP tools when a `.code-review-graph/` index is present.
