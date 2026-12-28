#!/data/data/com.termux/files/usr/bin/bash
set -e

# ==============================================================================
# Termux AI Tools - Antigravity Conversation Digest & Slimmer (agy-digest.sh)
# Mengubah file .db percakapan Antigravity CLI yang besar (puluhan MB protobuf)
# menjadi ringkasan ringan (.digest.md dan/atau .slim.db) berisi poin penting.
# ==============================================================================

HOME_DIR="${HOME:-/data/data/com.termux/files/home}"
CONV_DIR="$HOME_DIR/.gemini/antigravity-cli/conversations"
OUT_DIR="$HOME_DIR/sessions-export/agy-digest"

GREEN="\033[32m"
YELLOW="\033[33m"
CYAN="\033[36m"
RED="\033[31m"
BOLD="\033[1m"
DIM="\033[2m"
RESET="\033[0m"

if ! command -v python3 >/dev/null 2>&1; then
    echo -e "${RED}[ERROR]${RESET} python3 diperlukan untuk menjalankan agy-digest."
    exit 1
fi

show_help() {
    echo -e "${BOLD}${CYAN}Termux AI Tools - Antigravity DB Digest & Slimmer${RESET}"
    echo ""
    echo "Penggunaan:"
    echo "  agy-digest.sh list [--min-mb N]                   Daftar .db percakapan diurutkan dari terbesar"
    echo "  agy-digest.sh digest <id|path.db> [opsi]          Ringkas satu .db menjadi .digest.md & .slim.db"
    echo "  agy-digest.sh all [--min-mb N] [opsi]             Ringkas semua .db di atas N MB (default: 1 MB)"
    echo ""
    echo "Opsi:"
    echo "  --format both|md|db        Format output (default: both)"
    echo "  --out <direktori>          Direktori output (default: ~/sessions-export/agy-digest)"
    echo "  --max-assistant-chars N    Batasi panjang tiap respons asisten ke N karakter (0 = penuh)"
    echo "  --min-mb N                 Filter ukuran minimum MB untuk list/all (default: 0 list, 1 all)"
    echo "  -h, --help                 Tampilkan bantuan ini"
}

