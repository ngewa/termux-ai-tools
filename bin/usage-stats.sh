#!/data/data/com.termux/files/usr/bin/bash
# ==============================================================================
# AI Usage Statistics - Token & Request Counter
# Command: ai usage [targets] [--days N] [watch] [--interval N]
# ==============================================================================

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
HOME="${HOME:-/data/data/com.termux/files/home}"

GREEN="\033[32m"
YELLOW="\033[33m"
CYAN="\033[36m"
BLUE="\033[34m"
MAGENTA="\033[35m"
RED="\033[31m"
BOLD="\033[1m"
DIM="\033[2m"
RESET="\033[0m"

# ── Helpers ──────────────────────────────────────────────────────────────────

fmt_num() {
    # Format large numbers with K/M suffix
    local n="$1"
    if [ -z "$n" ] || [ "$n" = "None" ] || [ "$n" = "null" ]; then
        echo "0"
        return
    fi
    python3 -c "
n = int('$n')
if n >= 1_000_000:
    print(f'{n/1_000_000:.2f}M')
elif n >= 1_000:
    print(f'{n/1_000:.1f}K')
else:
    print(str(n))
"
}

# ── OpenCode Stats ────────────────────────────────────────────────────────────

show_opencode_stats() {
    local oc_mode="${1:-both}"
    local db="$HOME/.local/share/opencode/opencode.db"
    local title="OpenCode Usage Statistics"
    case "$oc_mode" in
        v2) title="OpenCode v2 (oc2) Usage Stats" ;;
        v1) title="OpenCode v1 (oc1) Usage Stats" ;;
    esac

    echo -e "\n${BOLD}${CYAN}┌─────────────────────────────────────────┐${RESET}"
    printf "${BOLD}${CYAN}│ %-39s │${RESET}\n" "$title"
    echo -e "${BOLD}${CYAN}└─────────────────────────────────────────┘${RESET}\n"

    if [ ! -f "$db" ]; then
        echo -e "  ${RED}✗ Database tidak ditemukan:${RESET} $db"
        return 1
    fi

    python3 - "$db" "$DAYS" "$oc_mode" << 'PYEOF'
import sys, sqlite3, json, datetime

db      = sys.argv[1]
days    = int(sys.argv[2]) if len(sys.argv) > 2 and str(sys.argv[2]).isdigit() else 14
oc_mode = sys.argv[3] if len(sys.argv) > 3 else "both"
try:
    conn = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
except Exception as e:
    print(f"  \033[31mError membuka DB: {e}\033[0m")
    sys.exit(1)

BOLD   = "\033[1m"
GREEN  = "\033[32m"
YELLOW = "\033[33m"
CYAN   = "\033[36m"
BLUE   = "\033[34m"
MAGENTA= "\033[35m"
DIM    = "\033[2m"
RESET  = "\033[0m"

# ── Deteksi skema storage ─────────────────────────────────────────────
# OpenCode v2 menyimpan pesan di tabel `session_message` (kolom `type`),
# sedangkan versi lama memakai tabel `message` (role di dalam JSON `data`).
# Keduanya dilaporkan TERPISAH agar angka v1 dan v2 tidak tercampur.
# Baris legacy yang sudah ada di v2 dikecualikan supaya total gabungan tetap akurat.
tables = {r[0] for r in conn.execute(
    "SELECT name FROM sqlite_master WHERE type='table'"
).fetchall()}

has_v2 = "session_message" in tables
has_v1 = "message" in tables

V2_SOURCE = ("WITH msgs AS (SELECT id, session_id, time_created, data "
             "FROM session_message WHERE type='assistant')") if has_v2 else None

if has_v1 and has_v2:
    V1_SOURCE = """WITH msgs AS (
        SELECT id, session_id, time_created, data FROM message
        WHERE json_extract(data,'$.role')='assistant'
          AND id NOT IN (SELECT id FROM session_message WHERE type='assistant')
    )"""
    V1_NOTE = "hanya pesan yang tidak termigrasi"
elif has_v1:
    V1_SOURCE = ("WITH msgs AS (SELECT id, session_id, time_created, data FROM message "
                 "WHERE json_extract(data,'$.role')='assistant')")
    V1_NOTE = "seluruh data (belum ada migrasi v2)"
else:
    V1_SOURCE = None
    V1_NOTE = ""

MODEL_EXPR_V2 = "json_extract(data,'$.model.providerID'), json_extract(data,'$.model.id')"
MODEL_EXPR_V1 = "json_extract(data,'$.providerID'), json_extract(data,'$.modelID')"

