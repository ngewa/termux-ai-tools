---
name: project-brain-sync
description: Synchronize, reconcile, and validate consistency of project intelligence and memory, or manage the background watcher daemon.
---

# Synchronization & Reconciliation Workflow

- Check status: `get_sync_status`
- Incremental sync: `sync_project(full=False)`
- Full rebuild: `rebuild_index()`
- Git & filesystem reconciliation: `reconcile_changes()`
- Integrity check: `validate_consistency()`
- CLI daemon management: `agy-brain daemon start | stop | status`
