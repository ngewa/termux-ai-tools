#!/data/data/com.termux/files/usr/bin/bash
set -e

# ==============================================================================
# Test Suite for AI Usage Statistics (Custom Targets & Watch Mode)
# Repository: https://github.com/ngewa/termux-ai-tools
# ==============================================================================

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
TOOLS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
USAGE_BIN="$TOOLS_DIR/bin/usage-stats.sh"

GREEN="\033[32m"
RED="\033[31m"
BOLD="\033[1m"
RESET="\033[0m"

PASSED=0
FAILED=0

clean_ansi() {
    printf '%s' "$1" | sed 's/\x1b\[[0-9;]*m//g'
}

assert_contains() {
    local test_name="$1"
    local needle="$2"
    local haystack
    haystack=$(clean_ansi "$3")
    if printf '%s' "$haystack" | grep -qF "$needle"; then
        echo -e "  [${GREEN}PASS${RESET}] $test_name"
        PASSED=$((PASSED + 1))
    else
        echo -e "  [${RED}FAIL${RESET}] $test_name (expected: '$needle')"
        FAILED=$((FAILED + 1))
    fi
}

assert_not_contains() {
    local test_name="$1"
    local needle="$2"
    local haystack
    haystack=$(clean_ansi "$3")
    if printf '%s' "$haystack" | grep -qF "$needle"; then
        echo -e "  [${RED}FAIL${RESET}] $test_name (unexpected: '$needle')"
        FAILED=$((FAILED + 1))
    else
        echo -e "  [${GREEN}PASS${RESET}] $test_name"
        PASSED=$((PASSED + 1))
    fi
}

# Setup isolated mock HOME
TEST_ROOT=$(mktemp -d "${TMPDIR:-/data/data/com.termux/files/usr/tmp}/test_usage.XXXXXX")
trap 'rm -rf "$TEST_ROOT"' EXIT

mkdir -p "$TEST_ROOT/.local/share/opencode" \
         "$TEST_ROOT/.gemini/antigravity-cli/conversations" \
         "$TEST_ROOT/.gemini/antigravity-cli/brain/conv1/.system_generated/logs" \
         "$TEST_ROOT/.commandcode/projects/proj1"

python3 - "$TEST_ROOT/.local/share/opencode/opencode.db" << 'PYEOF'
import sqlite3, sys, time, json
conn = sqlite3.connect(sys.argv[1])
conn.execute("CREATE TABLE session_message (id TEXT PRIMARY KEY, session_id TEXT, time_created INTEGER, data TEXT, type TEXT)")
conn.execute("CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT, time_created INTEGER, data TEXT)")
now_ms = int(time.time() * 1000)
v2_data = json.dumps({"tokens": {"input": 100, "output": 50, "cache": {"read": 0, "write": 0}}, "cost": 0, "model": {"providerID": "openai", "id": "gpt-5"}})
v1_data = json.dumps({"role": "assistant", "tokens": {"input": 20, "output": 10, "cache": {"read": 0, "write": 0}}, "cost": 0, "providerID": "anthropic", "modelID": "claude"})
conn.execute("INSERT INTO session_message VALUES ('m2', 's2', ?, ?, 'assistant')", (now_ms, v2_data))
conn.execute("INSERT INTO message VALUES ('m1', 's1', ?, ?)", (now_ms, v1_data))
conn.commit()
conn.close()
PYEOF

echo '{"created_at":"2026-12-05T10:00:00Z","input_tokens":42,"output_tokens":8}' > "$TEST_ROOT/.gemini/antigravity-cli/brain/conv1/.system_generated/logs/transcript_full.jsonl"
echo '{"type":"message","timestamp":"2026-12-05T10:00:00Z","model":"cc-model","usage":{"inputTokens":15,"outputTokens":5}}' > "$TEST_ROOT/.commandcode/projects/proj1/sess1.jsonl"

echo -e "${BOLD}=== Test AI Usage Statistics ===${RESET}"

# 1. Syntax check
if bash -n "$USAGE_BIN"; then
    echo -e "  [${GREEN}PASS${RESET}] bash -n syntax check"
    PASSED=$((PASSED + 1))
else
    echo -e "  [${RED}FAIL${RESET}] bash -n syntax check"
    FAILED=$((FAILED + 1))
fi

# 2. Default (all)
OUT_ALL=$(HOME="$TEST_ROOT" bash "$USAGE_BIN" --days 1)
assert_contains "Default menampilkan OpenCode" "OpenCode Usage Statistics" "$OUT_ALL"
assert_contains "Default menampilkan AGY" "Antigravity (AGY) Usage Statistics" "$OUT_ALL"
assert_contains "Default menampilkan Command Code" "Command Code Usage Statistics" "$OUT_ALL"