def fmt(n):
    if not n: return "0"
    n = int(n)
    if n >= 1_000_000: return f"{n/1_000_000:.2f}M"
    if n >= 1_000:     return f"{n/1_000:.1f}K"
    return str(n)

def bar(value, max_value, width=18):
    if not max_value or value <= 0:
        return ""
    n = int(round(value / max_value * width))
    return "█" * max(n, 1)

def day_str(ms):
    if not ms:
        return "-"
    return datetime.datetime.fromtimestamp(ms / 1000).strftime("%Y-%m-%d")

def fetch_totals(source):
    return conn.execute(f"""{source}
        SELECT
            COUNT(*) as requests,
            COUNT(DISTINCT session_id) as sessions,
            COALESCE(SUM(json_extract(data,'$.tokens.input')),0)     as input_tok,
            COALESCE(SUM(json_extract(data,'$.tokens.output')),0)    as output_tok,
            COALESCE(SUM(json_extract(data,'$.tokens.cache.read')),0) as cache_read,
            COALESCE(SUM(json_extract(data,'$.tokens.cache.write')),0)as cache_write,
            COALESCE(SUM(json_extract(data,'$.cost')),0)             as cost,
            MIN(time_created) as first_ms,
            MAX(time_created) as last_ms
        FROM msgs
    """).fetchone()

def print_totals(totals):
    req, sess, in_tok, out_tok, cache_r, cache_w, cost, first_ms, last_ms = totals
    if req == 0:
        print(f"  {DIM}(tidak ada data){RESET}")
        return
    print(f"  {BOLD}Requests        {RESET}: {CYAN}{fmt(req)}{RESET}  ({fmt(sess)} sesi)")
    print(f"  {BOLD}Tokens          {RESET}: {GREEN}{fmt(in_tok + out_tok)}{RESET}")
    print(f"  {BOLD}  ├─ Input      {RESET}: {fmt(in_tok)}")
    print(f"  {BOLD}  ├─ Output     {RESET}: {fmt(out_tok)}")
    print(f"  {BOLD}  ├─ Cache Read {RESET}: {DIM}{fmt(cache_r)}{RESET}")
    print(f"  {BOLD}  └─ Cache Write{RESET}: {DIM}{fmt(cache_w)}{RESET}")
    if cost and float(cost) > 0:
        print(f"  {BOLD}Cost            {RESET}: {YELLOW}${float(cost):.4f}{RESET}")
    else:
        print(f"  {BOLD}Cost            {RESET}: {DIM}Free/No data{RESET}")
    print(f"  {BOLD}Rentang Data    {RESET}: {DIM}{day_str(first_ms)} → {day_str(last_ms)}{RESET}")

def print_daily(source, show_empty_table=True):
    daily = conn.execute(f"""{source}
        SELECT
            date(time_created/1000,'unixepoch','localtime') as day,
            COUNT(*) as reqs,
            COALESCE(SUM(json_extract(data,'$.tokens.input')),0)  as in_tok,
            COALESCE(SUM(json_extract(data,'$.tokens.output')),0) as out_tok,
            COALESCE(SUM(json_extract(data,'$.cost')),0)          as cost
        FROM msgs
        WHERE date(time_created/1000,'unixepoch','localtime') >= date('now','localtime',?)
        GROUP BY day
        ORDER BY day DESC
    """, (f"-{days - 1} days",)).fetchall()

    print(f"\n  {BOLD}Per-Hari ({days} hari terakhir):{RESET}")
    if not daily and not show_empty_table:
        print(f"  {DIM}(tidak ada aktivitas pada rentang ini){RESET}")
        return

    by_day = {r[0]: r for r in daily}
    today = datetime.date.today()
    ordered = []
    for offset in range(days):
        day = (today - datetime.timedelta(days=offset)).isoformat()
        row = by_day.get(day)
        ordered.append(row if row else (day, 0, 0, 0, 0))
    max_total = max((r[2] + r[3]) for r in ordered) or 1
    print(f"  {DIM}{'Tanggal':<12} {'Req':>5} {'Input':>9} {'Output':>9} {'Total':>9} {'Cost':>9}{RESET}")
    print(f"  {DIM}{'─'*12} {'─'*5} {'─'*9} {'─'*9} {'─'*9} {'─'*9}{RESET}")
    for day, reqs, in_t, out_t, dcost in ordered:
        total = in_t + out_t
        cost_str = f"${float(dcost):.4f}" if dcost and float(dcost) > 0 else "-"
        print(f"  {day:<12} {CYAN}{fmt(reqs):>5}{RESET} {fmt(in_t):>9} {fmt(out_t):>9} "
              f"{GREEN}{fmt(total):>9}{RESET} {YELLOW}{cost_str:>9}{RESET} {MAGENTA}{bar(total, max_total)}{RESET}")
    sum_reqs = sum(r[1] for r in ordered)
    sum_total = sum(r[2] + r[3] for r in ordered)
    sum_cost = sum(float(r[4] or 0) for r in ordered)
    cost_total = f"${sum_cost:.4f}" if sum_cost > 0 else "-"
    print(f"  {DIM}{'─'*12} {'─'*5} {'─'*9} {'─'*9} {'─'*9} {'─'*9}{RESET}")
    print(f"  {BOLD}{'SUBTOTAL':<12} {fmt(sum_reqs):>5} {'':>9} {'':>9} {fmt(sum_total):>9} {cost_total:>9}{RESET}")

