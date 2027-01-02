#!/data/data/com.termux/files/usr/bin/python3
"""
Termux Device Bridge - Model Context Protocol (MCP) Server
Allows AI Coding Agents (OpenCode, Antigravity CLI) to interact natively with Android/Termux:
- termux_battery: Get battery level, status, temperature
- termux_clipboard: Read or write Android clipboard
- termux_notify: Send push notification to Android status bar
- termux_toast: Display popup toast on Android screen
- termux_vibrate: Vibrate Android phone on task completion
- termux_open_url: Open a web URL in the Android default browser
"""

import contextlib
import datetime
import fcntl
import glob
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

SERVER_NAME = "termux-device"
SERVER_VERSION = "1.3.1"

MODEL_DISPLAY_NAMES = {
    "gemini-4-neon-high": "Gemini Neon (High)",
    "gemini-4-neon-xhigh": "Gemini Neon (XHigh)",
    "gemini-4-neon-medium": "Gemini Neon (Medium)",
    "gemini-4-neon-low": "Gemini Neon (Low)",
    "gemini-4-carbon-medium": "Gemini Carbon (Medium)",
    "gemini-4-carbon-high": "Gemini Carbon (High)",
    "gemini-4-carbon-low": "Gemini Carbon (Low)",
    "gemini-helium-high": "Gemini Helium (High)",
    "gemini-helium-xhigh": "Gemini Helium (XHigh)",
    "gemini-helium-medium": "Gemini Helium (Medium)",
    "gemini-helium-low": "Gemini Helium (Low)",
    "gemini-4-hydrogen-high": "Gemini Hydrogen (High)",
    "gemini-4-hydrogen-xhigh": "Gemini Hydrogen (XHigh)",
    "gemini-4-hydrogen-medium": "Gemini Hydrogen (Medium)",
    "gemini-4-hydrogen-low": "Gemini Hydrogen (Low)",
    "gemini-pro-orchestrator-neon": "Orchestrator (Neon)",
    "gemini-pro-orchestrator": "Orchestrator (Carbon)",
    "claude-opus-5-5-low": "Claude Opus 5.5 (Low)",
    "claude-opus-5-5-medium": "Claude Opus 5.5 (Medium)",
    "claude-opus-5-5-high": "Claude Opus 5.5 (High)",
    "claude-sonnet-5-5-low": "Claude Sonnet 5.5 (Low)",
    "claude-sonnet-5-5-medium": "Claude Sonnet 5.5 (Medium)",
    "claude-sonnet-5-5-high": "Claude Sonnet 5.5 (High)",
}

_EFFORT_LABELS = {
    "none": "None",
    "low": "Low",
    "medium": "Medium",
    "high": "High",
    "xhigh": "XHigh",
    "max": "Max",
}

_MODEL_SELECTION_RE = re.compile(
    r"changed setting `Model Selection` from .*? to ([^\n<]+?)\.\s+No need"
)

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
BRIDGE_JAR = os.path.join(BASE_DIR, "termux-device-bridge.jar")

_API_APP_CACHE = {"checked_at": 0.0, "installed": False}


def has_termux_api_app():
    now = time.monotonic()
    if now - _API_APP_CACHE["checked_at"] < 30.0:
        return _API_APP_CACHE["installed"]
    installed = False
    if os.path.exists("/system/bin/pm"):
        rc, out, _ = run_cmd_safe(["/system/bin/pm", "path", "com.termux.api"], timeout=2.0)
        installed = rc == 0 and "package:" in out
    _API_APP_CACHE["checked_at"] = now
    _API_APP_CACHE["installed"] = installed
    return installed


def run_cmd_safe(cmd, timeout=4.0, input_text=None, env_override=None):
    """Run a command isolated from MCP stdio pipes and kill the whole process group on timeout."""
    env = os.environ.copy()
    if env_override is not None:
        env.update(env_override)

    stdin_cfg = subprocess.PIPE if input_text is not None else subprocess.DEVNULL
    proc = subprocess.Popen(
        cmd,
        stdin=stdin_cfg,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        env=env,
        start_new_session=True,
    )
    try:
        out, err = proc.communicate(input=input_text, timeout=timeout)
        return proc.returncode, out or "", err or ""
    except subprocess.TimeoutExpired:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except OSError:
            proc.kill()
        proc.communicate()
        raise


def run_native_bridge(subcommand, *args, timeout=4.0):
    if not os.path.isfile(BRIDGE_JAR):
        raise FileNotFoundError(f"Bridge DEX tidak ditemukan: {BRIDGE_JAR}")
    if os.access(BRIDGE_JAR, os.W_OK):
        try:
            os.chmod(BRIDGE_JAR, 0o400)
        except OSError:
            pass
    env = os.environ.copy()
    env.pop("LD_LIBRARY_PATH", None)
    env.pop("LD_PRELOAD", None)
    env["CLASSPATH"] = BRIDGE_JAR
    cmd = [
        "/system/bin/app_process",
        "-Xnoimage-dex2oat",
        "/",
        "com.termux.devicebridge.Bridge",
        subcommand,
        *[str(a) for a in args],
    ]
    return run_cmd_safe(cmd, timeout=timeout, env_override=env)


