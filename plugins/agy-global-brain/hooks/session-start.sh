#!/usr/bin/env bash
set -euo pipefail
cat > /dev/null || true

CLI="/data/data/com.termux/files/home/.gemini/config/plugins/agy-global-brain/brain_core/cli.py"
PY="/data/data/com.termux/files/usr/bin/python3"

summary="$("$PY" "$CLI" discover "$PWD" 2>/dev/null | "$PY" -c '
import json, sys
try:
    d = json.load(sys.stdin)
    langs = ", ".join(d.get("languages", [])[:4]) or "none"
    print(f"[Global Brain] Project: {d.get(\"name\")} ({d.get(\"project_id\")}) | Languages: {langs} | Files: {d.get(\"total_files\", 0)}")
except Exception:
    print("")
' 2>/dev/null || true)"

# Queue background incremental sync if daemon is running, otherwise fast discover is already done
"$PY" "$CLI" enqueue session_start --project "$PWD" >/dev/null 2>&1 || true

SUMMARY_ENV="$summary" "$PY" -c '
import json, os
msg = os.environ.get("SUMMARY_ENV", "")
if msg:
    print(json.dumps({"systemMessage": msg, "suppressOutput": True}))
else:
    print(json.dumps({"suppressOutput": True}))
' 2>/dev/null || echo '{"suppressOutput": true}'
exit 0