def print_models(source, model_expr):
    rows = conn.execute(f"""{source}
        SELECT
            {model_expr},
            COUNT(*)                          as reqs,
            COALESCE(SUM(json_extract(data,'$.tokens.input')),0)  as in_tok,
            COALESCE(SUM(json_extract(data,'$.tokens.output')),0) as out_tok
        FROM msgs
        GROUP BY 1, 2
        ORDER BY reqs DESC
        LIMIT 10
    """).fetchall()
    if not rows:
        return
    print(f"\n  {BOLD}Per-Model Breakdown:{RESET}")
    print(f"  {DIM}{'Model':<35} {'Requests':>10} {'Input':>10} {'Output':>10}{RESET}")
    print(f"  {DIM}{'─'*35} {'─'*10} {'─'*10} {'─'*10}{RESET}")
    for r in rows:
        provider, model, reqs, in_t, out_t = r
        label = f"{provider}/{model}" if provider else (model or "unknown")
        label = label[:34]
        print(f"  {label:<35} {CYAN}{fmt(reqs):>10}{RESET} {fmt(in_t):>10} {fmt(out_t):>10}")

# ── v2: session_message ───────────────────────────────────────────────
totals_v2 = None
totals_v1 = None

if not V2_SOURCE and not V1_SOURCE:
    print(f"  {RED}✗ Tidak ada tabel pesan (message/session_message) di database.{RESET}")
else:
    if oc_mode in ("both", "v2"):
        if V2_SOURCE:
            print(f"  {BOLD}{CYAN}── v2 · session_message (aktif) ──{RESET}")
            totals_v2 = fetch_totals(V2_SOURCE)
            print_totals(totals_v2)
            print_daily(V2_SOURCE, show_empty_table=True)
            print_models(V2_SOURCE, MODEL_EXPR_V2)
        elif oc_mode == "v2":
            print(f"  {DIM}(belum ada data OpenCode v2 / tabel session_message){RESET}")

    # ── v1: legacy message ────────────────────────────────────────────
    if oc_mode in ("both", "v1"):
        if V1_SOURCE:
            if V2_SOURCE and oc_mode == "both":
                print()
            print(f"  {BOLD}{YELLOW}── v1 · message (legacy; {V1_NOTE}) ──{RESET}")
            totals_v1 = fetch_totals(V1_SOURCE)
            print_totals(totals_v1)
            if totals_v1[0] > 0:
                print_daily(V1_SOURCE, show_empty_table=False)
                print_models(V1_SOURCE, MODEL_EXPR_V1)
        elif oc_mode == "v1":
            print(f"  {DIM}(belum ada data OpenCode v1 / tabel message){RESET}")

# ── Total gabungan (unik, tanpa duplikasi) ────────────────────────────
if oc_mode == "both" and totals_v2 and totals_v1:
    g_req = totals_v2[0] + totals_v1[0]
    g_tok = totals_v2[2] + totals_v2[3] + totals_v1[2] + totals_v1[3]
    g_cost = float(totals_v2[6] or 0) + float(totals_v1[6] or 0)
    cost_txt = f"${g_cost:.4f}" if g_cost > 0 else "-"
    print(f"\n  {BOLD}Total Gabungan (unik){RESET}: {CYAN}{fmt(g_req)}{RESET} req · "
          f"{GREEN}{fmt(g_tok)}{RESET} token · {YELLOW}{cost_txt}{RESET}")

conn.close()
PYEOF
}

# ── AGY Stats ─────────────────────────────────────────────────────────────────

