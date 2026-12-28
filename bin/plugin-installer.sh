#!/data/data/com.termux/files/usr/bin/bash
set -e

# ==============================================================================
# Termux AI Tools - Plugin & MCP Tool Installer (plugin.sh)
# Manages:
#   - MCP Servers for OpenCode (~/.config/opencode/opencode.jsonc)
#   - MCP Servers for Antigravity CLI (~/.gemini/config/mcp_config.json & settings.json)
#   - OpenCode Plugins (~/.config/opencode/plugins/ & plugin array in opencode.jsonc)
#   - Antigravity Plugins (~/.gemini/config/plugins/)
# ==============================================================================

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
HOME_DIR="${HOME:-/data/data/com.termux/files/home}"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

OPENCODE_CONFIG="$HOME_DIR/.config/opencode/opencode.jsonc"
OPENCODE_PLUGINS_DIR="$HOME_DIR/.config/opencode/plugins"
AGY_SETTINGS="$HOME_DIR/.gemini/settings.json"
AGY_MCP_CONFIG="$HOME_DIR/.gemini/config/mcp_config.json"
AGY_PLUGINS_DIR="$HOME_DIR/.gemini/config/plugins"

GREEN="\033[32m"
YELLOW="\033[33m"
CYAN="\033[36m"
MAGENTA="\033[35m"
RED="\033[31m"
BOLD="\033[1m"
DIM="\033[2m"
RESET="\033[0m"

log_info() { echo -e "${CYAN}[INFO]${RESET} $1"; }
log_ok() { echo -e "${GREEN}[OK]${RESET} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${RESET} $1"; }
log_err() { echo -e "${RED}[ERROR]${RESET} $1"; }

if ! command -v python3 >/dev/null 2>&1; then
    log_err "Python3 diperlukan untuk mengelola plugin & MCP server."
    echo "Jalankan: pkg install python"
    exit 1
fi

mkdir -p "$OPENCODE_PLUGINS_DIR"
mkdir -p "$HOME_DIR/.gemini"
mkdir -p "$HOME_DIR/.gemini/config"
mkdir -p "$AGY_PLUGINS_DIR"