TOOLS = [
    {
        "name": "termux_battery",
        "description": "Dapatkan informasi persentase baterai, status charging, dan suhu perangkat Android.",
        "inputSchema": {
            "type": "object",
            "properties": {}
        }
    },
    {
        "name": "termux_clipboard",
        "description": "Baca atau salin teks ke clipboard Android.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {
                    "type": "string",
                    "enum": ["get", "set"],
                    "description": "'get' untuk membaca clipboard saat ini, 'set' untuk menyalin teks baru"
                },
                "text": {
                    "type": "string",
                    "description": "Teks yang ingin disalin jika action='set'"
                }
            },
            "required": ["action"]
        }
    },
    {
        "name": "termux_notify",
        "description": "Kirim notifikasi ke status bar Android beserta metrik task, model aktif, dan sisa/pemakaian kuota /usage (berguna saat tugas panjang / build / review selesai).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "title": {"type": "string", "description": "Judul notifikasi"},
                "content": {"type": "string", "description": "Isi pesan notifikasi"},
                "sound": {"type": "boolean", "description": "Putar suara notifikasi sistem Android (default: true)"},
                "id": {"type": "integer", "description": "ID notifikasi opsional. Jika dikosongkan, ID unik dibuat otomatis agar notifikasi menumpuk tanpa menimpa yang lama."}
            },
            "required": ["title", "content"]
        }
    },
    {
        "name": "termux_toast",
        "description": "Tampilkan pesan toast singkat (pop-up) di layar HP Android.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "message": {"type": "string", "description": "Pesan yang ingin ditampilkan"}
            },
            "required": ["message"]
        }
    },
    {
        "name": "termux_vibrate",
        "description": "Getarkan HP Android selama beberapa milidetik sebagai penanda tugas coding selesai.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "duration_ms": {"type": "integer", "description": "Durasi getar dalam milidetik (default: 500)"}
            }
        }
    },
    {
        "name": "termux_open_url",
        "description": "Buka URL web di browser bawaan Android (Chrome / Firefox).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "url": {"type": "string", "description": "URL lengkap yang ingin dibuka (contoh: http://localhost:4097)"}
            },
            "required": ["url"]
        }
    }
]


def handle_battery():
    if has_termux_api_app() and shutil.which("termux-battery-status"):
        try:
            rc, out, _ = run_cmd_safe(["termux-battery-status"], timeout=3.5)
            if rc == 0 and out.strip():
                return out.strip()
        except Exception:
            pass
    try:
        cap = open("/sys/class/power_supply/battery/capacity").read().strip()
        stat = open("/sys/class/power_supply/battery/status").read().strip()
        info = {"percentage": int(cap), "status": stat, "source": "sysfs"}
        try:
            temp_raw = int(open("/sys/class/power_supply/battery/temp").read().strip())
            info["temperature"] = round(temp_raw / 10.0, 1)
        except Exception:
            pass
        return json.dumps(info)
    except Exception:
        return json.dumps({"status": "unknown", "note": "Gagal membaca status baterai."})


def handle_clipboard(action, text=""):
    if action == "get":
        if has_termux_api_app() and shutil.which("termux-clipboard-get"):
            try:
                rc, out, _ = run_cmd_safe(["termux-clipboard-get"], timeout=3.0)
                if rc == 0:
                    return out
            except Exception:
                pass
        try:
            rc, out, err = run_native_bridge("clipboard-get", timeout=3.0)
            if rc == 0:
                return out
            return f"Error: {err.strip()}"
        except Exception as e:
            return f"Error: {e}"
    elif action == "set":
        if has_termux_api_app() and shutil.which("termux-clipboard-set"):
            try:
                rc, _, _ = run_cmd_safe(["termux-clipboard-set"], timeout=3.0, input_text=text)
                if rc == 0:
                    return f"Berhasil menyalin {len(text)} karakter ke clipboard."
            except Exception:
                pass
        try:
            rc, _, err = run_native_bridge("clipboard-set", text, timeout=3.0)
            if rc == 0:
                return f"Berhasil menyalin {len(text)} karakter ke clipboard."
            return f"Error: {err.strip()}"
        except Exception as e:
            return f"Error: {e}"
    return "Action tidak valid."


def _format_tokens(count):
    if count >= 1_000_000:
        return f"{count / 1_000_000:.2f}M"
    if count >= 1_000:
        return f"{count / 1_000:.1f}K"
    return str(count)


def _format_duration(seconds):
    total = max(0, int(round(seconds)))
    hours, rem = divmod(total, 3600)
    mins, secs = divmod(rem, 60)
    if hours > 0:
        return f"{hours}h {mins:02d}m {secs:02d}s"
    if mins > 0:
        return f"{mins}m {secs:02d}s"
    return f"{secs}s"


def _format_model_name(slug, user_label=None, prefer_label=False):
    label = (user_label or "").strip()
    if prefer_label and label:
        return label
    raw = (slug or "").strip()
    if not raw:
        return label or ""
    if raw in MODEL_DISPLAY_NAMES:
        return MODEL_DISPLAY_NAMES[raw]

    if raw == "gemini-pro-orchestrator":
        return "Orchestrator (Carbon)"
    m = re.match(r"^gemini-pro-orchestrator-([a-z0-9-]+)$", raw)
    if m:
        return f"Orchestrator ({m.group(1).replace('-', ' ').title()})"

    m = re.match(r"^gemini-(?:\d+-)?([a-z]+)-(none|low|medium|high|xhigh|max)$", raw)
    if m:
        effort = _EFFORT_LABELS[m.group(2)]
        return f"Gemini {m.group(1).title()} ({effort})"

    m = re.match(r"^claude-([a-z]+)-(\d+)-(\d+)-(none|low|medium|high|xhigh|max)$", raw)
    if m:
        effort = _EFFORT_LABELS[m.group(4)]
        return f"Claude {m.group(1).title()} {m.group(2)}.{m.group(3)} ({effort})"

    if label:
        return label
    return raw