show_agy_stats() {
    local conv_dir="$HOME/.gemini/antigravity-cli/conversations"
    local brain_dir="$HOME/.gemini/antigravity-cli/brain"

    echo -e "\n${BOLD}${MAGENTA}┌─────────────────────────────────────────┐${RESET}"
    echo -e "${BOLD}${MAGENTA}│     Antigravity (AGY) Usage Statistics  │${RESET}"
    echo -e "${BOLD}${MAGENTA}└─────────────────────────────────────────┘${RESET}\n"

    if [ ! -d "$conv_dir" ] && [ ! -d "$brain_dir" ]; then
        echo -e "  ${RED}✗ Direktori AGY tidak ditemukan${RESET}"
        return 1
    fi

    python3 - "$conv_dir" "$brain_dir" "$DAYS" << 'PYEOF'
import sys, os, glob, sqlite3, json, datetime

conv_dir  = sys.argv[1]
brain_dir = sys.argv[2]
days      = int(sys.argv[3]) if len(sys.argv) > 3 and str(sys.argv[3]).isdigit() else 14

BOLD    = "\033[1m"
GREEN   = "\033[32m"
YELLOW  = "\033[33m"
CYAN    = "\033[36m"
MAGENTA = "\033[35m"
DIM     = "\033[2m"
RESET   = "\033[0m"

def fmt(n):
    if not n: return "0"
    n = int(n)
    if n >= 1_000_000: return f"{n/1_000_000:.2f}M"
    if n >= 1_000:     return f"{n/1_000:.1f}K"
    return str(n)

# ── Count API requests from gen_metadata in conversation DBs ──────────
dbs = glob.glob(os.path.join(conv_dir, "*.db")) if os.path.isdir(conv_dir) else []
total_requests = 0
total_convs    = len(dbs)

for db in dbs:
    try:
        conn = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
        tables = [r[0] for r in conn.execute(
            "SELECT name FROM sqlite_master WHERE type='table'"
        ).fetchall()]
        if "gen_metadata" in tables:
            c = conn.execute("SELECT COUNT(*) FROM gen_metadata").fetchone()[0]
            total_requests += c
        conn.close()
    except:
        pass

# ── Parse token usage from JSONL transcripts ──────────────────────────
# AGY stores token info in the gen_metadata protobuf, but also exposes
# input/output counts in some transcript tool_call responses.
# We scan for the structured usage fields in full transcript files.
transcripts = glob.glob(os.path.join(brain_dir, "*/.system_generated/logs/transcript_full.jsonl"))
total_input  = 0
total_output = 0
total_cache  = 0
parsed_convs = 0
daily        = {}
cutoff       = datetime.date.today() - datetime.timedelta(days=days - 1)

def bar(value, max_value, width=18):
    if not max_value or value <= 0:
        return ""
    n = int(round(value / max_value * width))
    return "█" * max(n, 1)

def parse_day(value):
    if not value:
        return None
    try:
        dt = datetime.datetime.fromisoformat(str(value).replace("Z", "+00:00"))
        return dt.astimezone().date()
    except Exception:
        return None

def add_usage(day, in_tok, out_tok, cache_tok=0):
    global total_input, total_output, total_cache
    in_tok    = int(in_tok or 0)
    out_tok   = int(out_tok or 0)
    cache_tok = int(cache_tok or 0)
    total_input  += in_tok
    total_output += out_tok
    total_cache  += cache_tok
    if day is None or day < cutoff:
        return
    rec = daily.setdefault(day, {"reqs": 0, "in": 0, "out": 0, "cache": 0})
    rec["reqs"] += 1
    rec["in"]   += in_tok
    rec["out"]  += out_tok
    rec["cache"] += cache_tok

for tf in transcripts:
    found = False
    try:
        with open(tf, "r", errors="replace") as f:
            for line in f:
                try:
                    d = json.loads(line)
                except Exception:
                    continue
                day = parse_day(d.get("created_at"))

                # Format utama AGY: token usage langsung di level atas transkrip
                if d.get("input_tokens") is not None or d.get("output_tokens") is not None:
                    add_usage(day,
                              int(d.get("input_tokens") or 0),
                              int(d.get("output_tokens") or 0),
                              int(d.get("cache_read_tokens") or 0))
                    found = True
                    continue

                # Fallback: tool call responses / content items yang menyertakan usage
                for tc in d.get("tool_calls", []) or []:
                    result = tc.get("result", {})
                    if isinstance(result, dict):
                        usage = result.get("usage", {})
                        if usage:
                            add_usage(day,
                                      usage.get("input_tokens", 0),
                                      usage.get("output_tokens", 0),
                                      usage.get("cache_read_input_tokens", 0))
                            found = True
                content = d.get("content", [])
                if isinstance(content, list):
                    for item in content:
                        if isinstance(item, dict):
                            usage = item.get("usage", {})
                            if usage:
                                add_usage(day,
                                          usage.get("input_tokens", 0),
                                          usage.get("output_tokens", 0),
                                          usage.get("cache_read_input_tokens", 0))
                                found = True
    except Exception:
        pass
    if found:
        parsed_convs += 1

total_tokens = total_input + total_output

print(f"  {BOLD}Total Conversations {RESET}: {MAGENTA}{fmt(total_convs)}{RESET}")
print(f"  {BOLD}Total API Requests  {RESET}: {CYAN}{fmt(total_requests)}{RESET}")

if total_tokens > 0:
    print(f"  {BOLD}Total Tokens        {RESET}: {GREEN}{fmt(total_tokens)}{RESET}")
    print(f"  {BOLD}  ├─ Input          {RESET}: {fmt(total_input)}")
    print(f"  {BOLD}  ├─ Output         {RESET}: {fmt(total_output)}")
    if total_cache > 0:
        print(f"  {BOLD}  └─ Cache Read     {RESET}: {DIM}{fmt(total_cache)}{RESET}")
else:
    print(f"  {BOLD}Token Details       {RESET}: {DIM}Belum ada data token usage pada transcript{RESET}")
    print(f"  {DIM}  Gunakan /usage di dalam sesi AGY untuk melihat token per-sesi{RESET}")

# ── Per-day breakdown ─────────────────────────────────────────────────
print(f"\n  {BOLD}Per-Hari ({days} hari terakhir):{RESET}")
ordered = []
for offset in range(days):
    day = datetime.date.today() - datetime.timedelta(days=offset)
    ordered.append((day, daily.get(day, {"reqs": 0, "in": 0, "out": 0, "cache": 0})))
max_total = max((r["in"] + r["out"]) for _, r in ordered) or 1
if not any(r["reqs"] for _, r in ordered):
    print(f"  {DIM}(belum ada data token pada rentang ini){RESET}")
print(f"  {DIM}{'Tanggal':<12} {'Req':>5} {'Input':>9} {'Output':>9} {'Total':>9}{RESET}")
print(f"  {DIM}{'─'*12} {'─'*5} {'─'*9} {'─'*9} {'─'*9}{RESET}")
for day, r in ordered:
    total = r["in"] + r["out"]
    print(f"  {day.isoformat():<12} {CYAN}{fmt(r['reqs']):>5}{RESET} {fmt(r['in']):>9} {fmt(r['out']):>9} "
          f"{GREEN}{fmt(total):>9}{RESET} {MAGENTA}{bar(total, max_total)}{RESET}")
sum_reqs  = sum(r["reqs"] for _, r in ordered)
sum_total = sum(r["in"] + r["out"] for _, r in ordered)
print(f"  {DIM}{'─'*12} {'─'*5} {'─'*9} {'─'*9} {'─'*9}{RESET}")
print(f"  {BOLD}{'SUBTOTAL':<12} {fmt(sum_reqs):>5} {'':>9} {'':>9} {fmt(sum_total):>9}{RESET}")

# ── History stats ─────────────────────────────────────────────────────
hist = os.path.join(os.path.dirname(brain_dir), "history.jsonl")
slash_usage = 0
if os.path.exists(hist):
    with open(hist) as f:
        for line in f:
            try:
                d = json.loads(line)
                if d.get("type") == "slash_command" and "/usage" in d.get("display",""):
                    slash_usage += 1
            except:
                pass

print(f"  {BOLD}Transcripts Tersimpan{RESET}: {fmt(len(transcripts))}")
PYEOF
}