# ------------------------------------------------------------------------------
# Python Core Manager
# ------------------------------------------------------------------------------
run_python_manager() {
    python3 - "$@" << 'EOF'
import sys, os, json, shutil, shlex

HOME = os.path.expanduser("~")
REPO_DIR = sys.argv[2] if len(sys.argv) > 2 else os.path.join(HOME, "termux-ai-tools")
OPENCODE_CONFIG = os.path.join(HOME, ".config/opencode/opencode.jsonc")
OPENCODE_PLUGINS_DIR = os.path.join(HOME, ".config/opencode/plugins")
AGY_SETTINGS = os.path.join(HOME, ".gemini/settings.json")
AGY_MCP_CONFIG = os.path.join(HOME, ".gemini/config/mcp_config.json")
AGY_PLUGINS_DIR = os.path.join(HOME, ".gemini/config/plugins")

PYTHON_BIN = shutil.which("python3") or "/data/data/com.termux/files/usr/bin/python3"
NPX_BIN = shutil.which("npx") or "npx"

PRESETS = {
    "termux-device": {
        "name": "Termux Device Bridge",
        "desc": "Android Bridge: Baterai, Notifikasi, Clipboard, Toast, Sensor",
        "command": PYTHON_BIN,
        "args": [os.path.join(REPO_DIR, "mcp/termux-device/server.py")],
        "env": {}
    },
    "fetch": {
        "name": "Web Fetcher",
        "desc": "Akses konten halaman web & REST API secara instan (@modelcontextprotocol/server-fetch)",
        "command": NPX_BIN,
        "args": ["-y", "@modelcontextprotocol/server-fetch"],
        "env": {}
    },
    "sqlite": {
        "name": "SQLite Database Explorer",
        "desc": "Baca & eksekusi query database SQLite (@modelcontextprotocol/server-sqlite)",
        "command": NPX_BIN,
        "args": ["-y", "@modelcontextprotocol/server-sqlite", "--db-path", os.path.join(HOME, ".local/share/opencode/opencode.db")],
        "env": {}
    },
    "filesystem": {
        "name": "Filesystem Manager",
        "desc": "Operasi baca/tulis direktori terisolasi (@modelcontextprotocol/server-filesystem)",
        "command": NPX_BIN,
        "args": ["-y", "@modelcontextprotocol/server-filesystem", HOME],
        "env": {}
    },
    "memory": {
        "name": "Memory Knowledge Graph",
        "desc": "Memori persisten konteks antar sesi (@modelcontextprotocol/server-memory)",
        "command": NPX_BIN,
        "args": ["-y", "@modelcontextprotocol/server-memory"],
        "env": {}
    },
    "github": {
        "name": "GitHub Integration",
        "desc": "Akses repository, issue & PR GitHub (@modelcontextprotocol/server-github)",
        "command": NPX_BIN,
        "args": ["-y", "@modelcontextprotocol/server-github"],
        "env": {"GITHUB_PERSONAL_ACCESS_TOKEN": ""}
    },
    "code-review-graph": {
        "name": "Code Review Graph",
        "desc": "Knowledge graph & semantic code review tool (crg serve)",
        "command": shutil.which("python3.14") or PYTHON_BIN,
        "args": ["-m", "code_review_graph", "serve"],
        "cwd": HOME,
        "env": {}
    },
    "puppeteer": {
        "name": "Puppeteer Browser Automation",
        "desc": "Otomatisasi browser headless (@modelcontextprotocol/server-puppeteer)",
        "command": NPX_BIN,
        "args": ["-y", "@modelcontextprotocol/server-puppeteer"],
        "env": {}
    },
    "obscura": {
        "name": "Obscura Headless Browser",
        "desc": "Native ARM64 Headless Browser & Web Scraper (obscura mcp)",
        "command": shutil.which("obscura") or "/data/data/com.termux/files/usr/bin/obscura",
        "args": ["mcp"],
        "env": {}
    }
}

KNOWN_MCP_DESCS = {
    "termux-device": "Android Bridge: Baterai, Notifikasi, Clipboard, Toast, Sensor",
    "code-review-graph": "Knowledge Graph & Semantic Code Review (CRG Engine)",
    "fetch": "Web Page Content & REST API Fetcher (@modelcontextprotocol/server-fetch)",
    "sqlite": "SQLite Database Explorer & Query Runner",
    "filesystem": "Secure Filesystem Access & File Operations",
    "memory": "Persistent Knowledge Graph Memory across Sessions",
    "github": "GitHub Repository, Issues & Pull Requests Integration",
    "puppeteer": "Headless Browser Automation & Web Scraping",
    "obscura": "Native ARM64 Headless Browser & Web Scraper (obscura mcp)"
}

KNOWN_PLUGIN_DESCS = {
    "rtk.ts": "Token Optimization & Bash Command Rewriter (OpenCode)",
    "rtk": "Token Optimization & Bash Command Rewriter (OpenCode)",
    "termux-notifier.ts": "Android Push Notifications & Toast on Task Done",
    "termux-notifier": "Android Push Notifications & Toast on Task Done",
    "crg-plugin.ts": "Code Review Graph Hook & Auto Graph Updater",
    "crg-plugin": "Code Review Graph Hook & Auto Graph Updater",
    "i-have-adhd.mjs": "Subagent Attention & Context Stream Filter",
    "antislop": "Anti-slop coding guidelines & prompt defense bundle",
    "context-mode": "Context window saver (sandboxed execution, FTS5 search, session continuity)"
}

def normalize_target(t):
    if not t:
        return "all"
    t = str(t).lower().strip()
    if t in ("1", "agy", "antigravity", "gemini"):
        return "agy"
    elif t in ("2", "oc", "opencode"):
        return "opencode"
    elif t in ("3", "all", "both", "keduanya"):
        return "all"
    return "all"

def strip_jsonc_comments(text):
    result = []
    i = 0
    in_string = False
    escape = False
    n = len(text)
    while i < n:
        c = text[i]
        if in_string:
            result.append(c)
            if escape:
                escape = False
            elif c == '\\':
                escape = True
            elif c == '"':
                in_string = False
            i += 1
        else:
            if c == '"':
                in_string = True
                result.append(c)
                i += 1
            elif c == '/' and i + 1 < n and text[i+1] == '/':
                i += 2
                while i < n and text[i] != '\n':
                    i += 1
            elif c == '/' and i + 1 < n and text[i+1] == '*':
                i += 2
                while i + 1 < n and not (text[i] == '*' and text[i+1] == '/'):
                    i += 1
                i += 2
            else:
                result.append(c)
                i += 1
    return ''.join(result)

def load_json(path):
    if not os.path.exists(path):
        return {}
    try:
        with open(path, 'r', encoding='utf-8') as f:
            content = f.read().strip()
            if not content:
                return {}
            return json.loads(strip_jsonc_comments(content))
    except Exception:
        return {}

def save_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if os.path.exists(path):
        try:
            with open(path + ".bak", 'w', encoding='utf-8') as bak:
                with open(path, 'r', encoding='utf-8') as src:
                    bak.write(src.read())
        except Exception:
            pass
    with open(path, 'w', encoding='utf-8') as f:
        json.dump(data, f, indent=2)

def load_agy_mcp_servers():
    """Load MCP servers for Antigravity, synchronizing mcp_config.json and settings.json."""
    servers = {}
    
    # 1. Authoritative config for agy /mcp
    c_data = load_json(AGY_MCP_CONFIG)
    if "mcpServers" in c_data and isinstance(c_data["mcpServers"], dict):
        servers.update(c_data["mcpServers"])
        
    # 2. Legacy / hooks config
    s_data = load_json(AGY_SETTINGS)
    if "mcpServers" in s_data and isinstance(s_data["mcpServers"], dict):
        for k, v in s_data["mcpServers"].items():
            if k not in servers:
                servers[k] = v

    # Auto-repair / sync both files if one was missing entries
    if servers:
        need_sync_c = ("mcpServers" not in c_data) or (len(c_data.get("mcpServers", {})) != len(servers))
        need_sync_s = ("mcpServers" not in s_data) or (len(s_data.get("mcpServers", {})) != len(servers))
        if need_sync_c:
            c_data["mcpServers"] = servers
            save_json(AGY_MCP_CONFIG, c_data)
        if need_sync_s:
            s_data["mcpServers"] = servers
            save_json(AGY_SETTINGS, s_data)

    return servers

def save_agy_mcp_server(name, entry):
    """Save an MCP server to both ~/.gemini/config/mcp_config.json and settings.json."""
    # 1. Save to mcp_config.json (Read by agy /mcp)
    c_data = load_json(AGY_MCP_CONFIG)
    if "mcpServers" not in c_data or not isinstance(c_data["mcpServers"], dict):
        c_data["mcpServers"] = {}
    c_data["mcpServers"][name] = entry
    save_json(AGY_MCP_CONFIG, c_data)

    # 2. Save to settings.json (For compatibility)
    s_data = load_json(AGY_SETTINGS)
    if "mcpServers" not in s_data or not isinstance(s_data["mcpServers"], dict):
        s_data["mcpServers"] = {}
    s_data["mcpServers"][name] = entry
    save_json(AGY_SETTINGS, s_data)

def remove_agy_mcp_server(name):
    """Remove an MCP server from both ~/.gemini/config/mcp_config.json and settings.json."""
    removed = False
    c_data = load_json(AGY_MCP_CONFIG)
    if "mcpServers" in c_data and isinstance(c_data["mcpServers"], dict) and name in c_data["mcpServers"]:
        del c_data["mcpServers"][name]
        save_json(AGY_MCP_CONFIG, c_data)
        removed = True

    s_data = load_json(AGY_SETTINGS)
    if "mcpServers" in s_data and isinstance(s_data["mcpServers"], dict) and name in s_data["mcpServers"]:
        del s_data["mcpServers"][name]
        save_json(AGY_SETTINGS, s_data)
        removed = True
    return removed

# ------------------------------------------------------------------------------
# Action: LIST STATUS (MCP SERVERS vs PLUGINS)
# ------------------------------------------------------------------------------
def action_list():
    opencode_data = load_json(OPENCODE_CONFIG)
    agy_mcp = load_agy_mcp_servers()

    oc_mcp_raw = opencode_data.get("mcp", {})
    oc_mcp = oc_mcp_raw.get("servers", oc_mcp_raw) if isinstance(oc_mcp_raw, dict) else {}

    all_mcp_names = sorted(list(set(agy_mcp.keys()) | set(oc_mcp.keys())))
    both_mcps = [k for k in all_mcp_names if k in agy_mcp and k in oc_mcp]
    agy_only_mcps = [k for k in all_mcp_names if k in agy_mcp and k not in oc_mcp]
    oc_only_mcps = [k for k in all_mcp_names if k in oc_mcp and k not in agy_mcp]

    # Plugins OpenCode (support OpenCode v1 "plugin" and v2 "plugins")
    plugins_array = []
    for key in ("plugin", "plugins"):
        val = opencode_data.get(key, [])
        if isinstance(val, list):
            plugins_array.extend(val)
    files_in_plugins_dir = os.listdir(OPENCODE_PLUGINS_DIR) if os.path.exists(OPENCODE_PLUGINS_DIR) else []
    all_oc_plugins = set(files_in_plugins_dir)
    for p in plugins_array:
        all_oc_plugins.add(os.path.basename(str(p)))
    all_oc_plugins = sorted(list(all_oc_plugins))

    # Plugins Antigravity
    agy_plugins = []
    if os.path.exists(AGY_PLUGINS_DIR):
        for entry in sorted(os.listdir(AGY_PLUGINS_DIR)):
            fp = os.path.join(AGY_PLUGINS_DIR, entry)
            if os.path.isdir(fp):
                agy_plugins.append(entry)

    W = 92
    print("\033[1m\033[36m" + "=" * W + "\033[0m")
    print("\033[1m" + "📊 STATUS INTEGRASI: MCP SERVERS vs RUNTIME PLUGINS".center(W) + "\033[0m")
    print("\033[1m\033[36m" + "=" * W + "\033[0m")
    print(" \033[1m\033[33m💡 PANDUAN PERBEDAAN:\033[0m")
    print("   • \033[1m\033[32m[MCP SERVER]\033[0m : Server Tool (stdio/SSE) yang dipanggil model AI (Baterai, DB, Web, Git).")
    print("   • \033[1m\033[35m[PLUGIN]\033[0m     : Ekstensi runtime (TS/JS/Bundle) untuk hook event lifecycle & command rewriter.")
    print("\033[2m" + "─" * W + "\033[0m")
    print(f" \033[1m📈 RINGKASAN:\033[0m")
    print(f"   • Total MCP Servers : \033[1m{len(all_mcp_names)}\033[0m terpasang  (\033[32m{len(both_mcps)} di Keduanya\033[0m | \033[36m{len(agy_only_mcps)} AGY saja\033[0m | \033[33m{len(oc_only_mcps)} OpenCode saja\033[0m)")
    print(f"   • Total Plugins     : \033[1m{len(all_oc_plugins) + len(agy_plugins)}\033[0m terdeteksi  (\033[35m{len(all_oc_plugins)} OpenCode\033[0m | \033[35m{len(agy_plugins)} Antigravity bundle\033[0m)")
    print("\033[1m\033[36m" + "=" * W + "\033[0m\n")

    # --------------------------------------------------------------------------
    # SECTION 1: MCP SERVERS
    # --------------------------------------------------------------------------
    print("\033[1m\033[32m🔌 [KATEGORI 1: MODEL CONTEXT PROTOCOL (MCP) SERVERS]\033[0m")
    print("   \033[2mMenyediakan tools & context provider yang dipanggil oleh model AI\033[0m\n")

    if all_mcp_names:
        print("  \033[1m🌐 Matriks Status Platform:\033[0m")
        for name in all_mcp_names:
            in_agy = name in agy_mcp
            in_oc = name in oc_mcp
            if in_agy and in_oc:
                badge = "\033[1m\033[32m[🌐 KEDUANYA: AGY + OpenCode]\033[0m"
            elif in_agy:
                badge = "\033[1m\033[36m[🚀 AGY SAJA]\033[0m                "
            else:
                badge = "\033[1m\033[33m[⚡ OPENCODE SAJA]\033[0m           "
            desc = KNOWN_MCP_DESCS.get(name, "")
            desc_str = f" \033[2m({desc})\033[0m" if desc else ""
            print(f"    • \033[1m{name:<18}\033[0m -> {badge}{desc_str}")
        print()

        # Detail AGY
        print("  \033[1m1.1 Antigravity CLI (~/.gemini/config/mcp_config.json):\033[0m")
        if agy_mcp:
            for name, cfg in agy_mcp.items():
                cmd = cfg.get("command", "")
                args = " ".join(str(a) for a in cfg.get("args", []))
                full = f"{cmd} {args}".strip()
                if len(full) > 42:
                    full = full[:39] + "..."
                print(f"    • \033[32m[AKTIF]\033[0m \033[1m\033[32m[MCP]\033[0m \033[1m{name:<18}\033[0m -> {full}")
        else:
            print("    \033[33m(Belum ada MCP server terpasang di Antigravity)\033[0m")
        print()

        # Detail OpenCode
        print("  \033[1m1.2 OpenCode (~/.config/opencode/opencode.jsonc):\033[0m")
        if oc_mcp:
            for name, cfg in oc_mcp.items():
                if not isinstance(cfg, dict):
                    continue
                cmd_arr = cfg.get("command", [])
                full = " ".join(cmd_arr) if isinstance(cmd_arr, list) else str(cmd_arr)
                if len(full) > 42:
                    full = full[:39] + "..."
                status = "\033[32m[AKTIF]\033[0m" if cfg.get("enabled", True) else "\033[31m[NONAKTIF]\033[0m"
                print(f"    • {status} \033[1m\033[32m[MCP]\033[0m \033[1m{name:<18}\033[0m -> {full}")
        else:
            print("    \033[33m(Belum ada MCP server terpasang di OpenCode)\033[0m")
    else:
        print("  \033[33m(Belum ada MCP server yang terpasang di sistem)\033[0m")

    print("\n" + "\033[2m" + "─" * W + "\033[0m\n")

    # --------------------------------------------------------------------------
    # SECTION 2: PLUGINS
    # --------------------------------------------------------------------------
    print("\033[1m\033[35m🧩 [KATEGORI 2: RUNTIME PLUGINS & EXTENSIONS]\033[0m")
    print("   \033[2mModul JavaScript/TypeScript & bundle untuk hook event runtime aplikasi\033[0m\n")

    # OpenCode Plugins
    print("  \033[1m2.1 OpenCode Plugins (~/.config/opencode/plugins/ & opencode.jsonc):\033[0m")
    if all_oc_plugins:
        for pfile in all_oc_plugins:
            is_active = any(pfile in str(entry) for entry in plugins_array)
            st = "\033[32m[AKTIF]\033[0m   " if is_active else "\033[33m[TERSEDIA]\033[0m"
            desc = KNOWN_PLUGIN_DESCS.get(pfile, "OpenCode Extension Plugin")
            print(f"    • {st} \033[1m\033[35m[PLUGIN]\033[0m \033[1m{pfile:<20}\033[0m -> {desc}")
    else:
        print("    \033[33m(Tidak ada plugin di OpenCode)\033[0m")
    print()

    # AGY Plugins
    print("  \033[1m2.2 Antigravity Plugins (~/.gemini/config/plugins/):\033[0m")
    if agy_plugins:
        for pdir in agy_plugins:
            desc = KNOWN_PLUGIN_DESCS.get(pdir, "Antigravity Customization Plugin Bundle")
            print(f"    • \033[32m[AKTIF]\033[0m   \033[1m\033[35m[PLUGIN]\033[0m \033[1m{pdir:<20}\033[0m -> {desc}")
    else:
        print("    \033[33m(Tidak ada plugin di ~/.gemini/config/plugins/)\033[0m")

    print("\n\033[1m\033[36m" + "=" * W + "\033[0m")

# ------------------------------------------------------------------------------
# Action: INSTALL MCP SERVER (TARGET: AGY / OPENCODE / ALL)
# ------------------------------------------------------------------------------
def action_install_mcp(preset_id, target="all", custom_env=None):
    target = normalize_target(target)
    if preset_id not in PRESETS:
        skill_presets = ["prompt-master", "antislop", "ui-ux-pro-max", "banner-design"]
        if preset_id in skill_presets or "skill" in preset_id.lower() or preset_id.endswith(".git") or "/" in preset_id:
            print(f"\033[33m[INFO]\033[0m '{preset_id}' terdeteksi sebagai AI Agent Skill (bukan MCP Server).")
            print(f"       Gunakan perintah Skill Manager: \033[1m\033[32maiskill install {preset_id}\033[0m atau \033[1mskill.sh\033[0m")
            return
        print(f"\033[31m[ERROR]\033[0m Preset '{preset_id}' tidak dikenal.")
        return

    info = PRESETS[preset_id]
    cmd = info["command"]
    args = info["args"]
    cwd = info.get("cwd")
    env_vars = dict(info.get("env", {}))
    if custom_env:
        env_vars.update(custom_env)

    # 1. Install to Antigravity CLI (mcp_config.json & settings.json)
    if target in ("all", "agy"):
        server_entry = {
            "command": cmd,
            "args": args
        }
        if cwd:
            server_entry["cwd"] = cwd
        if env_vars:
            server_entry["env"] = env_vars
        save_agy_mcp_server(preset_id, server_entry)
        print(f"\033[32m[OK]\033[0m [MCP SERVER] '{preset_id}' berhasil dipasang ke \033[1mAntigravity CLI\033[0m (~/.gemini/config/mcp_config.json)")

    # 2. Install to OpenCode
    if target in ("all", "opencode"):
        oc_data = load_json(OPENCODE_CONFIG)
        if "$schema" not in oc_data:
            oc_data["$schema"] = "https://opencode.ai/config.json"
        if "mcp" not in oc_data or not isinstance(oc_data["mcp"], dict):
            oc_data["mcp"] = {}
        
        full_command = [cmd] + args
        server_entry = {
            "type": "local",
            "command": full_command,
            "enabled": True
        }
        if env_vars:
            server_entry["environment"] = env_vars
        
        if "servers" in oc_data["mcp"] and isinstance(oc_data["mcp"]["servers"], dict):
            oc_data["mcp"]["servers"][preset_id] = server_entry
        else:
            oc_data["mcp"][preset_id] = server_entry
            
        save_json(OPENCODE_CONFIG, oc_data)
        print(f"\033[32m[OK]\033[0m [MCP SERVER] '{preset_id}' berhasil dipasang ke \033[1mOpenCode\033[0m (~/.config/opencode/opencode.jsonc)")

# ------------------------------------------------------------------------------
# Action: INSTALL CUSTOM MCP SERVER
# ------------------------------------------------------------------------------
def action_install_custom_mcp(mcp_id, target, command, args_str="", env_str=""):
    target = normalize_target(target)
    if not mcp_id or not command:
        print("\033[31m[ERROR]\033[0m ID dan command MCP wajib diisi.")
        return

    args = shlex.split(args_str) if args_str else []
    env_vars = {}
    if env_str:
        for item in env_str.split(","):
            if "=" in item:
                k, v = item.split("=", 1)
                env_vars[k.strip()] = v.strip()

    # 1. Install to Antigravity CLI
    if target in ("all", "agy"):
        server_entry = {
            "command": command,
            "args": args
        }
        if env_vars:
            server_entry["env"] = env_vars
        save_agy_mcp_server(mcp_id, server_entry)
        print(f"\033[32m[OK]\033[0m [MCP SERVER] Custom '{mcp_id}' berhasil dipasang ke \033[1mAntigravity CLI\033[0m (~/.gemini/config/mcp_config.json)")

    # 2. Install to OpenCode
    if target in ("all", "opencode"):
        oc_data = load_json(OPENCODE_CONFIG)
        if "$schema" not in oc_data:
            oc_data["$schema"] = "https://opencode.ai/config.json"
        if "mcp" not in oc_data or not isinstance(oc_data["mcp"], dict):
            oc_data["mcp"] = {}
        
        full_command = [command] + args
        server_entry = {
            "type": "local",
            "command": full_command,
            "enabled": True
        }
        if env_vars:
            server_entry["environment"] = env_vars
        
        if "servers" in oc_data["mcp"] and isinstance(oc_data["mcp"]["servers"], dict):
            oc_data["mcp"]["servers"][mcp_id] = server_entry
        else:
            oc_data["mcp"][mcp_id] = server_entry
            
        save_json(OPENCODE_CONFIG, oc_data)
        print(f"\033[32m[OK]\033[0m [MCP SERVER] Custom '{mcp_id}' berhasil dipasang ke \033[1mOpenCode\033[0m (~/.config/opencode/opencode.jsonc)")

# ------------------------------------------------------------------------------
# Action: INSTALL OPENCODE PLUGIN
# ------------------------------------------------------------------------------
def action_install_plugin(plugin_name):
    src_file = os.path.join(REPO_DIR, "plugins", f"{plugin_name}.ts")
    if not os.path.exists(src_file):
        src_file = os.path.join(REPO_DIR, "plugins", plugin_name)
    
    if not os.path.exists(src_file):
        print(f"\033[31m[ERROR]\033[0m File plugin '{plugin_name}' tidak ditemukan di repositori.")
        return

    dest_file = os.path.join(OPENCODE_PLUGINS_DIR, os.path.basename(src_file))
    shutil.copy2(src_file, dest_file)
    print(f"\033[32m[OK]\033[0m Berkas plugin disalin ke {dest_file}")

    # Register in opencode.jsonc
    oc_data = load_json(OPENCODE_CONFIG)
    if "plugin" not in oc_data:
        oc_data["plugin"] = []
    
    plugin_rel_path = f"./plugins/{os.path.basename(dest_file)}"
    if plugin_rel_path not in oc_data["plugin"] and dest_file not in oc_data["plugin"]:
        oc_data["plugin"].append(plugin_rel_path)
        save_json(OPENCODE_CONFIG, oc_data)
        print(f"\033[32m[OK]\033[0m [PLUGIN] '{os.path.basename(dest_file)}' aktif didaftarkan ke opencode.jsonc")
    else:
        print(f"[INFO] Plugin sudah terdaftar di opencode.jsonc")

# ------------------------------------------------------------------------------
# Action: REMOVE MCP / PLUGIN (TARGET: AGY / OPENCODE / ALL)
# ------------------------------------------------------------------------------
def action_remove(name, target="all"):
    target = normalize_target(target)
    removed_any = False

    # Check if removing MCP from AGY
    if target in ("all", "agy"):
        if remove_agy_mcp_server(name):
            print(f"\033[32m[OK]\033[0m [MCP SERVER] '{name}' dihapus dari \033[1mAntigravity CLI\033[0m")
            removed_any = True

    # Check if removing MCP from OpenCode
    if target in ("all", "opencode"):
        oc_data = load_json(OPENCODE_CONFIG)
        if "mcp" in oc_data and isinstance(oc_data["mcp"], dict):
            if name in oc_data["mcp"]:
                del oc_data["mcp"][name]
                save_json(OPENCODE_CONFIG, oc_data)
                print(f"\033[32m[OK]\033[0m [MCP SERVER] '{name}' dihapus dari \033[1mOpenCode\033[0m")
                removed_any = True
            elif "servers" in oc_data["mcp"] and isinstance(oc_data["mcp"]["servers"], dict) and name in oc_data["mcp"]["servers"]:
                del oc_data["mcp"]["servers"][name]
                save_json(OPENCODE_CONFIG, oc_data)
                print(f"\033[32m[OK]\033[0m [MCP SERVER] '{name}' dihapus dari \033[1mOpenCode\033[0m")
                removed_any = True

    # Check if removing OpenCode Plugin (support both "plugin" and "plugins")
    if target in ("all", "opencode"):
        oc_data = load_json(OPENCODE_CONFIG)
        oc_changed = False
        for key in ("plugin", "plugins"):
            if key in oc_data and isinstance(oc_data[key], list):
                orig_len = len(oc_data[key])
                oc_data[key] = [p for p in oc_data[key] if name not in str(p)]
                if len(oc_data[key]) != orig_len:
                    oc_changed = True
        if oc_changed:
            save_json(OPENCODE_CONFIG, oc_data)
            print(f"\033[32m[OK]\033[0m [PLUGIN] '{name}' dinonaktifkan dari \033[1mOpenCode\033[0m (opencode.jsonc)")
            removed_any = True

    # Check if removing AGY Plugin bundle
    if target in ("all", "agy"):
        agy_pdir = os.path.join(AGY_PLUGINS_DIR, name)
        if os.path.isdir(agy_pdir):
            shutil.rmtree(agy_pdir)
            print(f"\033[32m[OK]\033[0m [AGY PLUGIN] '{name}' dihapus dari \033[1mAntigravity CLI\033[0m ({agy_pdir})")
            removed_any = True

    if not removed_any:
        print(f"\033[33m[WARN]\033[0m '{name}' tidak ditemukan di konfigurasi target '{target}'")

# ------------------------------------------------------------------------------
# Action: TEST MCP COMMAND
# ------------------------------------------------------------------------------
def action_test(name):
    agy_mcp = load_agy_mcp_servers()
    oc_data = load_json(OPENCODE_CONFIG)

    cmd = None
    if name in agy_mcp:
        cmd = agy_mcp[name].get("command")
    elif "mcp" in oc_data:
        m = oc_data["mcp"]
        cfg = None
        if isinstance(m, dict):
            if name in m:
                cfg = m[name]
            elif "servers" in m and isinstance(m["servers"], dict) and name in m["servers"]:
                cfg = m["servers"][name]
        if isinstance(cfg, dict):
            c = cfg.get("command", [])
            cmd = c[0] if isinstance(c, list) and c else c

    if not cmd:
        print(f"\033[33m[WARN]\033[0m Server MCP '{name}' tidak ditemukan di konfigurasi AGY maupun OpenCode.")
        return

    path_loc = shutil.which(cmd)
    if path_loc:
        print(f"\033[32m[PASS]\033[0m Perintah '{cmd}' terdeteksi dan dapat dieksekusi ({path_loc})")
    else:
        print(f"\033[31m[FAIL]\033[0m Perintah '{cmd}' tidak ditemukan di PATH sistem!")

# ------------------------------------------------------------------------------
# Dispatcher
# ------------------------------------------------------------------------------
cmd = sys.argv[1] if len(sys.argv) > 1 else "status"

if cmd in ("status", "list", "ls"):
    action_list()
elif cmd == "install-mcp":
    preset = sys.argv[3] if len(sys.argv) > 3 else "termux-device"
    target = sys.argv[4] if len(sys.argv) > 4 else "all"
    action_install_mcp(preset, target)
elif cmd == "install-custom-mcp":
    cid = sys.argv[3] if len(sys.argv) > 3 else ""
    target = sys.argv[4] if len(sys.argv) > 4 else "all"
    ccmd = sys.argv[5] if len(sys.argv) > 5 else ""
    cargs = sys.argv[6] if len(sys.argv) > 6 else ""
    cenv = sys.argv[7] if len(sys.argv) > 7 else ""
    action_install_custom_mcp(cid, target, ccmd, cargs, cenv)
elif cmd == "install-plugin":
    pname = sys.argv[3] if len(sys.argv) > 3 else "termux-notifier"
    action_install_plugin(pname)
elif cmd in ("remove", "rm", "del"):
    name = sys.argv[3] if len(sys.argv) > 3 else ""
    target = sys.argv[4] if len(sys.argv) > 4 else "all"
    if name:
        action_remove(name, target)
    else:
        print("Gunakan: remove <nama> [target]")
elif cmd == "test":
    name = sys.argv[3] if len(sys.argv) > 3 else ""
    if name:
        action_test(name)
    else:
        print("Gunakan: test <nama>")

EOF
}

