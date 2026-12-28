#!/data/data/com.termux/files/usr/bin/bash
set -e

# ==============================================================================
# Test Suite for Antigravity DB Digest & Slimmer (agy-digest.sh)
# Repository: https://github.com/ngewa/termux-ai-tools
# ==============================================================================

TOOLS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIGEST_BIN="$TOOLS_DIR/bin/agy-digest.sh"

GREEN="\033[32m"
RED="\033[31m"
BOLD="\033[1m"
RESET="\033[0m"

PASSED=0
FAILED=0

assert_contains() {
    local name="$1" needle="$2" haystack="$3"
    if printf '%s' "$haystack" | grep -qF "$needle"; then
        echo -e "  [${GREEN}PASS${RESET}] $name"
        PASSED=$((PASSED + 1))
    else
        echo -e "  [${RED}FAIL${RESET}] $name (expected: '$needle')"
        FAILED=$((FAILED + 1))
    fi
}

TEST_ROOT=$(mktemp -d "${TMPDIR:-/data/data/com.termux/files/usr/tmp}/test_agy_digest.XXXXXX")
trap 'rm -rf "$TEST_ROOT"' EXIT

export HOME="$TEST_ROOT"
CONV_DIR="$TEST_ROOT/.gemini/antigravity-cli/conversations"
OUT_DIR="$TEST_ROOT/out"
mkdir -p "$CONV_DIR" "$OUT_DIR"

# Build a synthetic Antigravity conversation .db with minimal protobuf payloads
python3 - "$CONV_DIR/11111111-2222-3333-4444-555555555555.db" << 'PYEOF'
import sqlite3, sys, json

def varint(n):
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        if n:
            out.append(b | 0x80)
        else:
            out.append(b)
            break
    return bytes(out)

def field_bytes(fn, data: bytes):
    return varint((fn << 3) | 2) + varint(len(data)) + data

def field_varint(fn, val: int):
    return varint((fn << 3) | 0) + varint(val)

def meta_ts(ts: int):
    return field_bytes(5, field_bytes(1, field_varint(1, ts)))

db_path = sys.argv[1]
con = sqlite3.connect(db_path)
con.execute("CREATE TABLE trajectory_metadata_blob (id TEXT PRIMARY KEY, data BLOB)")
con.execute("CREATE TABLE steps (idx INTEGER PRIMARY KEY, step_type INTEGER, step_payload BLOB)")

con.execute("INSERT INTO trajectory_metadata_blob VALUES ('main', ?)", (b"file:///tmp/demo-project\x00",))

# step 0: user prompt (step_type=14)
p_user = meta_ts(1790000000) + field_bytes(19, field_bytes(2, b"Tolong cek bug pada auth.py"))
con.execute("INSERT INTO steps VALUES (0, 14, ?)", (p_user,))

# step 1: tool call (step_type=132)
args = json.dumps({"Path": "/tmp/demo-project/auth.py", "Target": "a", "Replacement": "b"}).encode()
p_tool = meta_ts(1790000005) + field_bytes(5, field_bytes(4, field_bytes(2, b"edit_file") + field_bytes(3, args)))
con.execute("INSERT INTO steps VALUES (1, 132, ?)", (p_tool,))

# step 2: error (step_type=17)
p_err = meta_ts(1790000008) + field_bytes(24, field_bytes(2, b"API error: transient timeout"))
con.execute("INSERT INTO steps VALUES (2, 17, ?)", (p_err,))

# step 3: assistant response (step_type=15)
p_asst = meta_ts(1790000010) + field_bytes(20, field_bytes(1, b"Bug di auth.py sudah diperbaiki.") + field_bytes(3, b"internal thought"))
con.execute("INSERT INTO steps VALUES (3, 15, ?)", (p_asst,))

con.commit()
con.close()
PYEOF

echo -e "${BOLD}=== Test agy-digest.sh ===${RESET}"

LIST_OUT=$(bash "$DIGEST_BIN" list)
assert_contains "list shows synthetic conv id" "11111111-2222-3333-4444-555555555555" "$LIST_OUT"
assert_contains "list shows workspace" "/tmp/demo-project" "$LIST_OUT"

DIG_OUT=$(bash "$DIGEST_BIN" digest "11111111" --format both --out "$OUT_DIR")
assert_contains "digest prints Markdown ok" "Markdown :" "$DIG_OUT"
assert_contains "digest prints Slim DB ok" "Slim DB  :" "$DIG_OUT"

MD_FILE="$OUT_DIR/11111111-2222-3333-4444-555555555555.digest.md"
DB_FILE="$OUT_DIR/11111111-2222-3333-4444-555555555555.slim.db"

MD_CONTENT=$(cat "$MD_FILE")
assert_contains "md contains user prompt" "Tolong cek bug pada auth.py" "$MD_CONTENT"
assert_contains "md contains assistant reply" "Bug di auth.py sudah diperbaiki." "$MD_CONTENT"
assert_contains "md excludes internal thought" "" "${MD_CONTENT}"
if printf '%s' "$MD_CONTENT" | grep -qF "internal thought"; then
    echo -e "  [${RED}FAIL${RESET}] md should not contain internal thought"
    FAILED=$((FAILED + 1))
else
    echo -e "  [${GREEN}PASS${RESET}] md excludes internal thought"
    PASSED=$((PASSED + 1))
fi
assert_contains "md contains touched file" "/tmp/demo-project/auth.py" "$MD_CONTENT"
assert_contains "md contains error" "API error: transient timeout" "$MD_CONTENT"

DB_CHECK=$(python3 -c "
import sqlite3
c = sqlite3.connect('$DB_FILE')
print('turns:', c.execute('SELECT COUNT(*) FROM turns').fetchone()[0])
print('tools:', c.execute('SELECT tool_name, call_count FROM tools_summary').fetchone())
print('files:', c.execute('SELECT path FROM touched_files').fetchone()[0])
print('errors:', c.execute('SELECT COUNT(*) FROM errors').fetchone()[0])
")
assert_contains "slim db has 2 turns" "turns: 2" "$DB_CHECK"
assert_contains "slim db has edit_file" "('edit_file', 1)" "$DB_CHECK"
assert_contains "slim db has touched file" "/tmp/demo-project/auth.py" "$DB_CHECK"
assert_contains "slim db has 1 error" "errors: 1" "$DB_CHECK"

echo -e "\nPassed: $PASSED, Failed: $FAILED"
[ "$FAILED" -eq 0 ]