# ── Command Code Stats ────────────────────────────────────────────────────────

show_cmdcode_stats() {
    local projects_dir="$HOME/.commandcode/projects"

    echo -e "\n${BOLD}${YELLOW}┌─────────────────────────────────────────┐${RESET}"
    echo -e "${BOLD}${YELLOW}│      Command Code Usage Statistics      │${RESET}"
    echo -e "${BOLD}${YELLOW}└─────────────────────────────────────────┘${RESET}\n"

    if [ ! -d "$projects_dir" ]; then
        echo -e "  ${RED}✗ Direktori Command Code tidak ditemukan:${RESET} $projects_dir"
        return 1
    fi

    python3 - "$projects_dir" "$DAYS" << 'PYEOF'
import sys, os, glob, json, datetime

projects_dir = sys.argv[1]
days         = int(sys.argv[2]) if len(sys.argv) > 2 and str(sys.argv[2]).isdigit() else 14

BOLD    = "\033[1m"
GREEN   = "\033[32m"
YELLOW  = "\033[33m"
CYAN    = "\033[36m"
MAGENTA = "\033[35m"
DIM     = "\033[2m"
RESET   = "\033[0m"

def fmt(n):
    if not n: return "0"
    n = int(n)
    if n >= 1_000_000: return f"{n/1_000_000:.2f}M"
    if n >= 1_000:     return f"{n/1_000:.1f}K"
    return str(n)

def bar(value, max_value, width=18):
    if not max_value or value <= 0:
        return ""
    n = int(round(value / max_value * width))
    return "█" * max(n, 1)

def parse_day(ts_val, created_ms=None):
    if ts_val:
        try:
            dt = datetime.datetime.fromisoformat(str(ts_val).replace("Z", "+00:00"))
            return dt.astimezone().date()
        except Exception:
            pass
    if created_ms:
        try:
            return datetime.datetime.fromtimestamp(int(created_ms) / 1000).date()
        except Exception:
            pass
    return None

session_files = [
    p for p in glob.glob(os.path.join(projects_dir, "*", "*.jsonl"))
    if not p.endswith(".checkpoints.jsonl")
]

total_reqs        = 0
active_sessions   = 0
total_input       = 0
total_output      = 0
total_cache_read  = 0
total_cache_write = 0
total_cost        = 0.0
first_day         = None
last_day          = None

daily  = {}
models = {}
cutoff = datetime.date.today() - datetime.timedelta(days=days - 1)

for sf in session_files:
    meta_model = None
    meta_path = sf[:-6] + ".meta.json"
    if os.path.exists(meta_path):
        try:
            with open(meta_path, "r", errors="replace") as mf:
                meta_model = json.load(mf).get("model")
        except Exception:
            pass

    session_has_usage = False
    try:
        with open(sf, "r", errors="replace") as f:
            for line in f:
                try:
                    d = json.loads(line)
                except Exception:
                    continue
                if d.get("type") != "message":
                    continue
                usage = d.get("usage")
                if not isinstance(usage, dict):
                    continue

                msg = d.get("message")
                created_ms = None
                if isinstance(msg, dict):
                    meta = msg.get("meta")
                    if isinstance(meta, dict):
                        created_ms = meta.get("createdAt")

                in_tok  = int(usage.get("inputTokens") or usage.get("input_tokens") or 0)
                out_tok = int(usage.get("outputTokens") or usage.get("output_tokens") or 0)
                cache_r = int(usage.get("cacheReadTokens") or usage.get("cache_read_tokens") or 0)
                cache_w = int(usage.get("cacheWriteTokens") or usage.get("cache_write_tokens") or 0)
                cost    = float(usage.get("costUsd") or usage.get("cost") or 0.0)

                total_reqs        += 1
                total_input       += in_tok
                total_output      += out_tok
                total_cache_read  += cache_r
                total_cache_write += cache_w
                total_cost        += cost
                session_has_usage  = True

                day = parse_day(d.get("timestamp"), created_ms)
                if day is not None:
                    if first_day is None or day < first_day:
                        first_day = day
                    if last_day is None or day > last_day:
                        last_day = day
                    if day >= cutoff:
                        rec = daily.setdefault(day, {"reqs": 0, "in": 0, "out": 0, "cost": 0.0})
                        rec["reqs"] += 1
                        rec["in"]   += in_tok
                        rec["out"]  += out_tok
                        rec["cost"] += cost

                raw_model = d.get("model") or meta_model or "unknown"
                if isinstance(raw_model, dict):
                    model_name = raw_model.get("id") or raw_model.get("model") or "unknown"
                else:
                    model_name = str(raw_model)

                mrec = models.setdefault(model_name, {"reqs": 0, "in": 0, "out": 0})
                mrec["reqs"] += 1
                mrec["in"]   += in_tok
                mrec["out"]  += out_tok
    except Exception:
        pass

    if session_has_usage:
        active_sessions += 1

if total_reqs == 0:
    print(f"  {DIM}(tidak ada data pemakaian Command Code){RESET}")
    sys.exit(0)

print(f"  {BOLD}Requests        {RESET}: {CYAN}{fmt(total_reqs)}{RESET}  ({fmt(active_sessions)} sesi)")
print(f"  {BOLD}Tokens          {RESET}: {GREEN}{fmt(total_input + total_output)}{RESET}")
print(f"  {BOLD}  ├─ Input      {RESET}: {fmt(total_input)}")
print(f"  {BOLD}  ├─ Output     {RESET}: {fmt(total_output)}")
print(f"  {BOLD}  ├─ Cache Read {RESET}: {DIM}{fmt(total_cache_read)}{RESET}")
print(f"  {BOLD}  └─ Cache Write{RESET}: {DIM}{fmt(total_cache_write)}{RESET}")
if total_cost > 0:
    print(f"  {BOLD}Cost            {RESET}: {YELLOW}${total_cost:.4f}{RESET}")
else:
    print(f"  {BOLD}Cost            {RESET}: {DIM}Free/No data{RESET}")
if first_day and last_day:
    print(f"  {BOLD}Rentang Data    {RESET}: {DIM}{first_day.isoformat()} → {last_day.isoformat()}{RESET}")

# ── Per-day breakdown ─────────────────────────────────────────────────
print(f"\n  {BOLD}Per-Hari ({days} hari terakhir):{RESET}")
ordered = []
for offset in range(days):
    day = datetime.date.today() - datetime.timedelta(days=offset)
    ordered.append((day, daily.get(day, {"reqs": 0, "in": 0, "out": 0, "cost": 0.0})))
max_total = max((r["in"] + r["out"]) for _, r in ordered) or 1
print(f"  {DIM}{'Tanggal':<12} {'Req':>5} {'Input':>9} {'Output':>9} {'Total':>9} {'Cost':>9}{RESET}")
print(f"  {DIM}{'─'*12} {'─'*5} {'─'*9} {'─'*9} {'─'*9} {'─'*9}{RESET}")
for day, r in ordered:
    total = r["in"] + r["out"]
    cost_str = f"${r['cost']:.4f}" if r["cost"] > 0 else "-"
    print(f"  {day.isoformat():<12} {CYAN}{fmt(r['reqs']):>5}{RESET} {fmt(r['in']):>9} {fmt(r['out']):>9} "
          f"{GREEN}{fmt(total):>9}{RESET} {YELLOW}{cost_str:>9}{RESET} {MAGENTA}{bar(total, max_total)}{RESET}")
sum_reqs  = sum(r["reqs"] for _, r in ordered)
sum_total = sum(r["in"] + r["out"] for _, r in ordered)
sum_cost  = sum(r["cost"] for _, r in ordered)
cost_total = f"${sum_cost:.4f}" if sum_cost > 0 else "-"
print(f"  {DIM}{'─'*12} {'─'*5} {'─'*9} {'─'*9} {'─'*9} {'─'*9}{RESET}")
print(f"  {BOLD}{'SUBTOTAL':<12} {fmt(sum_reqs):>5} {'':>9} {'':>9} {fmt(sum_total):>9} {cost_total:>9}{RESET}")

# ── Per-Model Breakdown ───────────────────────────────────────────────
if models:
    sorted_models = sorted(models.items(), key=lambda kv: kv[1]["reqs"], reverse=True)[:10]
    print(f"\n  {BOLD}Per-Model Breakdown:{RESET}")
    print(f"  {DIM}{'Model':<35} {'Requests':>10} {'Input':>10} {'Output':>10}{RESET}")
    print(f"  {DIM}{'─'*35} {'─'*10} {'─'*10} {'─'*10}{RESET}")
    for model_name, mr in sorted_models:
        label = model_name[:34]
        print(f"  {label:<35} {CYAN}{fmt(mr['reqs']):>10}{RESET} {fmt(mr['in']):>10} {fmt(mr['out']):>10}")
PYEOF
}