# ------------------------------------------------------------------------------
# Target Selection Helpers
# ------------------------------------------------------------------------------
prompt_target() {
    local preset_name="${1:-MCP Server}"
    echo "" >&2
    echo -e "${BOLD}${CYAN}==================================================${RESET}" >&2
    echo -e "${BOLD}🎯 Target Platform untuk '${preset_name}':${RESET}" >&2
    echo -e "${BOLD}${CYAN}==================================================${RESET}" >&2
    echo -e "  ${GREEN}1)${RESET} 🚀 Antigravity CLI (${BOLD}agy${RESET})" >&2
    echo -e "  ${GREEN}2)${RESET} ⚡ OpenCode (${BOLD}opencode${RESET})" >&2
    echo -e "  ${GREEN}3)${RESET} 🌐 Kedua-duanya (${BOLD}AGY & OpenCode${RESET}) ${DIM}[Rekomendasi / Default]${RESET}" >&2
    echo "" >&2
    read -r -p "Pilihan target [1-3, default: 3]: " t_choice
    case "$t_choice" in
        1|agy|AGY|antigravity) echo "agy" ;;
        2|oc|OC|opencode) echo "opencode" ;;
        *) echo "all" ;;
    esac
}

prompt_remove_target() {
    local item_name="${1:-item}"
    echo "" >&2
    echo -e "${BOLD}${YELLOW}==================================================${RESET}" >&2
    echo -e "${BOLD}🎯 Hapus '${item_name}' dari platform mana?${RESET}" >&2
    echo -e "${BOLD}${YELLOW}==================================================${RESET}" >&2
    echo -e "  ${CYAN}1)${RESET} 🚀 Antigravity CLI saja (${BOLD}agy${RESET})" >&2
    echo -e "  ${CYAN}2)${RESET} ⚡ OpenCode saja (${BOLD}opencode${RESET})" >&2
    echo -e "  ${CYAN}3)${RESET} 🌐 Kedua-duanya (${BOLD}all${RESET}) ${DIM}[Default]${RESET}" >&2
    echo "" >&2
    read -r -p "Pilihan target [1-3, default: 3]: " r_choice
    case "$r_choice" in
        1|agy|AGY|antigravity) echo "agy" ;;
        2|oc|OC|opencode) echo "opencode" ;;
        *) echo "all" ;;
    esac
}

