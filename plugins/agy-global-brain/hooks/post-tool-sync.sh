#!/usr/bin/env bash
set -euo pipefail
cat > /dev/null || true

CLI="/data/data/com.termux/files/home/.gemini/config/plugins/agy-global-brain/brain_core/cli.py"
PY="/data/data/com.termux/files/usr/bin/python3"

"$PY" "$CLI" enqueue file_modified --project "$PWD" >/dev/null 2>&1 || true
echo '{"suppressOutput": true}'
exit 0