# ── Main ──────────────────────────────────────────────────────────────────────

show_header() {
    echo -e "${BOLD}╔══════════════════════════════════════════╗${RESET}"
    echo -e "${BOLD}║         AI Tools Usage Statistics        ║${RESET}"
    echo -e "${BOLD}╚══════════════════════════════════════════╝${RESET}"
    echo -e "${DIM}  Menghitung token & request dari database lokal...${RESET}"
    echo -e "${DIM}  Statistik harian: ${DAYS} hari terakhir${RESET}"
}

DAYS=14
WATCH_MODE=false
WATCH_ONCE=false
INTERVAL=60

SHOW_OC2=false
SHOW_OC1=false
SHOW_AGY=false
SHOW_CMDCODE=false
HAS_EXPLICIT_TARGET=false

add_target_token() {
    local raw="$1"
    local token
    # Pisahkan berdasarkan koma (support "agy,oc2", "agy,", ",oc2", dll.)
    local IFS=','
    for token in $raw; do
        # Trim whitespace
        token="${token#"${token%%[![:space:]]*}"}"
        token="${token%"${token##*[![:space:]]}"}"
        [ -z "$token" ] && continue
        token=$(printf '%s' "$token" | tr '[:upper:]' '[:lower:]')
        HAS_EXPLICIT_TARGET=true
        case "$token" in
            --opencode|opencode|oc)
                SHOW_OC2=true
                SHOW_OC1=true
                ;;
            --oc2|oc2|oc-v2|opencode2|opencode-v2)
                SHOW_OC2=true
                ;;
            --oc1|oc1|oc-v1|opencode1|opencode-v1)
                SHOW_OC1=true
                ;;
            --agy|agy|antigravity)
                SHOW_AGY=true
                ;;
            --cmdcode|cmdcode|commandcode|cc|--cc)
                SHOW_CMDCODE=true
                ;;
            --all|all)
                SHOW_OC2=true
                SHOW_OC1=true
                SHOW_AGY=true
                SHOW_CMDCODE=true
                ;;
            *)
                echo -e "${RED}Target tidak dikenal: $token${RESET}"
                echo "Target valid: agy, oc2, oc1, oc (opencode), cmdcode (cc), all"
                exit 1
                ;;
        esac
    done
}