def _find_active_session():
    home = os.path.expanduser("~")
    brain_root = os.path.join(home, ".gemini", "antigravity-cli", "brain")
    if not os.path.isdir(brain_root):
        return None, None, False

    # Walk ancestor processes to locate the owning agy process and its open conversation DB/lock
    pid = os.getppid()
    saw_agy = False
    conv_re = re.compile(r"/(?:conversations|presence)/([0-9a-fA-F-]{36})\.(?:db|lock)$")
    for _ in range(6):
        if pid <= 1:
            break
        try:
            cmdline = open(f"/proc/{pid}/cmdline", "rb").read().decode("utf-8", "ignore")
            if "agy" in cmdline or "antigravity" in cmdline:
                saw_agy = True
                for fd_path in glob.glob(f"/proc/{pid}/fd/*"):
                    try:
                        target = os.readlink(fd_path)
                    except OSError:
                        continue
                    m = conv_re.search(target)
                    if m:
                        conv_id = m.group(1)
                        tpath = os.path.join(
                            brain_root, conv_id, ".system_generated", "logs", "transcript.jsonl"
                        )
                        if os.path.isfile(tpath):
                            return tpath, conv_id, True
            stat_fields = open(f"/proc/{pid}/stat", "r").read().split()
            pid = int(stat_fields[3])
        except Exception:
            break

    if saw_agy:
        candidates = glob.glob(os.path.join(brain_root, "*", ".system_generated", "logs", "transcript.jsonl"))
        now = time.time()
        recent = [(os.path.getmtime(p), p) for p in candidates if now - os.path.getmtime(p) < 120]
        if recent:
            recent.sort(reverse=True)
            tpath = recent[0][1]
            m = re.search(r"/brain/([0-9a-fA-F-]{36})/", tpath)
            return tpath, (m.group(1) if m else None), True
    return None, None, saw_agy


def _find_active_transcript():
    tpath, _, _ = _find_active_session()
    return tpath


def _collect_task_metrics(session_info=None):
    if session_info is None:
        tpath, conv_id, _ = _find_active_session()
    else:
        tpath, conv_id, _ = session_info
    if not tpath:
        return None

    last_user_ts = None
    turn_reqs = 0
    turn_in = 0
    turn_cache = 0
    turn_out = 0
    sess_reqs = 0
    sess_total = 0
    turn_model_slug = ""
    sess_model_slug = ""
    last_slug_line = -1
    last_model_label = ""
    last_label_line = -1

    try:
        with open(tpath, "r", encoding="utf-8", errors="replace") as f:
            for line_no, line in enumerate(f):
                line = line.strip()
                if not line:
                    continue
                try:
                    entry = json.loads(line)
                except Exception:
                    continue
                etype = entry.get("type")
                if etype == "USER_INPUT":
                    last_user_ts = entry.get("created_at")
                    turn_reqs = 0
                    turn_in = 0
                    turn_cache = 0
                    turn_out = 0
                    turn_model_slug = ""
                    content = entry.get("content") or ""
                    if isinstance(content, str):
                        m = _MODEL_SELECTION_RE.search(content)
                        if m:
                            last_model_label = m.group(1).strip()
                            last_label_line = line_no
                elif etype == "PLANNER_RESPONSE":
                    in_t = int(entry.get("input_tokens") or 0)
                    cache_t = int(entry.get("cache_read_tokens") or 0)
                    out_t = int(entry.get("output_tokens") or 0)
                    model_slug = (entry.get("model") or "").strip()
                    if model_slug:
                        sess_model_slug = model_slug
                        last_slug_line = line_no
                        if last_user_ts is not None:
                            turn_model_slug = model_slug
                    sess_reqs += 1
                    sess_total += in_t + cache_t + out_t
                    if last_user_ts is not None:
                        turn_reqs += 1
                        turn_in += in_t
                        turn_cache += cache_t
                        turn_out += out_t
    except Exception:
        return None

    if not last_user_ts:
        return None

    try:
        iso = last_user_ts.replace("Z", "+00:00")
        start_dt = datetime.datetime.fromisoformat(iso).astimezone()
    except Exception:
        return None

    end_dt = datetime.datetime.now().astimezone()
    dur_str = _format_duration((end_dt - start_dt).total_seconds())
    start_str = start_dt.strftime("%H:%M:%S")
    end_str = end_dt.strftime("%H:%M:%S")
    turn_total = turn_in + turn_cache + turn_out

    effective_slug = turn_model_slug or sess_model_slug
    prefer_label = last_label_line > last_slug_line and bool(last_model_label)
    model_name = _format_model_name(effective_slug, last_model_label, prefer_label=prefer_label)
    turn_key = f"{conv_id or tpath}:{last_user_ts}"

    return {
        "start": start_str,
        "end": end_str,
        "duration": dur_str,
        "reqs": turn_reqs,
        "in_tokens": turn_in,
        "cache_tokens": turn_cache,
        "out_tokens": turn_out,
        "total_tokens": turn_total,
        "sess_reqs": sess_reqs,
        "sess_tokens": sess_total,
        "model_slug": effective_slug,
        "model": model_name,
        "turn_key": turn_key,
    }