install_custom_mcp_interactive() {
    echo ""
    echo -e "${BOLD}${CYAN}--- ➕ Tambah Custom MCP Server ---${RESET}"
    read -r -p "Masukkan ID/Nama unik MCP (contoh: my-mcp): " cust_id
    if [ -z "$cust_id" ]; then
        log_warn "ID MCP tidak boleh kosong."
        return
    fi
    read -r -p "Masukkan perintah eksekusi utama (contoh: npx, python3, node): " cust_cmd
    if [ -z "$cust_cmd" ]; then
        log_warn "Command utama tidak boleh kosong."
        return
    fi
    read -r -p "Masukkan argumen (contoh: -y @modelcontextprotocol/server-xyz, opsional): " cust_args
    read -r -p "Masukkan environment variables (format: KEY=VAL,KEY2=VAL2, opsional): " cust_env
    
    local target_platform
    target_platform="$(prompt_target "$cust_id")"
    log_info "Memasang Custom MCP '$cust_id' ke target: $target_platform..."
    run_python_manager "install-custom-mcp" "$REPO_DIR" "$cust_id" "$target_platform" "$cust_cmd" "$cust_args" "$cust_env"
}

# ------------------------------------------------------------------------------
# Interactive Menu Wizard
# ------------------------------------------------------------------------------
interactive_menu() {
    while true; do
        clear 2>/dev/null || true
        echo -e "${BOLD}${CYAN}=================================================="
        echo "   🧩 Termux AI Tools - Plugin & MCP Installer   "
        echo -e "==================================================${RESET}"

        run_python_manager "status" "$REPO_DIR"
        echo ""
        echo -e "${BOLD}Pilihan Menu:${RESET}"
        echo -e "  ${DIM}--- PASANG MCP SERVERS (PILIH: AGY / OPENCODE / KEDUANYA) ---${RESET}"
        echo -e "  ${GREEN}1)${RESET}  📱 Pasang MCP: Termux Device Bridge (Baterai, Notifikasi, Clipboard)"
        echo -e "  ${GREEN}2)${RESET}  🌐 Pasang MCP: Web Fetcher (Akses URL web & REST API)"
        echo -e "  ${GREEN}3)${RESET}  🗄️  Pasang MCP: SQLite Database Explorer"
        echo -e "  ${GREEN}4)${RESET}  📁 Pasang MCP: Filesystem Manager"
        echo -e "  ${GREEN}5)${RESET}  🧠 Pasang MCP: Memory Knowledge Graph"
        echo -e "  ${GREEN}6)${RESET}  🐙 Pasang MCP: GitHub API Integration"
        echo -e "  ${GREEN}7)${RESET}  📊 Pasang MCP: Code Review Graph (CRG)"
        echo -e "  ${GREEN}17)${RESET} 🕸️  Pasang MCP: Obscura Headless Browser (Native ARM64)"
        echo -e "  ${GREEN}8)${RESET}  ➕ Pasang Custom MCP Server (Bebas: Command / NPX / Python)"
        echo ""
        echo -e "  ${DIM}--- PASANG OPENCODE PLUGINS ---${RESET}"
        echo -e "  ${CYAN}9)${RESET}  🔔 Pasang OpenCode Plugin: Termux Notifier"
        echo -e "  ${CYAN}10)${RESET} ⚡ Pasang OpenCode Plugin: RTK (Token Savings & Rewriter)"
        echo ""
        echo -e "  ${DIM}--- PASANG ANTIGRAVITY (AGY) PLUGINS ---${RESET}"
        echo -e "  ${MAGENTA}14)${RESET} ⚡ Pasang AGY Plugin: agy-fast (Batch Search, Atomic Edits, Checks)"
        echo -e "  ${MAGENTA}15)${RESET} 🧠 Pasang AGY Plugin: agy-global-brain (Project Memory & Code Intel)"
        echo -e "  ${MAGENTA}16)${RESET} 🧩 Pasang Plugin: context-mode (Context Saver untuk AGY & OpenCode)"
        echo ""
        echo -e "  ${DIM}--- PENGUJIAN & PENGELOLAAN ---${RESET}"
        echo -e "  ${YELLOW}11)${RESET} 🧪 Uji Validitas Eksekusi MCP Server"
        echo -e "  ${RED}12)${RESET} 🗑️  Hapus MCP Server / Plugin (Pilih Target)"
        echo -e "  ${CYAN}13)${RESET} 🧠 Kelola AI Agent Skills (skill.sh / aiskill)"
        echo -e "  ${YELLOW}0)${RESET}  🚪 Kembali / Keluar"
        echo ""
        read -r -p "Pilihan Anda [0-17]: " menu_opt

        case "$menu_opt" in
            1)
                t="$(prompt_target "Termux Device Bridge")"
                log_info "Memasang MCP: Termux Device Bridge ke target '$t'..."
                run_python_manager "install-mcp" "$REPO_DIR" "termux-device" "$t"
                echo ""
                read -r -p "Tekan ENTER untuk kembali..." _
                ;;
            2)
                t="$(prompt_target "Web Fetcher")"
                log_info "Memasang MCP: Web Fetcher ke target '$t'..."
                run_python_manager "install-mcp" "$REPO_DIR" "fetch" "$t"
                echo ""
                read -r -p "Tekan ENTER untuk kembali..." _
                ;;
            3)
                t="$(prompt_target "SQLite Explorer")"
                log_info "Memasang MCP: SQLite Explorer ke target '$t'..."
                run_python_manager "install-mcp" "$REPO_DIR" "sqlite" "$t"
                echo ""
                read -r -p "Tekan ENTER untuk kembali..." _
                ;;
            4)
                t="$(prompt_target "Filesystem Manager")"
                log_info "Memasang MCP: Filesystem ke target '$t'..."
                run_python_manager "install-mcp" "$REPO_DIR" "filesystem" "$t"
                echo ""
                read -r -p "Tekan ENTER untuk kembali..." _
                ;;
            5)
                t="$(prompt_target "Memory Graph")"
                log_info "Memasang MCP: Memory Graph ke target '$t'..."
                run_python_manager "install-mcp" "$REPO_DIR" "memory" "$t"
                echo ""
                read -r -p "Tekan ENTER untuk kembali..." _
                ;;
            6)
                echo ""
                read -r -p "Masukkan GitHub Personal Access Token (kosongkan jika nanti): " gh_tok
                t="$(prompt_target "GitHub Integration")"
                log_info "Memasang MCP: GitHub ke target '$t'..."
                run_python_manager "install-mcp" "$REPO_DIR" "github" "$t"
                echo ""
                read -r -p "Tekan ENTER untuk kembali..." _
                ;;
            7)
                t="$(prompt_target "Code Review Graph")"
                log_info "Memasang MCP: Code Review Graph ke target '$t'..."
                run_python_manager "install-mcp" "$REPO_DIR" "code-review-graph" "$t"
                echo ""
                read -r -p "Tekan ENTER untuk kembali..." _
                ;;
            8)
                install_custom_mcp_interactive
                echo ""
                read -r -p "Tekan ENTER untuk kembali..." _
                ;;
            9)
                echo ""
                log_info "Memasang OpenCode Plugin: Termux Notifier..."
                run_python_manager "install-plugin" "$REPO_DIR" "termux-notifier"
                echo ""
                read -r -p "Tekan ENTER untuk kembali..." _
                ;;
            10)
                echo ""
                log_info "Memasang OpenCode Plugin: RTK..."
                run_python_manager "install-plugin" "$REPO_DIR" "rtk"
                echo ""
                read -r -p "Tekan ENTER untuk kembali..." _
                ;;
            11)
                echo ""
                read -r -p "Masukkan nama MCP server yang ingin diuji (contoh: termux-device): " test_name
                if [ -n "$test_name" ]; then
                    echo ""
                    run_python_manager "test" "$REPO_DIR" "$test_name"
                fi
                echo ""
                read -r -p "Tekan ENTER untuk kembali..." _
                ;;
            12)
                echo ""
                read -r -p "Masukkan nama MCP atau plugin yang ingin dihapus: " del_name
                if [ -n "$del_name" ]; then
                    del_target="$(prompt_remove_target "$del_name")"
                    read -r -p "Yakin ingin menghapus '$del_name' dari target '$del_target'? (y/N): " conf_del
                    if [[ "$conf_del" =~ ^[Yy]$ ]]; then
                        echo ""
                        run_python_manager "remove" "$REPO_DIR" "$del_name" "$del_target"
                    fi
                fi
                echo ""
                read -r -p "Tekan ENTER untuk kembali..." _
                ;;
            13)
                echo ""
                if [ -f "$REPO_DIR/skill.sh" ]; then
                    bash "$REPO_DIR/skill.sh"
                elif [ -f "$TOOLS_DIR/skill.sh" ]; then
                    bash "$TOOLS_DIR/skill.sh"
                fi
                ;;
            14)
                echo ""
                install_agy_plugin "agy-fast"
                echo ""
                read -r -p "Tekan ENTER untuk kembali..." _
                ;;
            15)
                echo ""
                install_agy_plugin "agy-global-brain"
                echo ""
                read -r -p "Tekan ENTER untuk kembali..." _
                ;;
            16)
                t="$(prompt_target "context-mode")"
                log_info "Memasang context-mode ke target '$t'..."
                install_context_mode "$t"
                echo ""
                read -r -p "Tekan ENTER untuk kembali..." _
                ;;
            17)
                if ! command -v obscura >/dev/null 2>&1; then
                    log_warn "Biner 'obscura' belum terpasang di sistem."
                    read -r -p "Pasang Obscura Termux sekarang? (Y/n): " inst_obs
                    if [[ ! "$inst_obs" =~ ^[Nn]$ ]] && [ -f "$REPO_DIR/bin/install-obscura.sh" ]; then
                        bash "$REPO_DIR/bin/install-obscura.sh"
                    fi
                fi
                t="$(prompt_target "Obscura Headless Browser")"
                log_info "Memasang MCP: Obscura Headless Browser ke target '$t'..."
                run_python_manager "install-mcp" "$REPO_DIR" "obscura" "$t"
                echo ""
                read -r -p "Tekan ENTER untuk kembali..." _
                ;;
            0)
                echo "Selesai."
                break
                ;;
            *)
                echo -e "${RED}Pilihan tidak valid!${RESET}"
                sleep 1
                ;;
        esac
    done
}