show_usage_help() {
    echo -e "
${BOLD}ai usage${RESET} — Lihat statistik pemakaian token & request AI

${BOLD}Usage:${RESET}
  ai usage                     # Tampilkan semua (OpenCode + AGY + Command Code), 14 hari terakhir
  ai usage agy                 # Hanya Antigravity CLI
  ai usage oc2                 # Hanya OpenCode v2
  ai usage oc1                 # Hanya OpenCode v1 (legacy)
  ai usage oc                  # OpenCode v2 + v1
  ai usage cmdcode             # Hanya Command Code (alias: cc)
  ai usage agy,oc2             # Custom lebih dari satu (pisahkan koma: agy,oc2 atau agy, oc2)
  ai usage --days 7            # Batasi statistik harian ke N hari terakhir
  ai usage watch [targets]     # Live monitor real-time (refresh tiap 60s, Ctrl-C berhenti)
  ai usage agy,oc2 --watch     # Live monitor khusus target tertentu
  ai usage watch --interval 30 # Ubah interval refresh (minimal 5 detik)

${BOLD}Data sumber:${RESET}
  OpenCode     : ~/.local/share/opencode/opencode.db (kolom time_created)
  AGY          : ~/.gemini/antigravity-cli/brain/*/.system_generated/logs/transcript_full.jsonl
  Command Code : ~/.commandcode/projects/*/*.jsonl
"
}