run_python() {
    python3 - "$CONV_DIR" "$OUT_DIR" "$@" << 'PYEOF'
import sys
import os
import sqlite3
import json
import re
import datetime
from collections import Counter

CONV_DIR = sys.argv[1]
DEFAULT_OUT_DIR = sys.argv[2]
args = sys.argv[3:]


def fmt_size(b):
    if b < 1024:
        return f"{b} B"
    if b < 1024 * 1024:
        return f"{b / 1024:.1f} KB"
    return f"{b / (1024 * 1024):.2f} MB"


def fmt_ts(ts):
    if not ts:
        return "-"
    try:
        return datetime.datetime.fromtimestamp(ts, datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC")
    except Exception:
        return str(ts)


# ------------------------------------------------------------------------------
# Minimal Zero-Dep Protobuf Wire Decoder
# ------------------------------------------------------------------------------
def decode_varint(buf, pos):
    res = 0
    shift = 0
    while pos < len(buf):
        b = buf[pos]
        pos += 1
        res |= (b & 0x7F) << shift
        if not (b & 0x80):
            return res, pos
        shift += 7
    return res, pos


def parse_pb(buf):
    pos = 0
    fields = []
    n = len(buf)
    while pos < n:
        try:
            tag, pos = decode_varint(buf, pos)
            fn, wt = tag >> 3, tag & 7
            if fn == 0:
                break
            if wt == 0:
                val, pos = decode_varint(buf, pos)
                fields.append((fn, wt, val))
            elif wt == 1:
                if pos + 8 > n:
                    break
                pos += 8
            elif wt == 2:
                ln, pos = decode_varint(buf, pos)
                if ln < 0 or pos + ln > n:
                    break
                fields.append((fn, wt, buf[pos : pos + ln]))
                pos += ln
            elif wt == 5:
                if pos + 4 > n:
                    break
                pos += 4
            else:
                break
        except Exception:
            break
    return fields


def extract_timestamp(fields):
    for fn, wt, val in fields:
        if fn == 5 and wt == 2:
            for sfn, swt, sval in parse_pb(val):
                if sfn == 1 and swt == 2:
                    for tfn, twt, tval in parse_pb(sval):
                        if tfn == 1 and twt == 0 and 1_600_000_000 < tval < 2_200_000_000:
                            return tval
    return None


def extract_user_prompt(pl):
    fields = parse_pb(pl)
    ts = extract_timestamp(fields)
    text = ""
    for fn, wt, val in fields:
        if fn == 19 and wt == 2:
            sub = parse_pb(val)
            for sfn, swt, sval in sub:
                if sfn == 2 and swt == 2:
                    text = sval.decode("utf-8", errors="replace").strip()
                    break
                if sfn == 3 and swt == 2 and not text:
                    for tfn, twt, tval in parse_pb(sval):
                        if tfn == 1 and twt == 2:
                            text = tval.decode("utf-8", errors="replace").strip()
                            break
    return ts, text


def extract_assistant_text(pl):
    fields = parse_pb(pl)
    ts = extract_timestamp(fields)
    text = ""
    for fn, wt, val in fields:
        if fn == 20 and wt == 2:
            for sfn, swt, sval in parse_pb(val):
                if sfn in (1, 8) and swt == 2:
                    candidate = sval.decode("utf-8", errors="replace").strip()
                    if candidate and len(candidate) > len(text):
                        text = candidate
    return ts, text


def extract_error_text(pl):
    fields = parse_pb(pl)
    ts = extract_timestamp(fields)
    text = ""
    for fn, wt, val in fields:
        if fn == 24 and wt == 2:
            for sfn, swt, sval in parse_pb(val):
                if sfn == 2 and swt == 2:
                    text = sval.decode("utf-8", errors="replace").strip()
                    break
    return ts, text


def extract_tool_call(pl):
    fields = parse_pb(pl)
    ts = extract_timestamp(fields)
    tool_name = ""
    tool_args_raw = ""
    for fn, wt, val in fields:
        if fn == 5 and wt == 2:
            for sfn, swt, sval in parse_pb(val):
                if sfn == 4 and swt == 2:
                    for tfn, twt, tval in parse_pb(sval):
                        if tfn == 2 and twt == 2:
                            tool_name = tval.decode("utf-8", errors="replace").strip()
                        elif tfn == 3 and twt == 2:
                            tool_args_raw = tval.decode("utf-8", errors="replace").strip()
    return ts, tool_name, tool_args_raw


def extract_workspace(conn):
    try:
        row = conn.execute("SELECT data FROM trajectory_metadata_blob LIMIT 1").fetchone()
        if not row or not row[0]:
            return "-"
        for s in re.findall(rb"file://[^\x00-\x1f\x7f\"']+", row[0]):
            return s.decode("utf-8", errors="replace").replace("file://", "")
    except Exception:
        pass
    return "-"


def open_ro(db_path):
    uri = f"file:{db_path}?mode=ro"
    try:
        return sqlite3.connect(uri, uri=True)
    except Exception:
        return sqlite3.connect(db_path)


def resolve_db_path(target):
    if os.path.isfile(target):
        return os.path.abspath(target)
    if not os.path.isdir(CONV_DIR):
        return None
    cand = os.path.join(CONV_DIR, target if target.endswith(".db") else f"{target}.db")
    if os.path.isfile(cand):
        return cand
    matches = [
        os.path.join(CONV_DIR, f)
        for f in sorted(os.listdir(CONV_DIR))
        if f.endswith(".db") and f.startswith(target)
    ]
    if len(matches) == 1:
        return matches[0]
    if len(matches) > 1:
        print(f"Prefix '{target}' cocok dengan {len(matches)} file. Harap lebih spesifik.")
        return None
    return None


def parse_conversation(db_path):
    orig_size = os.path.getsize(db_path)
    conv_id = os.path.splitext(os.path.basename(db_path))[0]
    conn = open_ro(db_path)

    workspace = extract_workspace(conn)
    turns = []
    tools = Counter()
    touched_files = {}  # path -> (action, count)
    commands_run = []
    errors = []
    timestamps = []
    total_steps = 0

    cur = conn.cursor()
    for idx, st, pl in cur.execute("SELECT idx, step_type, step_payload FROM steps ORDER BY idx"):
        total_steps += 1
        if not pl:
            continue
        if st == 14:
            ts, txt = extract_user_prompt(pl)
            if ts:
                timestamps.append(ts)
            if txt:
                turns.append((idx, ts, "user", txt))
        elif st == 15:
            ts, txt = extract_assistant_text(pl)
            if ts:
                timestamps.append(ts)
            if txt:
                turns.append((idx, ts, "assistant", txt))
        elif st == 17:
            ts, txt = extract_error_text(pl)
            if ts:
                timestamps.append(ts)
            if txt:
                errors.append((idx, ts, txt))
        elif st == 132:
            ts, tname, targs = extract_tool_call(pl)
            if ts:
                timestamps.append(ts)
            if tname:
                tools[tname] += 1
            if targs.startswith("{"):
                try:
                    obj = json.loads(targs)
                    if tname in ("edit_file", "write_file"):
                        p = obj.get("Path") or obj.get("path")
                        if p:
                            act = "write" if tname == "write_file" else "edit"
                            prev = touched_files.get(p, (act, 0))
                            touched_files[p] = (prev[0], prev[1] + 1)
                    elif tname == "mcp_agy-fast_fast_apply_edits":
                        cwd = obj.get("cwd", "")
                        for ed in obj.get("edits", []) or []:
                            p = ed.get("path")
                            if p:
                                full_p = os.path.join(cwd, p) if cwd and not os.path.isabs(p) else p
                                act = "create" if "create" in ed else "edit"
                                prev = touched_files.get(full_p, (act, 0))
                                touched_files[full_p] = (prev[0], prev[1] + 1)
                    elif tname == "run_command":
                        cmd = obj.get("CommandLine")
                        if cmd:
                            commands_run.append(cmd.strip().splitlines()[0][:140])
                    elif tname == "mcp_agy-fast_fast_run_checks":
                        for c in obj.get("commands", []) or []:
                            cmd = c.get("command")
                            if cmd:
                                commands_run.append(cmd.strip().splitlines()[0][:140])
                except Exception:
                    pass

    conn.close()
    t_start = min(timestamps) if timestamps else None
    t_end = max(timestamps) if timestamps else None

    return {
        "conv_id": conv_id,
        "source_path": db_path,
        "orig_size": orig_size,
        "workspace": workspace,
        "total_steps": total_steps,
        "t_start": t_start,
        "t_end": t_end,
        "turns": turns,
        "tools": tools,
        "touched_files": touched_files,
        "commands_run": commands_run,
        "errors": errors,
    }


def write_markdown(data, out_path, max_asst_chars=0):
    lines = []
    lines.append(f"# Digest Sesi: `{data['conv_id']}`\n")
    lines.append(f"- **Workspace**: `{data['workspace']}`")
    lines.append(f"- **Waktu**: {fmt_ts(data['t_start'])} → {fmt_ts(data['t_end'])}")
    lines.append(f"- **Ukuran DB Asli**: {fmt_size(data['orig_size'])} ({data['total_steps']} steps)")
    user_cnt = sum(1 for t in data["turns"] if t[2] == "user")
    asst_cnt = sum(1 for t in data["turns"] if t[2] == "assistant")
    lines.append(f"- **Percakapan Inti**: {user_cnt} prompt user, {asst_cnt} respons asisten, {len(data['errors'])} error/filter\n")

    if data["touched_files"]:
        lines.append("## File yang Diubah / Dibuat")
        for p, (act, cnt) in sorted(data["touched_files"].items()):
            lines.append(f"- `{p}` ({act}, {cnt}x)")
        lines.append("")

    if data["tools"]:
        lines.append("## Ringkasan Pemakaian Tool")
        for name, cnt in data["tools"].most_common(15):
            lines.append(f"- `{name}`: {cnt}x")
        lines.append("")

    if data["errors"]:
        lines.append("## Error / Content Filter")
        for idx, ts, msg in data["errors"]:
            short_msg = msg.replace("\n", " ")[:240]
            lines.append(f"- `[step {idx}]` ({fmt_ts(ts)}): {short_msg}")
        lines.append("")

    lines.append("## Poin Percakapan (User & Asisten)\n")
    for idx, ts, role, content in data["turns"]:
        ts_str = fmt_ts(ts)
        if role == "user":
            lines.append(f"### 👤 User `[step {idx}]` ({ts_str})\n")
            lines.append(content)
            lines.append("")
        else:
            lines.append(f"### 🤖 Asisten `[step {idx}]` ({ts_str})\n")
            if max_asst_chars > 0 and len(content) > max_asst_chars:
                lines.append(content[:max_asst_chars].rstrip() + f"\n\n*(...dipotong, total {len(content)} karakter)*")
            else:
                lines.append(content)
            lines.append("")

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    return os.path.getsize(out_path)


def write_slim_db(data, out_path, max_asst_chars=0):
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    if os.path.exists(out_path):
        os.remove(out_path)

    con = sqlite3.connect(out_path)
    cur = con.cursor()
    cur.execute("CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT)")
    cur.execute("CREATE TABLE turns (idx INTEGER PRIMARY KEY, timestamp TEXT, role TEXT, content TEXT, char_len INTEGER)")
    cur.execute("CREATE TABLE tools_summary (tool_name TEXT PRIMARY KEY, call_count INTEGER)")
    cur.execute("CREATE TABLE touched_files (path TEXT PRIMARY KEY, action TEXT, count INTEGER)")
    cur.execute("CREATE TABLE errors (idx INTEGER PRIMARY KEY, timestamp TEXT, message TEXT)")

    meta_rows = [
        ("conv_id", data["conv_id"]),
        ("workspace", data["workspace"]),
        ("time_start", fmt_ts(data["t_start"])),
        ("time_end", fmt_ts(data["t_end"])),
        ("original_size_bytes", str(data["orig_size"])),
        ("original_total_steps", str(data["total_steps"])),
        ("digested_at", datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC")),
    ]
    cur.executemany("INSERT INTO meta VALUES (?, ?)", meta_rows)

    for idx, ts, role, content in data["turns"]:
        txt = content
        if role == "assistant" and max_asst_chars > 0 and len(txt) > max_asst_chars:
            txt = txt[:max_asst_chars].rstrip() + "..."
        cur.execute(
            "INSERT INTO turns VALUES (?, ?, ?, ?, ?)",
            (idx, fmt_ts(ts), role, txt, len(content)),
        )

    for name, cnt in data["tools"].items():
        cur.execute("INSERT INTO tools_summary VALUES (?, ?)", (name, cnt))

    for p, (act, cnt) in data["touched_files"].items():
        cur.execute("INSERT INTO touched_files VALUES (?, ?, ?)", (p, act, cnt))

    for idx, ts, msg in data["errors"]:
        cur.execute("INSERT INTO errors VALUES (?, ?, ?)", (idx, fmt_ts(ts), msg))

    con.commit()
    cur.execute("VACUUM")
    con.close()
    return os.path.getsize(out_path)


def cmd_list(min_mb=0.0):
    if not os.path.isdir(CONV_DIR):
        print(f"Direktori tidak ditemukan: {CONV_DIR}")
        return
    files = []
    for f in os.listdir(CONV_DIR):
        if f.endswith(".db"):
            fp = os.path.join(CONV_DIR, f)
            sz = os.path.getsize(fp)
            if sz >= min_mb * 1024 * 1024:
                files.append((sz, f, fp))
    files.sort(reverse=True)

    print(f"{'UKURAN':<11} {'STEPS':<7} {'ID PERCAKAPAN':<38} {'WORKSPACE'}")
    print("-" * 90)
    for sz, fname, fp in files:
        cid = fname[:-3]
        steps_cnt = "-"
        ws = "-"
        try:
            c = open_ro(fp)
            steps_cnt = str(c.execute("SELECT COUNT(*) FROM steps").fetchone()[0])
            ws = extract_workspace(c)
            c.close()
        except Exception:
            pass
        print(f"{fmt_size(sz):<11} {steps_cnt:<7} {cid:<38} {ws}")
    print(f"\nTotal: {len(files)} file .db (>= {min_mb} MB)")


def digest_one(db_path, fmt="both", out_dir=DEFAULT_OUT_DIR, max_asst_chars=0):
    data = parse_conversation(db_path)
    cid = data["conv_id"]
    print(f"📦 Memproses: {cid} ({fmt_size(data['orig_size'])}, {data['total_steps']} steps)")

    if fmt in ("both", "md"):
        md_path = os.path.join(out_dir, f"{cid}.digest.md")
        md_sz = write_markdown(data, md_path, max_asst_chars)
        ratio = 100.0 * (1.0 - md_sz / max(1, data["orig_size"]))
        print(f"  ✅ Markdown : {md_path} ({fmt_size(md_sz)}, hemat {ratio:.1f}%)")

    if fmt in ("both", "db"):
        db_out = os.path.join(out_dir, f"{cid}.slim.db")
        db_sz = write_slim_db(data, db_out, max_asst_chars)
        ratio = 100.0 * (1.0 - db_sz / max(1, data["orig_size"]))
        print(f"  ✅ Slim DB  : {db_out} ({fmt_size(db_sz)}, hemat {ratio:.1f}%)")


def parse_opts(rest):
    fmt = "both"
    out_dir = DEFAULT_OUT_DIR
    max_chars = 0
    min_mb = None
    i = 0
    while i < len(rest):
        a = rest[i]
        if a == "--format" and i + 1 < len(rest):
            fmt = rest[i + 1].lower()
            i += 2
        elif a == "--out" and i + 1 < len(rest):
            out_dir = rest[i + 1]
            i += 2
        elif a == "--max-assistant-chars" and i + 1 < len(rest):
            max_chars = int(rest[i + 1])
            i += 2
        elif a == "--min-mb" and i + 1 < len(rest):
            min_mb = float(rest[i + 1])
            i += 2
        else:
            i += 1
    return fmt, out_dir, max_chars, min_mb


if not args:
    cmd_list(0.0)
    sys.exit(0)

sub = args[0]
if sub in ("list", "ls"):
    _, _, _, min_mb = parse_opts(args[1:])
    cmd_list(min_mb if min_mb is not None else 0.0)
elif sub == "all":
    fmt, out_dir, max_chars, min_mb = parse_opts(args[1:])
    threshold = (min_mb if min_mb is not None else 1.0) * 1024 * 1024
    if not os.path.isdir(CONV_DIR):
        print(f"Direktori tidak ditemukan: {CONV_DIR}")
        sys.exit(1)
    targets = sorted(
        [
            os.path.join(CONV_DIR, f)
            for f in os.listdir(CONV_DIR)
            if f.endswith(".db") and os.path.getsize(os.path.join(CONV_DIR, f)) >= threshold
        ],
        key=os.path.getsize,
        reverse=True,
    )
    if not targets:
        print("Tidak ada file .db yang memenuhi kriteria ukuran.")
        sys.exit(0)
    for fp in targets:
        digest_one(fp, fmt=fmt, out_dir=out_dir, max_asst_chars=max_chars)
elif sub == "digest":
    if len(args) < 2:
        print("Gunakan: agy-digest.sh digest <id_atau_path.db> [--format both|md|db] [--out <dir>]")
        sys.exit(1)
    target = args[1]
    fmt, out_dir, max_chars, _ = parse_opts(args[2:])
    resolved = resolve_db_path(target)
    if not resolved:
        print(f"File DB tidak ditemukan untuk: {target}")
        sys.exit(1)
    digest_one(resolved, fmt=fmt, out_dir=out_dir, max_asst_chars=max_chars)
else:
    # Shorthand: agy-digest.sh <id_atau_path.db> [opts]
    resolved = resolve_db_path(sub)
    if not resolved:
        print(f"Perintah atau file DB tidak dikenal: {sub}")
        sys.exit(1)
    fmt, out_dir, max_chars, _ = parse_opts(args[1:])
    digest_one(resolved, fmt=fmt, out_dir=out_dir, max_asst_chars=max_chars)
PYEOF
}

case "${1:-}" in
    -h|--help|help)
        show_help
        exit 0
        ;;
    *)
        run_python "$@"
        ;;
esac