def _usage_state_path():
    override = os.environ.get("TERMUX_DEVICE_USAGE_STATE")
    if override:
        return override
    home = os.path.expanduser("~")
    cache_root = os.environ.get("XDG_CACHE_HOME") or os.path.join(home, ".cache")
    return os.path.join(cache_root, "termux-device", "usage_state.json")


def _load_usage_state(path=None):
    target = path or _usage_state_path()
    try:
        with open(target, "r", encoding="utf-8") as f:
            data = json.load(f)
        if isinstance(data, dict) and isinstance(data.get("groups"), dict):
            return data
    except Exception:
        pass
    return {"version": 1, "groups": {}}


def _save_usage_state(state, path=None):
    target = path or _usage_state_path()
    parent = os.path.dirname(target)
    tmp_path = None
    try:
        os.makedirs(parent, exist_ok=True)
        fd, tmp_path = tempfile.mkstemp(prefix=".usage_state_", suffix=".tmp", dir=parent)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(state, f, indent=2, sort_keys=True)
        os.replace(tmp_path, target)
    except Exception:
        if tmp_path:
            try:
                os.unlink(tmp_path)
            except OSError:
                pass


def _find_agy_bin():
    agy_bin = shutil.which("agy")
    if agy_bin:
        return agy_bin
    prefix = os.environ.get("PREFIX", "/data/data/com.termux/files/usr")
    candidate = os.path.join(prefix, "bin", "agy")
    if os.path.isfile(candidate) and os.access(candidate, os.X_OK):
        return candidate
    return None


def _fetch_agy_usage(timeout=None):
    if os.environ.get("TERMUX_NOTIFY_DISABLE_USAGE") == "1":
        return None
    agy_bin = _find_agy_bin()
    if not agy_bin:
        return None
    if timeout is None:
        try:
            timeout = max(2.0, min(float(os.environ.get("TERMUX_NOTIFY_USAGE_TIMEOUT", "15.0")), 45.0))
        except (TypeError, ValueError):
            timeout = 15.0
    try:
        rc, out, _ = run_cmd_safe([agy_bin, "usage", "--json"], timeout=timeout)
        if rc != 0 or not out.strip():
            return None
        payload = json.loads(out)
        groups = payload.get("command", {}).get("data", {}).get("groups")
        if isinstance(groups, list) and groups:
            return groups
    except Exception:
        return None
    return None


def _window_key(window_name, bucket_id):
    w = (window_name or "").strip().lower()
    bid = (bucket_id or "").strip().lower()
    if w in ("5h", "5-hour") or bid.endswith("-5h"):
        return "5h"
    if w in ("weekly", "7d") or "weekly" in bid:
        return "weekly"
    return w or bid


def _select_usage_group(groups, model_slug="", model_name=""):
    if not groups:
        return None

    base_name = re.sub(r"\s*\([^)]*\)\s*$", "", (model_name or "").strip()).lower()
    if base_name:
        for grp in groups:
            desc = (grp.get("description") or "").lower()
            if base_name in desc:
                return grp

    slug = (model_slug or "").lower()
    is_3p = any(tok in slug for tok in ("claude", "gpt", "openai", "anthropic", "o1-", "o3-", "o4-")) or any(
        tok in base_name for tok in ("claude", "gpt")
    )
    for grp in groups:
        gname = (grp.get("name") or "").lower()
        buckets = grp.get("buckets") or []
        bucket_ids = " ".join((b.get("id") or "").lower() for b in buckets)
        if is_3p and ("claude" in gname or "gpt" in gname or "3p-" in bucket_ids):
            return grp
        if not is_3p and ("gemini" in gname or "gemini-" in bucket_ids):
            return grp

    return groups[0]