# 3. Single custom: agy
OUT_AGY=$(HOME="$TEST_ROOT" bash "$USAGE_BIN" agy --days 1)
assert_contains "agy menampilkan AGY" "Antigravity (AGY) Usage Statistics" "$OUT_AGY"
assert_not_contains "agy tidak menampilkan OpenCode" "OpenCode" "$OUT_AGY"
assert_not_contains "agy tidak menampilkan Command Code" "Command Code" "$OUT_AGY"

# 4. Single custom: oc2
OUT_OC2=$(HOME="$TEST_ROOT" bash "$USAGE_BIN" oc2 --days 1)
assert_contains "oc2 menampilkan header oc2" "OpenCode v2 (oc2) Usage Stats" "$OUT_OC2"
assert_contains "oc2 menampilkan v2 session_message" "v2 · session_message" "$OUT_OC2"
assert_not_contains "oc2 tidak menampilkan v1 legacy" "v1 · message" "$OUT_OC2"
assert_not_contains "oc2 tidak menampilkan AGY" "Antigravity" "$OUT_OC2"
assert_not_contains "oc2 tidak menampilkan Command Code" "Command Code" "$OUT_OC2"

# 5. Single custom: cmdcode
OUT_CC=$(HOME="$TEST_ROOT" bash "$USAGE_BIN" cmdcode --days 1)
assert_contains "cmdcode menampilkan Command Code" "Command Code Usage Statistics" "$OUT_CC"
assert_not_contains "cmdcode tidak menampilkan OpenCode" "OpenCode" "$OUT_CC"
assert_not_contains "cmdcode tidak menampilkan AGY" "Antigravity" "$OUT_CC"

# 6. Multi-custom tanpa spasi: agy,oc2
OUT_MULTI1=$(HOME="$TEST_ROOT" bash "$USAGE_BIN" agy,oc2 --days 1)
assert_contains "agy,oc2 menampilkan oc2" "OpenCode v2 (oc2) Usage Stats" "$OUT_MULTI1"
assert_contains "agy,oc2 menampilkan AGY" "Antigravity (AGY) Usage Statistics" "$OUT_MULTI1"
assert_not_contains "agy,oc2 tidak menampilkan Command Code" "Command Code" "$OUT_MULTI1"
assert_not_contains "agy,oc2 tidak menampilkan v1 legacy" "v1 · message" "$OUT_MULTI1"

# 7. Multi-custom dengan spasi setelah koma: agy, oc2
OUT_MULTI2=$(HOME="$TEST_ROOT" bash "$USAGE_BIN" agy, oc2 --days 1)
assert_contains "agy, oc2 menampilkan oc2" "OpenCode v2 (oc2) Usage Stats" "$OUT_MULTI2"
assert_contains "agy, oc2 menampilkan AGY" "Antigravity (AGY) Usage Statistics" "$OUT_MULTI2"
assert_not_contains "agy, oc2 tidak menampilkan Command Code" "Command Code" "$OUT_MULTI2"

# 8. Watch mode (--once)
OUT_WATCH=$(HOME="$TEST_ROOT" bash "$USAGE_BIN" watch agy,oc2 --once --days 1)
assert_contains "watch menampilkan header live refresh" "ai usage watch" "$OUT_WATCH"
assert_contains "watch menampilkan info interval" "live refresh tiap 60s, Ctrl-C berhenti" "$OUT_WATCH"
assert_contains "watch agy,oc2 menampilkan AGY" "Antigravity (AGY) Usage Statistics" "$OUT_WATCH"
assert_contains "watch agy,oc2 menampilkan oc2" "OpenCode v2 (oc2) Usage Stats" "$OUT_WATCH"
assert_not_contains "watch agy,oc2 tidak menampilkan Command Code" "Command Code" "$OUT_WATCH"

# 9. Invalid target fails cleanly
if OUT_ERR=$(HOME="$TEST_ROOT" bash "$USAGE_BIN" nope 2>&1); then
    echo -e "  [${RED}FAIL${RESET}] invalid target harus mengembalikan exit != 0"
    FAILED=$((FAILED + 1))
else
    assert_contains "invalid target menampilkan pesan error" "Target tidak dikenal" "$OUT_ERR"
fi

echo ""
echo -e "Hasil: ${GREEN}$PASSED passed${RESET}, ${RED}$FAILED failed${RESET}"
[ "$FAILED" -eq 0 ]