# ------------------------------------------------------------------------------
# Antigravity (AGY) Plugin Installer: agy-fast & agy-global-brain
# ------------------------------------------------------------------------------
install_agy_fast() {
    local dst="$AGY_PLUGINS_DIR/agy-fast"
    local repo_url="${AGY_FAST_REPO:-https://github.com/INK-Q/agy-fast.git}"

    if ! command -v git >/dev/null 2>&1; then
        log_err "Perintah 'git' diperlukan untuk memasang agy-fast."
        return 1
    fi

    if [ -d "$dst/.git" ]; then
        log_info "Memperbarui AGY Plugin 'agy-fast' dari upstream..."
        if git -C "$dst" pull --ff-only >/dev/null 2>&1; then
            log_ok "AGY Plugin 'agy-fast' berhasil diperbarui."
        else
            log_warn "Gagal pull update agy-fast (offline/konflik); mempertahankan versi terpasang."
        fi
    elif [ -f "$dst/plugin.json" ]; then
        log_ok "AGY Plugin 'agy-fast' sudah terpasang di $dst."
    else
        log_info "Mengkloning AGY Plugin 'agy-fast' dari $repo_url..."
        if ! git clone --depth 1 "$repo_url" "$dst"; then
            log_err "Gagal mengkloning agy-fast dari $repo_url."
            return 1
        fi
        log_ok "AGY Plugin 'agy-fast' berhasil dipasang ke $dst."
    fi

    # Pastikan Termux local override rule tersedia agar memakai run_checks & timeout aman
    local local_rule="$dst/rules/AGENTS.local.md"
    if [ ! -f "$local_rule" ]; then
        mkdir -p "$dst/rules"
        cat > "$local_rule" << 'RULE_EOF'
---
trigger: always_on
---

# agy-fast Local Termux Overrides

1. **Prioritaskan `read_file` untuk rentang yang sudah diketahui**: Gunakan `read_file(StartLine, EndLine)` paralel untuk file/baris yang sudah diketahui. Gunakan `read_slices` hanya untuk pembacaan multi-range lintas banyak file kecil atau saat digabung dengan `outlines`.
2. **Gunakan `run_checks` untuk eksekusi command di Termux**: Hindari built-in `run_command` di lingkungan ini karena kegagalan `fork/exec .../agy.real: invalid argument`.
3. **Pencarian bertahap pada `batch_search`**: Mulai scan luas dengan `outputMode: "count"` atau `"files_with_matches"` sebelum `content` agar output tetap ringkas dan tidak memicu spill `>8.8 KB`.
4. **Aturan Timeout Aman**: Batas `timeoutSec` aman untuk `run_checks` / `apply_edits(verify)`: `<=45s`.
RULE_EOF
        log_ok "Termux override rule dipasang di $local_rule."
    fi
}