while [ $# -gt 0 ]; do
    case "$1" in
        --only)
            shift
            [ -z "${1:-}" ] && { echo -e "${RED}Error: --only membutuhkan target.${RESET}"; exit 1; }
            add_target_token "$1"
            ;;
        --only=*)
            add_target_token "${1#*=}"
            ;;
        watch|--watch|-w)
            WATCH_MODE=true
            ;;
        --once)
            WATCH_ONCE=true
            ;;
        --interval|-i)
            shift
            INTERVAL="${1:-60}"
            ;;
        --interval=*)
            INTERVAL="${1#*=}"
            ;;
        --days)
            shift
            DAYS="${1:-14}"
            ;;
        --days=*)
            DAYS="${1#*=}"
            ;;
        --help|-h|help)
            show_usage_help
            exit 0
            ;;
        *)
            add_target_token "$1"
            ;;
    esac
    shift
done

if [ "$HAS_EXPLICIT_TARGET" = "false" ]; then
    SHOW_OC2=true
    SHOW_OC1=true
    SHOW_AGY=true
    SHOW_CMDCODE=true
fi

case "$DAYS" in
    ''|*[!0-9]*|0) DAYS=14 ;;
esac

case "$INTERVAL" in
    ''|*[!0-9]*) INTERVAL=60 ;;
esac
[ "$INTERVAL" -lt 5 ] && INTERVAL=5

render_selected_usage() {
    show_header
    if [ "$SHOW_OC2" = "true" ] && [ "$SHOW_OC1" = "true" ]; then
        show_opencode_stats "both"
    elif [ "$SHOW_OC2" = "true" ]; then
        show_opencode_stats "v2"
    elif [ "$SHOW_OC1" = "true" ]; then
        show_opencode_stats "v1"
    fi
    [ "$SHOW_AGY" = "true" ] && show_agy_stats
    [ "$SHOW_CMDCODE" = "true" ] && show_cmdcode_stats
    echo ""
}

if [ "$WATCH_MODE" = "true" ]; then
    trap 'echo ""; exit 0' INT TERM
    while true; do
        if [ -t 1 ]; then
            printf '\033[2J\033[H'
        fi
        now_str=$(date +"%H:%M:%S")
        echo -e "${BOLD}${CYAN}ai usage watch${RESET}  ${now_str}  ${DIM}(live refresh tiap ${INTERVAL}s, Ctrl-C berhenti)${RESET}\n"
        render_selected_usage
        if [ "$WATCH_ONCE" = "true" ]; then
            exit 0
        fi
        sleep "$INTERVAL"
    done
else
    render_selected_usage
fi