@contextlib.contextmanager
def _usage_state_lock(path=None):
    target = path or _usage_state_path()
    parent = os.path.dirname(target)
    os.makedirs(parent, exist_ok=True)
    lock_path = target + ".lock"
    with open(lock_path, "a+", encoding="utf-8") as lf:
        fcntl.flock(lf.fileno(), fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(lf.fileno(), fcntl.LOCK_UN)


def _extract_groups_buckets(groups):
    out = {}
    for grp in groups or []:
        group_name = grp.get("name") or "Quota"
        buckets = {}
        for b in grp.get("buckets") or []:
            rem_raw = b.get("remaining_fraction")
            if rem_raw is None:
                continue
            try:
                rem_frac = max(0.0, min(1.0, float(rem_raw)))
            except (TypeError, ValueError):
                continue
            key = _window_key(b.get("window"), b.get("id"))
            buckets[key] = {
                "id": b.get("id") or key,
                "window": key,
                "remaining_fraction": rem_frac,
                "reset_time": b.get("reset_time") or "",
            }
        if buckets:
            out[group_name] = buckets
    return out


def _record_prompt_baseline(conv_id=None, groups=None, state_path=None, started_at=None, max_reuse_age=15.0):
    if os.environ.get("TERMUX_NOTIFY_DISABLE_USAGE") == "1":
        return False
    now_ts = time.time()
    hook_started = float(started_at) if started_at is not None else now_ts
    key = (conv_id or "_global").strip() or "_global"

    reused_groups = None
    if groups is None:
        with _usage_state_lock(state_path):
            state = _load_usage_state(state_path)
            cand = {}
            newest_ok = True
            for gname, gstate in (state.get("groups") or {}).items():
                latest = gstate.get("latest") if isinstance(gstate, dict) else None
                if not isinstance(latest, dict):
                    continue
                lts = latest.get("epoch")
                if lts is None or (now_ts - float(lts)) > max_reuse_age:
                    newest_ok = False
                    break
                if latest.get("buckets"):
                    cand[gname] = latest["buckets"]
            if newest_ok and cand:
                reused_groups = cand

    if reused_groups is not None:
        group_buckets = reused_groups
    else:
        fetched = groups if groups is not None else _fetch_agy_usage()
        group_buckets = _extract_groups_buckets(fetched)
    if not group_buckets:
        return False

    now_iso = datetime.datetime.now(datetime.timezone.utc).isoformat()
    with _usage_state_lock(state_path):
        state = _load_usage_state(state_path)
        conv_last_notify = state.get("conv_last_notify")
        if not isinstance(conv_last_notify, dict):
            conv_last_notify = {}
        for gname, buckets in group_buckets.items():
            gstate = state["groups"].get(gname)
            if not isinstance(gstate, dict):
                gstate = {}
            latest = gstate.get("latest") if isinstance(gstate.get("latest"), dict) else None
            latest_epoch = float(latest.get("epoch") or 0.0) if latest else 0.0

            # Jangan timpa baseline jika task yang sama sudah keburu selesai setelah hook dimulai
            if groups is None and reused_groups is None:
                if key != "_global":
                    conv_done = float(conv_last_notify.get(key) or 0.0)
                    if conv_done >= hook_started:
                        continue
                    latest_turn = str(latest.get("turn_key") or "") if latest else ""
                    if not conv_done and latest and latest_turn.startswith(f"{key}:") and latest_epoch >= hook_started:
                        continue
                elif latest and latest_epoch >= hook_started:
                    continue

            pbs = gstate.get("prompt_baselines")
            if not isinstance(pbs, dict):
                pbs = {}
            # Batasi ukuran dictionary prompt_baselines agar file tetap kecil
            if len(pbs) > 40:
                oldest = sorted(pbs.items(), key=lambda kv: float((kv[1] or {}).get("started_at") or 0.0))
                for old_k, _ in oldest[: len(pbs) - 30]:
                    pbs.pop(old_k, None)
            pbs[key] = {
                "started_at": hook_started,
                "timestamp": now_iso,
                "buckets": buckets,
            }
            gstate["prompt_baselines"] = pbs
            if not latest:
                gstate["latest"] = {
                    "timestamp": now_iso,
                    "epoch": hook_started,
                    "turn_key": "",
                    "buckets": buckets,
                }
            state["groups"][gname] = gstate
        _save_usage_state(state, state_path)
    return True


def _compute_usage_summary(groups, model_slug="", model_name="", turn_key=None, conv_id=None, state_path=None, persist=True):
    grp = _select_usage_group(groups, model_slug=model_slug, model_name=model_name)
    if not grp:
        return None

    group_name = grp.get("name") or "Quota"
    extracted = _extract_groups_buckets([grp])
    raw_buckets = extracted.get(group_name) or {}
    if not raw_buckets:
        return None

    pb_key = (conv_id or "").strip()
    now_epoch = time.time()
    now_iso = datetime.datetime.now(datetime.timezone.utc).isoformat()

    with _usage_state_lock(state_path):
        state = _load_usage_state(state_path)
        gstate = state["groups"].get(group_name)
        if not isinstance(gstate, dict):
            gstate = {}

        latest = gstate.get("latest") if isinstance(gstate.get("latest"), dict) else None
        turn_baseline = gstate.get("turn_baseline") if isinstance(gstate.get("turn_baseline"), dict) else None
        turn_baselines = gstate.get("turn_baselines") if isinstance(gstate.get("turn_baselines"), dict) else {}
        pbs = gstate.get("prompt_baselines") if isinstance(gstate.get("prompt_baselines"), dict) else {}
        conv_last_notify = state.get("conv_last_notify")
        if not isinstance(conv_last_notify, dict):
            conv_last_notify = {}

        prompt_entry = pbs.get(pb_key) if pb_key and isinstance(pbs.get(pb_key), dict) else None
        global_entry = pbs.get("_global") if isinstance(pbs.get("_global"), dict) else None
        latest_epoch = float(latest.get("epoch") or 0.0) if latest else 0.0
        latest_turn_key = str(latest.get("turn_key") or "") if latest else ""

        prompt_is_fresh = False
        if isinstance(prompt_entry, dict) and prompt_entry.get("buckets"):
            pb_started = float(prompt_entry.get("started_at") or 0.0)
            if pb_key in conv_last_notify:
                prompt_is_fresh = pb_started >= float(conv_last_notify.get(pb_key) or 0.0)
            elif latest and latest_turn_key.startswith(f"{pb_key}:"):
                prompt_is_fresh = pb_started >= latest_epoch
            else:
                prompt_is_fresh = True

        global_is_fresh = False
        if isinstance(global_entry, dict) and global_entry.get("buckets"):
            g_started = float(global_entry.get("started_at") or 0.0)
            global_is_fresh = (not latest) or (g_started >= latest_epoch)

        pb_candidate = prompt_entry if prompt_is_fresh else (global_entry if global_is_fresh else None)
        pb_is_fresh = pb_candidate is not None
        used_global_pb = pb_is_fresh and (pb_candidate is global_entry)

        matched_turn_baseline = None
        if turn_key:
            if isinstance(turn_baselines.get(turn_key), dict):
                matched_turn_baseline = turn_baselines[turn_key]
            elif turn_baseline and turn_baseline.get("turn_key") == turn_key:
                matched_turn_baseline = turn_baseline

        if matched_turn_baseline:
            prev_source = matched_turn_baseline
            baseline_source = matched_turn_baseline.get("source") or "previous_notify"
            turn_baseline = matched_turn_baseline
        elif pb_is_fresh:
            prev_source = pb_candidate
            baseline_source = "prompt_hook"
            turn_baseline = {
                "turn_key": turn_key or "",
                "source": baseline_source,
                "buckets": pb_candidate.get("buckets") or {},
            }
        else:
            prev_source = latest
            baseline_source = "previous_notify" if latest else "none"
            turn_baseline = {
                "turn_key": turn_key or "",
                "source": baseline_source,
                "buckets": (latest.get("buckets") if latest else {}) or {},
            }

        prev_buckets = (prev_source.get("buckets") if isinstance(prev_source, dict) else {}) or {}

        summary_buckets = {}
        for key, curr in raw_buckets.items():
            rem_frac = curr["remaining_fraction"]
            rem_pct = round(rem_frac * 100.0, 2)
            used_total_pct = round(max(0.0, min(100.0, 100.0 - rem_pct)), 2)
            delta_pct = None
            was_reset = False

            prev = prev_buckets.get(key)
            if isinstance(prev, dict) and prev.get("remaining_fraction") is not None:
                try:
                    prev_frac = float(prev["remaining_fraction"])
                except (TypeError, ValueError):
                    prev_frac = None
                prev_reset = prev.get("reset_time") or ""
                curr_reset = curr["reset_time"]
                if prev_frac is not None:
                    same_window = bool(curr_reset and prev_reset and curr_reset == prev_reset)
                    reset_jump = 0.02 if same_window else 1e-4
                    if (curr_reset and prev_reset and curr_reset != prev_reset) or (rem_frac > prev_frac + reset_jump):
                        was_reset = True
                    else:
                        delta_pct = round(max(0.0, (prev_frac - rem_frac) * 100.0), 2)

            summary_buckets[key] = {
                "id": curr["id"],
                "window": key,
                "remaining_pct": rem_pct,
                "used_total_pct": used_total_pct,
                "delta_pct": delta_pct,
                "reset": was_reset,
                "reset_time": curr["reset_time"],
            }

        if persist:
            if pb_key:
                conv_last_notify[pb_key] = now_epoch
                if len(conv_last_notify) > 60:
                    oldest_conv = sorted(conv_last_notify.items(), key=lambda kv: float(kv[1] or 0.0))
                    for old_c, _ in oldest_conv[: len(conv_last_notify) - 40]:
                        conv_last_notify.pop(old_c, None)
                state["conv_last_notify"] = conv_last_notify

            if turn_key:
                turn_baselines.pop(turn_key, None)
                turn_baselines[turn_key] = turn_baseline
                if len(turn_baselines) > 20:
                    for dk in list(turn_baselines.keys())[:-15]:
                        turn_baselines.pop(dk, None)

            all_buckets = _extract_groups_buckets(groups)
            for gname, gs in state["groups"].items():
                if not isinstance(gs, dict) or not isinstance(gs.get("prompt_baselines"), dict):
                    continue
                gpbs = gs["prompt_baselines"]
                if pb_key and pb_key in gpbs:
                    entry = gpbs.get(pb_key)
                    if not isinstance(entry, dict) or float(entry.get("started_at") or 0.0) <= now_epoch:
                        gpbs.pop(pb_key, None)
                if used_global_pb:
                    gpbs.pop("_global", None)

            for gname, buckets in all_buckets.items():
                gs = state["groups"].get(gname)
                if not isinstance(gs, dict):
                    gs = {}
                if gname == group_name:
                    gs["turn_baseline"] = turn_baseline
                    if turn_key:
                        gs["turn_baselines"] = turn_baselines
                gs["latest"] = {
                    "timestamp": now_iso,
                    "epoch": now_epoch,
                    "turn_key": (turn_key or "") if gname == group_name else (gs.get("latest", {}).get("turn_key") or ""),
                    "buckets": buckets,
                }
                state["groups"][gname] = gs
            _save_usage_state(state, state_path)

    return {
        "group": group_name,
        "baseline_source": baseline_source,
        "buckets": summary_buckets,
    }


def _format_reset_time(value):
    """Ubah reset_time ISO jadi jam lokal; tambahkan tanggal jika bukan hari ini."""
    if not value:
        return ""
    try:
        dt = datetime.datetime.fromisoformat(str(value).replace("Z", "+00:00")).astimezone()
    except (TypeError, ValueError):
        return ""
    if dt.date() == datetime.datetime.now().astimezone().date():
        return dt.strftime("%H:%M")
    return dt.strftime("%d/%m %H:%M")


def _format_usage_lines(usage_summary):
    if not usage_summary:
        return [], ""
    buckets = usage_summary.get("buckets") or {}
    label_map = {"5h": "5h", "weekly": "7d"}
    ordered_keys = [k for k in ("5h", "weekly") if k in buckets] + [
        k for k in sorted(buckets.keys()) if k not in ("5h", "weekly")
    ]

    usage_lines = []
    primary_rem = ""
    primary_delta = ""
    any_reset = False

    for key in ordered_keys:
        b = buckets[key]
        label = label_map.get(key, key)
        rem = b["remaining_pct"]
        delta = b.get("delta_pct")
        was_reset = b.get("reset", False)
        any_reset = any_reset or was_reset

        if delta is not None and not primary_delta:
            primary_delta = f"abis {label} {delta:.2f}%"
        if not primary_rem:
            primary_rem = f"{label} {rem:.2f}%"

        if delta is not None:
            task_part = f"{delta:.2f}%"
        elif was_reset:
            task_part = "baru reset"
        else:
            task_part = "—"

        parts = [f"{label}: sisa {rem:.2f}%", task_part]
        reset_at = _format_reset_time(b.get("reset_time"))
        if reset_at:
            parts.append(f"reset {reset_at}")
        usage_lines.append("📊 " + " · ".join(parts))

    if primary_delta:
        short_usage = f"{primary_delta} • sisa {primary_rem}"
    elif primary_rem:
        short_usage = f"sisa {primary_rem}" + (" (reset)" if any_reset else "")
    else:
        short_usage = ""

    return usage_lines, short_usage


_LAST_NOTIFY_ID = 0


def _next_notify_id():
    global _LAST_NOTIFY_ID
    candidate = 1_000_000_000 + (int(time.time() * 1000) % 1_000_000_000)
    if candidate <= _LAST_NOTIFY_ID and (_LAST_NOTIFY_ID - candidate) < 500_000_000:
        candidate = _LAST_NOTIFY_ID + 1
    if candidate > 2_147_483_647:
        candidate = 1_000_000_000
    _LAST_NOTIFY_ID = candidate
    return candidate


def _resolve_notify_id(notify_id):
    if notify_id is not None:
        try:
            return int(notify_id)
        except (TypeError, ValueError):
            pass
    return _next_notify_id()


def handle_notify(title, content, sound=True, notify_id=None):
    resolved_id = _resolve_notify_id(notify_id)
    session_info = _find_active_session()
    _, conv_id, saw_agy = session_info
    metrics = _collect_task_metrics(session_info=session_info)

    usage_summary = None
    if saw_agy:
        groups = _fetch_agy_usage()
        if groups:
            usage_summary = _compute_usage_summary(
                groups,
                model_slug=(metrics.get("model_slug", "") if metrics else ""),
                model_name=(metrics.get("model", "") if metrics else ""),
                turn_key=(metrics.get("turn_key") if metrics else None),
                conv_id=conv_id,
            )

    full_content = content
    subtext = ""
    short_text = ""

    stats_lines = []
    short_parts = []
    if metrics:
        subtext = f"{metrics['start']} -> {metrics['end']} ({metrics['duration']})"
        tok_total = _format_tokens(metrics["total_tokens"])
        tok_in = _format_tokens(metrics["in_tokens"])
        tok_cache = _format_tokens(metrics["cache_tokens"])
        tok_out = _format_tokens(metrics["out_tokens"])
        req_count = metrics["reqs"]
        model_name = metrics.get("model") or ""

        if model_name:
            stats_lines.append(f"🤖 {model_name} · {req_count} req")
            short_parts.append(model_name)
        else:
            stats_lines.append(f"🤖 {req_count} req")
        stats_lines.append(f"🔢 {tok_total} (in {tok_in} · cache {tok_cache} · out {tok_out})")

    usage_lines, short_usage = _format_usage_lines(usage_summary)
    if usage_lines:
        stats_lines.extend(usage_lines)
        if short_usage:
            short_parts.append(short_usage)

    if metrics:
        short_parts.append(f"{metrics['reqs']} req • {_format_tokens(metrics['total_tokens'])} tok")

    if stats_lines:
        stats_block = "\n".join(stats_lines)
        full_content = f"{content}\n\n{stats_block}" if content else stats_block
    if short_parts:
        meta_short = " • ".join(short_parts)
        short_text = f"{content} | {meta_short}" if content else meta_short

    if has_termux_api_app() and shutil.which("termux-notification"):
        try:
            api_content = full_content
            if subtext:
                time_line = f"🕒 {subtext}"
                api_content = f"{full_content}\n{time_line}" if full_content else time_line
            cmd = ["termux-notification", "--id", str(resolved_id), "--title", title, "--content", api_content]
            if sound:
                cmd.append("--sound")
            rc, _, _ = run_cmd_safe(cmd, timeout=4.0)
            if rc == 0:
                return "Notifikasi terkirim ke status bar Android."
        except Exception:
            pass

    try:
        rc, _, err = run_native_bridge(
            "notify",
            title,
            full_content,
            "true" if sound else "false",
            str(resolved_id),
            subtext,
            short_text,
            timeout=8.0,
        )
        if rc == 0:
            return "Notifikasi terkirim ke status bar Android."
        return f"Error: {err.strip()}"
    except Exception as e:
        return f"Error: {e}"


def handle_toast(message):
    if has_termux_api_app() and shutil.which("termux-toast"):
        try:
            rc, _, _ = run_cmd_safe(["termux-toast", message], timeout=4.0)
            if rc == 0:
                return "Toast ditampilkan di layar."
        except Exception:
            pass
    try:
        rc, _, err = run_native_bridge("toast", message, timeout=8.0)
        if rc == 0:
            return "Toast ditampilkan di layar."
        return f"Error: {err.strip()}"
    except Exception as e:
        return f"Error: {e}"


def handle_vibrate(duration_ms=500):
    duration_ms = max(1, min(int(duration_ms), 10000))
    timeout_sec = max(8.0, (duration_ms / 1000.0) + 4.0)
    if has_termux_api_app() and shutil.which("termux-vibrate"):
        try:
            rc, _, _ = run_cmd_safe(["termux-vibrate", "-d", str(duration_ms)], timeout=timeout_sec)
            if rc == 0:
                return f"Perangkat bergetar selama {duration_ms}ms."
        except Exception:
            pass
    try:
        rc, _, err = run_native_bridge("vibrate", str(duration_ms), timeout=timeout_sec)
        if rc == 0:
            return f"Perangkat bergetar selama {duration_ms}ms."
        return f"Error: {err.strip()}"
    except Exception as e:
        return f"Error: {e}"


def handle_open_url(url):
    for tool in ("termux-open-url", "termux-open"):
        if shutil.which(tool):
            try:
                rc, _, err = run_cmd_safe([tool, url], timeout=3.5)
                if rc == 0:
                    return f"Membuka URL di browser: {url}"
                return f"Error: {err.strip()}"
            except Exception as e:
                return f"Error: {e}"
    return "Tidak dapat menemukan handler termux-open-url."


def process_message(msg):
    method = msg.get("method")
    msg_id = msg.get("id")

    if method == "initialize":
        return {
            "jsonrpc": "2.0",
            "id": msg_id,
            "result": {
                "protocolVersion": "2024-11-05",
                "capabilities": {
                    "tools": {}
                },
                "serverInfo": {
                    "name": SERVER_NAME,
                    "version": SERVER_VERSION
                }
            }
        }
    elif method == "notifications/initialized":
        return None
    elif method == "ping":
        return {"jsonrpc": "2.0", "id": msg_id, "result": {}}
    elif method == "tools/list":
        return {
            "jsonrpc": "2.0",
            "id": msg_id,
            "result": {
                "tools": TOOLS
            }
        }
    elif method == "tools/call":
        params = msg.get("params", {})
        tool_name = params.get("name")
        args = params.get("arguments", {})

        result_text = ""
        if tool_name == "termux_battery":
            result_text = handle_battery()
        elif tool_name == "termux_clipboard":
            result_text = handle_clipboard(args.get("action", "get"), args.get("text", ""))
        elif tool_name == "termux_notify":
            result_text = handle_notify(
                args.get("title", "AI Notifikasi"),
                args.get("content", ""),
                args.get("sound", True),
                args.get("id"),
            )
        elif tool_name == "termux_toast":
            result_text = handle_toast(args.get("message", ""))
        elif tool_name == "termux_vibrate":
            result_text = handle_vibrate(args.get("duration_ms", 500))
        elif tool_name == "termux_open_url":
            result_text = handle_open_url(args.get("url", ""))
        else:
            result_text = f"Tool '{tool_name}' tidak dikenal."

        return {
            "jsonrpc": "2.0",
            "id": msg_id,
            "result": {
                "content": [
                    {
                        "type": "text",
                        "text": str(result_text)
                    }
                ]
            }
        }
    else:
        if msg_id is not None:
            return {
                "jsonrpc": "2.0",
                "id": msg_id,
                "error": {
                    "code": -32601,
                    "message": f"Method '{method}' tidak didukung."
                }
            }
        return None


def _handle_hook_baseline():
    """Fast non-blocking hook entrypoint for SessionStart / PreInvocation / UserPromptSubmit."""
    conv_id = ""
    skip_worker = False
    try:
        raw = sys.stdin.read()
        if raw.strip():
            payload = json.loads(raw)
            conv_id = str(payload.get("conversationId") or payload.get("conversation_id") or "")
            event_name = str(payload.get("hookEventName") or "")
            if event_name == "PreInvocation" or "invocationNum" in payload:
                inv_num = payload.get("invocationNum", 0)
                if inv_num is not None and int(inv_num) != 0:
                    skip_worker = True
    except Exception:
        pass

    if not skip_worker and os.environ.get("TERMUX_NOTIFY_DISABLE_USAGE") != "1":
        started_at = f"{time.time():.6f}"
        script_path = os.path.abspath(__file__)
        try:
            subprocess.Popen(
                [sys.executable, script_path, "--snapshot-worker", conv_id, started_at],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
                close_fds=True,
            )
        except Exception:
            pass

    sys.stdout.write("{}")
    sys.stdout.flush()


def main():
    if len(sys.argv) >= 2:
        if sys.argv[1] == "--hook-baseline":
            _handle_hook_baseline()
            return
        if sys.argv[1] == "--snapshot-worker":
            conv_id = sys.argv[2] if len(sys.argv) >= 3 else ""
            try:
                started_at = float(sys.argv[3]) if len(sys.argv) >= 4 else time.time()
            except ValueError:
                started_at = time.time()
            _record_prompt_baseline(conv_id=conv_id, started_at=started_at)
            return

    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
            resp = process_message(req)
            if resp is not None:
                sys.stdout.write(json.dumps(resp) + "\n")
                sys.stdout.flush()
        except Exception as e:
            err_resp = {
                "jsonrpc": "2.0",
                "id": None,
                "error": {
                    "code": -32700,
                    "message": f"Parse error: {e}"
                }
            }
            sys.stdout.write(json.dumps(err_resp) + "\n")
            sys.stdout.flush()


if __name__ == "__main__":
    main()