install_agy_global_brain() {
    local src="$REPO_DIR/plugins/agy-global-brain"
    local dst="$AGY_PLUGINS_DIR/agy-global-brain"

    if [ ! -d "$src" ]; then
        log_err "Bundle plugin 'agy-global-brain' tidak ditemukan di $src."
        return 1
    fi

    log_info "Memasang AGY Plugin 'agy-global-brain' ke $dst..."
    mkdir -p "$dst"
    cp -r "$src/"* "$dst/"
    find "$dst" -name "__pycache__" -type d -exec rm -rf {} + 2>/dev/null || true
    chmod +x "$dst"/hooks/*.sh 2>/dev/null || true

    local py_bin
    py_bin="$(command -v python3 || echo "$PREFIX/bin/python3")"
    python3 - "$dst/mcp_config.json" "$py_bin" "$dst/brain_core/mcp_server.py" << 'PY_MCP_EOF'
import json, sys
cfg_path, py_bin, srv_path = sys.argv[1], sys.argv[2], sys.argv[3]
data = {
    "mcpServers": {
        "project-brain": {
            "command": py_bin,
            "args": [srv_path]
        }
    }
}
with open(cfg_path, "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
PY_MCP_EOF
    log_ok "AGY Plugin 'agy-global-brain' berhasil dipasang ke $dst."
}

install_agy_plugin() {
    case "$1" in
        agy-fast)
            install_agy_fast
            ;;
        agy-global-brain|project-brain)
            install_agy_global_brain
            ;;
        agy-plugins|agy-defaults)
            install_agy_fast
            install_agy_global_brain
            ;;
        context-mode)
            install_context_mode "${2:-all}"
            ;;
        *)
            log_err "AGY plugin tidak dikenal: $1"
            return 1
            ;;
    esac
}

install_context_mode() {
    local target="${1:-all}"
    local pkg_dir="${CONTEXT_MODE_PKG_DIR:-}"

    if ! command -v node >/dev/null 2>&1; then
        log_err "Node.js (>=24.15.0) diperlukan untuk memasang context-mode."
        return 1
    fi

    if [ -z "$pkg_dir" ]; then
        if ! command -v npm >/dev/null 2>&1; then
            log_err "npm diperlukan untuk memasang context-mode."
            return 1
        fi
        local npm_root
        npm_root="$(npm root -g 2>/dev/null || true)"
        if [ -n "$npm_root" ] && [ -d "$npm_root/context-mode" ]; then
            pkg_dir="$npm_root/context-mode"
        else
            log_info "Menginstal paket npm global 'context-mode'..."
            if ! npm install -g context-mode; then
                log_err "Gagal menginstal context-mode via npm."
                return 1
            fi
            pkg_dir="$(npm root -g)/context-mode"
        fi
    fi

    if [ -f "$pkg_dir/cli.mjs" ] && command -v termux-fix-shebang >/dev/null 2>&1; then
        termux-fix-shebang "$pkg_dir/cli.mjs" >/dev/null 2>&1 || true
    fi

    # 1. Pasang ke Antigravity CLI (agy)
    if [ "$target" = "all" ] || [ "$target" = "agy" ]; then
        local dst="$AGY_PLUGINS_DIR/context-mode"
        if command -v agy >/dev/null 2>&1 && [ -z "${CONTEXT_MODE_PKG_DIR:-}" ]; then
            log_info "Memasang plugin 'context-mode' ke Antigravity CLI..."
            agy plugin install "$pkg_dir" || {
                log_warn "agy plugin install gagal; menyalin bundle secara manual ke $dst..."
                mkdir -p "$dst"
                cp -r "$pkg_dir/"* "$dst/"
            }
        else
            mkdir -p "$dst"
            cp -r "$pkg_dir/"* "$dst/"
        fi

        # Pastikan plugin.json, mcp_config.json, dan hooks.json valid untuk AGY
        local node_bin
        node_bin="$(command -v node || echo "node")"
        python3 - "$dst" "$node_bin" "$pkg_dir" << 'PY_CTX_AGY'
import json, os, sys
dst, node_bin, pkg_dir = sys.argv[1], sys.argv[2], sys.argv[3]

p_path = os.path.join(dst, "plugin.json")
if not os.path.exists(p_path):
    ver = "2.2.24"
    pkg_json = os.path.join(pkg_dir, "package.json")
    if os.path.exists(pkg_json):
        try:
            with open(pkg_json) as f:
                ver = json.load(f).get("version", ver)
        except Exception:
            pass
    with open(p_path, "w") as f:
        json.dump({
            "name": "context-mode",
            "version": ver,
            "description": "Context window saver: sandboxed code execution, FTS5 search, session continuity."
        }, f, indent=2)
        f.write("\n")

m_path = os.path.join(dst, "mcp_config.json")
with open(m_path, "w") as f:
    json.dump({
        "mcpServers": {
            "context-mode": {
                "command": node_bin,
                "args": [os.path.join(dst, "server.mjs"), "--agent", "gemini"]
            }
        }
    }, f, indent=2)
    f.write("\n")

hook_cmd = f'{node_bin} "{os.path.join(dst, "hook.mjs")}" --agent claude-code'
h_path = os.path.join(dst, "hooks.json")
with open(h_path, "w") as f:
    json.dump({
        "context-mode": {
            "SessionStart": [
                {"type": "command", "command": hook_cmd, "timeout": 5}
            ],
            "PreToolUse": [
                {
                    "matcher": "^(run_command|read_file|grep_search|read_url_content|write_file|edit_file|notebook_edit|mcp__.*ctx_.*)$",
                    "hooks": [{"type": "command", "command": hook_cmd, "timeout": 5}]
                }
            ],
            "PostToolUse": [
                {
                    "matcher": "^(run_command|read_file|grep_search|read_url_content|write_file|edit_file|notebook_edit|mcp__.*)$",
                    "hooks": [{"type": "command", "command": hook_cmd, "timeout": 5}]
                }
            ]
        }
    }, f, indent=2)
    f.write("\n")
PY_CTX_AGY
        log_ok "[PLUGIN] 'context-mode' berhasil dipasang ke Antigravity CLI ($dst)."
    fi

    # 2. Pasang ke OpenCode
    if [ "$target" = "all" ] || [ "$target" = "opencode" ]; then
        if command -v opencode-v2 >/dev/null 2>&1 && [ -z "${CONTEXT_MODE_PKG_DIR:-}" ]; then
            log_info "Memasang plugin 'context-mode' ke OpenCode v2..."
            opencode-v2 plugin add context-mode || log_warn "Gagal lewat opencode-v2 CLI; memperbarui opencode.jsonc langsung."
        fi

        # Pastikan terdaftar di ~/.config/opencode/opencode.jsonc ("plugins" untuk v2)
        python3 - "$OPENCODE_CONFIG" << 'PY_CTX_OC'
import json, os, sys
cfg_path = sys.argv[1]
os.makedirs(os.path.dirname(cfg_path), exist_ok=True)
data = {}
if os.path.exists(cfg_path):
    try:
        with open(cfg_path, "r", encoding="utf-8") as f:
            raw = f.read().strip()
            if raw:
                data = json.loads(raw)
    except Exception:
        data = {}
if "$schema" not in data:
    data["$schema"] = "https://opencode.ai/config.json"
plugins = data.get("plugins")
if not isinstance(plugins, list):
    plugins = []
if "context-mode" not in plugins:
    plugins.append("context-mode")
data["plugins"] = plugins
with open(cfg_path, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
PY_CTX_OC
        log_ok "[PLUGIN] 'context-mode' berhasil dipasang ke OpenCode ($OPENCODE_CONFIG)."
    fi
}

# ------------------------------------------------------------------------------
# Dispatcher
# ------------------------------------------------------------------------------
case "$1" in
    status|list|ls)
        run_python_manager "status" "$REPO_DIR"
        ;;
    install|add)
        shift
        preset="${1:-termux-device}"
        target="${2:-}"
        if [ "$preset" = "notifier" ] || [ "$preset" = "termux-notifier" ]; then
            run_python_manager "install-plugin" "$REPO_DIR" "termux-notifier"
        elif [ "$preset" = "rtk" ]; then
            run_python_manager "install-plugin" "$REPO_DIR" "rtk"
        elif [ "$preset" = "context-mode" ]; then
            if [ -z "$target" ]; then
                if [ -t 0 ]; then
                    target="$(prompt_target "context-mode")"
                else
                    target="all"
                fi
            fi
            install_context_mode "$target"
        elif [ "$preset" = "agy-fast" ] || [ "$preset" = "agy-global-brain" ] || [ "$preset" = "project-brain" ] || [ "$preset" = "agy-plugins" ] || [ "$preset" = "agy-defaults" ]; then
            install_agy_plugin "$preset"
        else
            if [ -z "$target" ]; then
                if [ -t 0 ]; then
                    target="$(prompt_target "$preset")"
                else
                    target="all"
                fi
            fi
            run_python_manager "install-mcp" "$REPO_DIR" "$preset" "$target"
        fi
        ;;
    add-custom)
        shift
        cid="$1"
        target="${2:-all}"
        ccmd="$3"
        cargs="$4"
        cenv="$5"
        if [ -z "$cid" ] || [ -z "$ccmd" ]; then
            echo "Gunakan: plugin.sh add-custom <id> <target:agy|oc|all> <command> [args] [env]"
            exit 1
        fi
        run_python_manager "install-custom-mcp" "$REPO_DIR" "$cid" "$target" "$ccmd" "$cargs" "$cenv"
        ;;
    remove|rm|del)
        shift
        name="$1"
        target="${2:-}"
        if [ -n "$name" ]; then
            if [ -z "$target" ]; then
                if [ -t 0 ]; then
                    target="$(prompt_remove_target "$name")"
                else
                    target="all"
                fi
            fi
            run_python_manager "remove" "$REPO_DIR" "$name" "$target"
        else
            echo "Gunakan: plugin.sh remove <nama> [all|oc|agy]"
            exit 1
        fi
        ;;
    test)
        shift
        name="$1"
        if [ -n "$name" ]; then
            run_python_manager "test" "$REPO_DIR" "$name"
        else
            echo "Gunakan: plugin.sh test <nama>"
            exit 1
        fi
        ;;
    help|--help|-h)
        echo -e "${BOLD}${CYAN}Termux AI Tools - Plugin & MCP Installer Usage:${RESET}"
        echo "  plugin.sh                          Buka menu interaktif TUI"
        echo "  plugin.sh status                   Tampilkan status terperinci MCP vs Plugins"
        echo "  plugin.sh install <preset> [target]Pasang preset MCP / plugin (agy-fast, agy-global-brain, context-mode)"
        echo "  plugin.sh add-custom <id> <target> <command> [args] [env]"
        echo "                                     Pasang custom MCP server ke target"
        echo "  plugin.sh remove <nama> [target]   Hapus MCP server atau plugin (target: agy, opencode, all)"
        echo "  plugin.sh test <nama>              Uji apakah command/binary MCP server tersedia di sistem"
        exit 0
        ;;
    *)
        interactive_menu
        ;;
esac