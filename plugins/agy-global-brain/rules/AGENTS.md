# AGY Global Project Brain — Operational Rules

1. **Targeted Context Retrieval Before Coding**:
   - Identify the active project (`discover_project` or `get_project_status`).
   - Check memory freshness (`validate_memory` / `search_memory`) and search relevant symbols (`search_code`, `find_symbol`, `analyze_impact`) instead of loading entire repositories into context.
   - Always read the actual source files before modifying them; source code takes precedence over stale documentation.

2. **Isolated Project Namespaces & Security**:
   - Never mix memory or code intelligence across different projects.
   - Never store credentials, API keys, passwords, tokens, or `.env` secrets in memory.
   - Never modify unrelated project files or overwrite global configuration silently.

3. **Incremental Memory & Sync**:
   - Record verified architectural decisions, conventions, database/API changes, and bug solutions incrementally using `update_project_memory` with `source_refs`.
   - Distinguish `current` facts from `historical` decisions.
   - After significant edits, ensure `sync_project` or the background sync daemon updates the index.
