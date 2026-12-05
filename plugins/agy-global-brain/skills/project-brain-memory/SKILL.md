---
name: project-brain-memory
description: Manage persistent, 9-category project memory with source references, versioning, secret scrubbing, and freshness validation.
---

# Project Memory Workflow

Use the `project-brain` MCP tools (`get_project_memory`, `search_memory`, `update_project_memory`, `validate_memory`, `get_memory_history`) to maintain accurate project knowledge across sessions.

## Categories
1. `project_profile` — Purpose, stack, languages, frameworks
2. `architecture` — Module boundaries, data flow, entrypoints
3. `technical_decisions` — ADRs, trade-offs, historical rationale
4. `coding_conventions` — Style, patterns, naming, error handling
5. `database_knowledge` — Tables, schemas, migrations, relations
6. `api_knowledge` — Endpoints, payloads, auth contracts
7. `bug_solutions` — Root causes and verified fixes
8. `change_history` — Significant milestones and refactors
9. `constraints` — Environment limits, security, performance bounds

## Rules
- Always include `source_refs` (relative file paths) so `validate_memory` can detect staleness.
- Never store secrets; `update_project_memory` automatically scrubs detected credentials.
- Mark superseded decisions as `fact_type="historical"` rather than deleting context.
