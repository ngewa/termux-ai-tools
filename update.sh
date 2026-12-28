#!/data/data/com.termux/files/usr/bin/bash
set -e

# ==============================================================================
# AI Tools Updater for Termux (OpenCode & Antigravity CLI)
# Real-time GitHub Upstream Releases Checker & Interactive Version Selector
# ==============================================================================

REPO_RAW_URL="https://raw.githubusercontent.com/ngewa/termux-ai-tools/main"
SCRIPT_DIR=""
IS_PIPED=true
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || echo "")"
    IS_PIPED=false
fi
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
CACHE_DIR="${HOME:-/data/data/com.termux/files/home}/.cache/termux-ai"
CACHE_TTL=300

prompt_read() {
    local prompt_text="$1"
    local var_name="$2"
    if [ -t 0 ]; then
        read -r -p "$prompt_text" "$var_name" || true
    elif [ "$IS_PIPED" = "true" ] && ( : </dev/tty ) 2>/dev/null; then
        read -r -p "$prompt_text" "$var_name" </dev/tty || true
    else
        read -r -p "$prompt_text" "$var_name" || true
    fi
}

run_bin_script() {
    local script_rel="$1"
    shift
    local target=""
    if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/$script_rel" ]; then
        target="$SCRIPT_DIR/$script_rel"
    elif [ -f "${HOME:-/data/data/com.termux/files/home}/termux-ai-tools/$script_rel" ]; then
        target="${HOME:-/data/data/com.termux/files/home}/termux-ai-tools/$script_rel"
    else
        target="${TMPDIR:-$PREFIX/tmp}/termux-ai-$(basename "$script_rel")"
        curl -fsSL "$REPO_RAW_URL/$script_rel" -o "$target"
        chmod +x "$target"
    fi
    if [ "$IS_PIPED" = "true" ] && [ ! -t 0 ] && ( : </dev/tty ) 2>/dev/null; then
        bash "$target" "$@" </dev/tty
    else
        bash "$target" "$@"
    fi
}

GREEN="\033[32m"
YELLOW="\033[33m"
CYAN="\033[36m"
RED="\033[31m"
BOLD="\033[1m"
RESET="\033[0m"

log_info() { echo -e "${CYAN}[INFO]${RESET} $1"; }
log_ok() { echo -e "${GREEN}[OK]${RESET} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${RESET} $1"; }
log_err() { echo -e "${RED}[ERROR]${RESET} $1"; }

mkdir -p "$CACHE_DIR"

# Helper to get cached data or fetch from GitHub
fetch_release_data() {
    local cache_file="$1"
    local url="$2"
    local force_refresh="$3"
    local now
    now=$(date +%s)
    local mtime=0
    if [ -f "$cache_file" ]; then
        mtime=$(stat -c %Y "$cache_file" 2>/dev/null || echo 0)
    fi

    if [ "$force_refresh" != "true" ] && [ -s "$cache_file" ] && [ $((now - mtime)) -lt $CACHE_TTL ]; then
        cat "$cache_file"
        return 0
    fi

    local data
    data=$(curl -sL --max-time 10 "$url" 2>/dev/null || echo "")
    if [ -n "$data" ] && echo "$data" | grep -q '"tag_name"'; then
        echo "$data" > "$cache_file"
        echo "$data"
    elif [ -s "$cache_file" ]; then
        cat "$cache_file"
    else
        echo ""
    fi
}

FORCE_REFRESH=false
if [ "${1:-}" = "--refresh" ] || [ "${2:-}" = "--refresh" ]; then
    FORCE_REFRESH=true
fi

echo -e "\n${BOLD}${CYAN}=== Memeriksa Update AI Tools di Termux (Live GitHub) ===${RESET}\n"

# 1. Fetch releases live from GitHub anomalyco/opencode
log_info "Mengambil data rilis resmi OpenCode dari GitHub (anomalyco/opencode)..."
OPENCODE_RELEASES_JSON=$(fetch_release_data "$CACHE_DIR/opencode_releases.json" "https://api.github.com/repos/anomalyco/opencode/releases?per_page=30" "$FORCE_REFRESH")

# Parse OpenCode v2 versions (clean, filtering out non-v2 like process-daemon)
OPENCODE2_LIST=()
if [ -n "$OPENCODE_RELEASES_JSON" ]; then
    mapfile -t OPENCODE2_LIST < <(echo "$OPENCODE_RELEASES_JSON" | grep '"tag_name":' | sed -E 's/.*"tag_name": *"([^"]+)".*/\1/' | grep -E '^v?2\.[0-9]+' | head -n 6)
fi
if [ ${#OPENCODE2_LIST[@]} -eq 0 ]; then
    OPENCODE2_LIST=("v2.2.2" "v2.2.1" "v2.2.0")
fi
OPENCODE2_LATEST="${OPENCODE2_LIST[0]#v}"

# Parse OpenCode v1 versions (clean, filtering out non-v1 like process-daemon)
OPENCODE1_LIST=()
if [ -n "$OPENCODE_RELEASES_JSON" ]; then
    mapfile -t OPENCODE1_LIST < <(echo "$OPENCODE_RELEASES_JSON" | grep '"tag_name":' | sed -E 's/.*"tag_name": *"([^"]+)".*/\1/' | grep -E '^v?1\.[0-9]+' | head -n 6)
fi
if [ ${#OPENCODE1_LIST[@]} -eq 0 ]; then
    OPENCODE1_LIST=("v1.19.5" "v1.19.4" "v1.19.3" "v1.19.2")
fi
OPENCODE_LATEST="${OPENCODE1_LIST[0]#v}"

# 2. Fetch releases live from GitHub google-antigravity/antigravity-cli
log_info "Mengambil data rilis resmi Antigravity CLI dari GitHub (google-antigravity/antigravity-cli)..."
AGY_RELEASES_JSON=$(fetch_release_data "$CACHE_DIR/agy_releases.json" "https://api.github.com/repos/google-antigravity/antigravity-cli/releases?per_page=30" "$FORCE_REFRESH")

AGY_LIST=()
if [ -n "$AGY_RELEASES_JSON" ]; then
    mapfile -t AGY_LIST < <(echo "$AGY_RELEASES_JSON" | grep '"tag_name":' | sed -E 's/.*"tag_name": *"([^"]+)".*/\1/' | grep -E '^[v0-9]' | head -n 6)
fi
if [ ${#AGY_LIST[@]} -eq 0 ]; then
    AGY_LIST=("1.5.12" "1.4.10" "1.3.5")
fi
AGY_LATEST="${AGY_LIST[0]#v}"

# Ensure v1.3.5 is included in AGY list because it's the tested stable version for Termux ARM64 memory layout
HAS_135=false
for v in "${AGY_LIST[@]}"; do
    if [ "${v#v}" = "1.3.5" ]; then
        HAS_135=true
        break
    fi
done
if [ "$HAS_135" = false ]; then
    AGY_LIST+=("1.3.5")
fi

# 2b. Fetch releases live from GitHub ngewa/obscura-termux
log_info "Mengambil data rilis Obscura Termux dari GitHub (ngewa/obscura-termux)..."
OBSCURA_RELEASES_JSON=$(fetch_release_data "$CACHE_DIR/obscura_releases.json" "https://api.github.com/repos/ngewa/obscura-termux/releases?per_page=15" "$FORCE_REFRESH")

OBSCURA_LIST=()
if [ -n "$OBSCURA_RELEASES_JSON" ]; then
    mapfile -t OBSCURA_LIST < <(echo "$OBSCURA_RELEASES_JSON" | grep '"tag_name":' | sed -E 's/.*"tag_name": *"([^"]+)".*/\1/' | grep -E '^v?[0-9]+\.[0-9]+' | head -n 6)
fi
if [ ${#OBSCURA_LIST[@]} -eq 0 ]; then
    OBSCURA_LIST=("v0.2.6")
fi
OBSCURA_LATEST="${OBSCURA_LIST[0]#v}"

# 2c. Fetch releases live from GitHub earendil-works/pi
log_info "Mengambil data rilis Pi Coding Agent dari GitHub (earendil-works/pi)..."
PI_RELEASES_JSON=$(fetch_release_data "$CACHE_DIR/pi_releases.json" "https://api.github.com/repos/earendil-works/pi/releases?per_page=15" "$FORCE_REFRESH")

PI_LIST=()
if [ -n "$PI_RELEASES_JSON" ]; then
    mapfile -t PI_LIST < <(echo "$PI_RELEASES_JSON" | grep '"tag_name":' | sed -E 's/.*"tag_name": *"([^"]+)".*/\1/' | grep -E '^v?[0-9]+\.[0-9]+' | head -n 6)
fi
if [ ${#PI_LIST[@]} -eq 0 ]; then
    PI_LIST=("v1.12.0")
fi
PI_LATEST="${PI_LIST[0]#v}"

# 3. Detect installed versions
OPENCODE_INSTALLED="Tidak terpasang"
if [ -f "$PREFIX/bin/opencode" ]; then
    RAW_V1=$("$PREFIX/bin/opencode" --version 2>/dev/null || echo "Unknown")
    OPENCODE_INSTALLED=$(echo "$RAW_V1" | sed -E 's/.*([0-9]+\.[0-9]+\.[0-9]+).*/\1/')
fi

OPENCODE2_INSTALLED="Tidak terpasang"
if [ -f "$PREFIX/bin/opencode-v2" ]; then
    RAW_V2=$("$PREFIX/bin/opencode-v2" --version 2>/dev/null || echo "Unknown")
    OPENCODE2_INSTALLED=$(echo "$RAW_V2" | sed -E 's/.*([0-9]+\.[0-9]+\.[0-9]+).*/\1/')
fi

AGY_INSTALLED="Tidak terpasang"
if [ -f "$PREFIX/bin/agy" ] || [ -f "$PREFIX/share/antigravity-cli/agy.real" ]; then
    RAW_AGY=$("$PREFIX/bin/agy" --version 2>/dev/null || echo "")
    if [ -z "$RAW_AGY" ] && [ -x "$PREFIX/share/antigravity-cli/patch-agy.sh" ]; then
        bash "$PREFIX/share/antigravity-cli/patch-agy.sh" "$PREFIX/share/antigravity-cli/agy.real" >/dev/null 2>&1 || true
        RAW_AGY=$("$PREFIX/bin/agy" --version 2>/dev/null || echo "")
    fi
    if [ -n "$RAW_AGY" ]; then
        AGY_INSTALLED=$(echo "$RAW_AGY" | sed -E 's/.*([0-9]+\.[0-9]+\.[0-9]+).*/\1/')
    else
        AGY_INSTALLED="Unknown"
    fi
fi

OBSCURA_INSTALLED="Tidak terpasang"
if [ -x "$PREFIX/bin/obscura" ]; then
    if [ -f "$PREFIX/share/obscura-termux/VERSION" ]; then
        OBSCURA_INSTALLED=$(sed -E 's/^v//' "$PREFIX/share/obscura-termux/VERSION" 2>/dev/null || echo "Unknown")
    else
        RAW_OBS=$("$PREFIX/bin/obscura" --version 2>/dev/null || echo "Unknown")
        OBSCURA_INSTALLED=$(echo "$RAW_OBS" | sed -E 's/.*([0-9]+\.[0-9]+\.[0-9]+).*/\1/')
    fi
fi

PI_INSTALLED="Tidak terpasang"
if [ -x "$PREFIX/bin/pi" ]; then
    if [ -f "$PREFIX/lib/node_modules/@earendil-works/pi-coding-agent/package.json" ]; then
        PI_INSTALLED=$(sed -nE 's/^[[:space:]]*"version":[[:space:]]*"([^"]+)".*/\1/p' "$PREFIX/lib/node_modules/@earendil-works/pi-coding-agent/package.json" | head -n1 || echo "Unknown")
    elif [ -f "$PREFIX/share/pi-coding-agent/VERSION" ]; then
        PI_INSTALLED=$(sed -E 's/^v//' "$PREFIX/share/pi-coding-agent/VERSION" 2>/dev/null || echo "Unknown")
    else
        RAW_PI=$("$PREFIX/bin/pi" --version 2>/dev/null || echo "Unknown")
        PI_INSTALLED=$(echo "$RAW_PI" | sed -E 's/.*([0-9]+\.[0-9]+\.[0-9]+).*/\1/')
    fi
fi

# 4. Display recent upstream release tags from GitHub (Neat, clean, categorized with [latest] markers)
echo -e "\n${BOLD}${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
echo -e "${BOLD}${CYAN}  🌐 Rilis Terbaru di GitHub Upstream${RESET}"
echo -e "${BOLD}${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"

echo -e "\n${BOLD}${GREEN}📦 OpenCode v2${RESET} ${CYAN}(github.com/anomalyco/opencode)${RESET}:"
for i in "${!OPENCODE2_LIST[@]}"; do
    ver="${OPENCODE2_LIST[$i]}"
    extra=""
    if [ "$i" -eq 0 ]; then
        extra="  ${GREEN}${BOLD}[latest ⭐]${RESET}"
    fi
    if [ "${ver#v}" = "${OPENCODE2_INSTALLED#v}" ]; then
        extra="${extra}  ${CYAN}[aktif ✔️]${RESET}"
    fi
    echo -e "   • ${BOLD}${CYAN}${ver}${RESET}${extra}"
done

echo -e "\n${BOLD}${GREEN}📦 OpenCode v1${RESET} ${CYAN}(github.com/anomalyco/opencode)${RESET}:"
for i in "${!OPENCODE1_LIST[@]}"; do
    ver="${OPENCODE1_LIST[$i]}"
    extra=""
    if [ "$i" -eq 0 ]; then
        extra="  ${GREEN}${BOLD}[latest ⭐]${RESET}"
    fi
    if [ "${ver#v}" = "${OPENCODE_INSTALLED#v}" ]; then
        extra="${extra}  ${CYAN}[aktif ✔️]${RESET}"
    fi
    echo -e "   • ${BOLD}${CYAN}${ver}${RESET}${extra}"
done

echo -e "\n${BOLD}${GREEN}🚀 Antigravity CLI (AGY)${RESET} ${CYAN}(github.com/google-antigravity/antigravity-cli)${RESET}:"
for i in "${!AGY_LIST[@]}"; do
    ver="${AGY_LIST[$i]}"
    extra=""
    if [ "$i" -eq 0 ]; then
        extra="  ${GREEN}${BOLD}[latest ⭐]${RESET}"
    fi
    if [ "${ver#v}" = "1.3.5" ]; then
        extra="${extra}  ${YELLOW}[Stabil Android/Termux 🛡️]${RESET}"
    fi
    if [ "${ver#v}" = "${AGY_INSTALLED#v}" ]; then
        extra="${extra}  ${CYAN}[aktif ✔️]${RESET}"
    fi
    echo -e "   • ${BOLD}${CYAN}${ver}${RESET}${extra}"
done

echo -e "\n${BOLD}${GREEN}🕸️  Obscura Browser${RESET} ${CYAN}(github.com/ngewa/obscura-termux)${RESET}:"
for i in "${!OBSCURA_LIST[@]}"; do
    ver="${OBSCURA_LIST[$i]}"
    extra=""
    if [ "$i" -eq 0 ]; then
        extra="  ${GREEN}${BOLD}[latest ⭐]${RESET}"
    fi
    if [ "${ver#v}" = "${OBSCURA_INSTALLED#v}" ]; then
        extra="${extra}  ${CYAN}[aktif ✔️]${RESET}"
    fi
    echo -e "   • ${BOLD}${CYAN}${ver}${RESET}${extra}"
done

echo -e "\n${BOLD}${GREEN}🥧 Pi Coding Agent${RESET} ${CYAN}(github.com/earendil-works/pi)${RESET}:"
for i in "${!PI_LIST[@]}"; do
    ver="${PI_LIST[$i]}"
    extra=""
    if [ "$i" -eq 0 ]; then
        extra="  ${GREEN}${BOLD}[latest ⭐]${RESET}"
    fi
    if [ "${ver#v}" = "${PI_INSTALLED#v}" ]; then
        extra="${extra}  ${CYAN}[aktif ✔️]${RESET}"
    fi
    echo -e "   • ${BOLD}${CYAN}${ver}${RESET}${extra}"
done
echo -e "${BOLD}${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"

# 5. Status Summary Table
echo -e "\n${BOLD}Ringkasan Status di Termux Anda:${RESET}"
printf "%-18s | %-16s | %-16s | %-10s\n" "Software" "Terpasang" "Upstream (Last)" "Status"
echo "----------------------------------------------------------------------"

# OpenCode v1 status
if [ "$OPENCODE_INSTALLED" = "$OPENCODE_LATEST" ]; then
    OPENCODE_STATUS="${GREEN}Up-to-date${RESET}"
elif [ "$OPENCODE_INSTALLED" = "Tidak terpasang" ]; then
    OPENCODE_STATUS="${YELLOW}Belum ada${RESET}"
else
    OPENCODE_STATUS="${RED}Ada update! (${OPENCODE_LATEST})${RESET}"
fi
printf "%-18s | %-16s | %-16s | %-10b\n" "OpenCode v1" "$OPENCODE_INSTALLED" "$OPENCODE_LATEST" "$OPENCODE_STATUS"

# OpenCode v2 status
if [ "$OPENCODE2_INSTALLED" = "$OPENCODE2_LATEST" ]; then
    OPENCODE2_STATUS="${GREEN}Up-to-date${RESET}"
elif [ "$OPENCODE2_INSTALLED" = "Tidak terpasang" ]; then
    OPENCODE2_STATUS="${YELLOW}Belum ada${RESET}"
else
    OPENCODE2_STATUS="${RED}Ada update! (${OPENCODE2_LATEST})${RESET}"
fi
printf "%-18s | %-16s | %-16s | %-10b\n" "OpenCode v2" "$OPENCODE2_INSTALLED" "$OPENCODE2_LATEST" "$OPENCODE2_STATUS"

# AGY status
if [ "$AGY_INSTALLED" = "1.3.5" ]; then
    AGY_STATUS="${GREEN}Stabil (1.3.5)${RESET}"
elif [ "$AGY_INSTALLED" = "$AGY_LATEST" ]; then
    AGY_STATUS="${GREEN}Up-to-date (${AGY_LATEST})${RESET}"
elif [ "$AGY_INSTALLED" = "Tidak terpasang" ]; then
    AGY_STATUS="${YELLOW}Belum ada${RESET}"
else
    AGY_STATUS="${YELLOW}Versi: ${AGY_INSTALLED}${RESET}"
fi
printf "%-18s | %-16s | %-16s | %-10b\n" "Antigravity CLI" "$AGY_INSTALLED" "$AGY_LATEST" "$AGY_STATUS"

# Obscura status
if [ "$OBSCURA_INSTALLED" = "$OBSCURA_LATEST" ]; then
    OBSCURA_STATUS="${GREEN}Up-to-date${RESET}"
elif [ "$OBSCURA_INSTALLED" = "Tidak terpasang" ]; then
    OBSCURA_STATUS="${YELLOW}Belum ada${RESET}"
else
    OBSCURA_STATUS="${YELLOW}Terpasang (${OBSCURA_INSTALLED})${RESET}"
fi
printf "%-18s | %-16s | %-16s | %-10b\n" "Obscura Browser" "$OBSCURA_INSTALLED" "$OBSCURA_LATEST" "$OBSCURA_STATUS"

# Pi Coding Agent status
if [ "$PI_INSTALLED" = "$PI_LATEST" ]; then
    PI_STATUS="${GREEN}Up-to-date${RESET}"
elif [ "$PI_INSTALLED" = "Tidak terpasang" ]; then
    PI_STATUS="${YELLOW}Belum ada${RESET}"
else
    PI_STATUS="${YELLOW}Terpasang (${PI_INSTALLED})${RESET}"
fi
printf "%-18s | %-16s | %-16s | %-10b\n" "Pi Coding Agent" "$PI_INSTALLED" "$PI_LATEST" "$PI_STATUS"
echo "----------------------------------------------------------------------"
echo -e "${YELLOW}Catatan AGY:${RESET} Versi 1.3.5 adalah build teruji paling stabil & kompatibel dengan patch memori Termux."
echo ""

# Helper function: Interactive version selection
SELECTED_VERSION=""
choose_version() {
    local tool_name="$1"
    local current_installed="$2"
    shift 2
    local versions=("$@")

    echo -e "\n${BOLD}${CYAN}=== Pilih / Ganti Versi ${tool_name} ===${RESET}"
    if [ -n "$current_installed" ] && [ "$current_installed" != "Tidak terpasang" ]; then
        echo -e "Versi terpasang saat ini: ${GREEN}${BOLD}${current_installed}${RESET}"
    fi

    local count=1
    for ver in "${versions[@]}"; do
        local badge=""
        local clean_v="${ver#v}"
        if [ $count -eq 1 ]; then
            badge="${GREEN}${BOLD}[latest ⭐]${RESET}"
        fi
        if [ "$clean_v" = "1.3.5" ]; then
            badge="${badge} ${YELLOW}[Stabil Termux 🛡️]${RESET}"
        fi
        if [ -n "$current_installed" ] && [ "$clean_v" = "${current_installed#v}" ]; then
            badge="${badge} ${CYAN}${BOLD}[aktif ✔️]${RESET}"
        fi
        printf "  ${BOLD}%2d)${RESET} %-12s %b\n" "$count" "$ver" "$badge"
        ((count++))
    done
    printf "  ${YELLOW}%2s)${RESET} Ketik versi kustom bebas (misal: 2.2.0)\n" "c"
    printf "  ${RED}%2s)${RESET} Batal / Kembali ke menu\n" "0"
    echo ""

    local choice=""
    prompt_read "Pilihan versi [1-$((count-1)), atau ketik versi langsung, default: 1 (${versions[0]})]: " choice
    choice="${choice:-1}"

    if [ "$choice" = "0" ] || [ "$choice" = "batal" ] || [ "$choice" = "q" ]; then
        echo -e "${YELLOW}Peralihan versi dibatalkan.${RESET}"
        SELECTED_VERSION=""
        return 1
    elif [ "$choice" = "c" ] || [ "$choice" = "C" ] || [ "$choice" = "m" ] || [ "$choice" = "M" ]; then
        local manual_v=""
        prompt_read "Masukkan versi kustom target (contoh: 2.2.0): " manual_v
        SELECTED_VERSION="${manual_v#v}"
        if [ -z "$SELECTED_VERSION" ]; then
            echo -e "${RED}Versi tidak boleh kosong.${RESET}"
            return 1
        fi
        return 0
    elif [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -lt "$count" ]; then
        local idx=$((choice - 1))
        local picked="${versions[$idx]}"
        SELECTED_VERSION="${picked#v}"
        return 0
    elif [[ "$choice" =~ ^v?[0-9]+\.[0-9]+ ]]; then
        # User entered version directly like 2.2.1 or v1.19.4
        SELECTED_VERSION="${choice#v}"
        return 0
    else
        echo -e "${RED}Pilihan tidak valid!${RESET}"
        return 1
    fi
}

# Helper function: Standalone custom version switcher
custom_switcher() {
    echo -e "\n${BOLD}${CYAN}=== Ganti Versi Kustom Bebas (Upgrade / Downgrade) ===${RESET}"
    echo -e "Pilih AI tool yang ingin diubah versinya:"
    echo -e "  ${GREEN}1)${RESET} OpenCode v1          (Saat ini: ${OPENCODE_INSTALLED})"
    echo -e "  ${GREEN}2)${RESET} OpenCode v2          (Saat ini: ${OPENCODE2_INSTALLED})"
    echo -e "  ${GREEN}3)${RESET} Antigravity CLI (AGY)(Saat ini: ${AGY_INSTALLED})"
    echo -e "  ${GREEN}4)${RESET} Obscura Browser      (Saat ini: ${OBSCURA_INSTALLED})"
    echo -e "  ${GREEN}5)${RESET} Pi Coding Agent      (Saat ini: ${PI_INSTALLED})"
    echo -e "  ${RED}0)${RESET} Batal"
    echo ""
    local t_choice=""
    prompt_read "Pilihan tool [1-5]: " t_choice

    case "$t_choice" in
        1)
            local custom_v=""
            prompt_read "Masukkan versi OpenCode v1 target (contoh: 1.19.4): " custom_v
            custom_v="${custom_v#v}"
            if [ -n "$custom_v" ]; then
                log_info "Beralih ke OpenCode v1 versi $custom_v..."
                run_bin_script "bin/install-opencode.sh" "$custom_v" --force
            fi
            ;;
        2)
            local custom_v=""
            prompt_read "Masukkan versi OpenCode v2 target (contoh: 2.2.1): " custom_v
            custom_v="${custom_v#v}"
            if [ -n "$custom_v" ]; then
                log_info "Beralih ke OpenCode v2 versi $custom_v..."
                run_bin_script "bin/install-opencode-v2.sh" "$custom_v" --force
            fi
            ;;
        3)
            local custom_v=""
            prompt_read "Masukkan versi Antigravity CLI target (contoh: 1.3.5 atau 1.4.10): " custom_v
            custom_v="${custom_v#v}"
            if [ -n "$custom_v" ]; then
                log_info "Beralih ke Antigravity CLI versi $custom_v..."
                run_bin_script "bin/install-agy.sh" "$custom_v" --force
            fi
            ;;
        4)
            local custom_v=""
            prompt_read "Masukkan versi Obscura Termux target (contoh: v0.2.6): " custom_v
            custom_v="${custom_v#v}"
            if [ -n "$custom_v" ]; then
                log_info "Beralih ke Obscura Termux versi $custom_v..."
                run_bin_script "bin/install-obscura.sh" "$custom_v" --force
            fi
            ;;
        5)
            local custom_v=""
            prompt_read "Masukkan versi Pi Coding Agent target (contoh: 1.12.0): " custom_v
            custom_v="${custom_v#v}"
            if [ -n "$custom_v" ]; then
                log_info "Beralih ke Pi Coding Agent versi $custom_v..."
                run_bin_script "bin/install-pi.sh" "$custom_v" --force
            fi
            ;;
        *)
            echo -e "${YELLOW}Batal.${RESET}"
            ;;
    esac
}

# 6. Handle CLI arguments if provided
TARGET="${1:-}"
CUSTOM_VER="${2:-}"

if [ -n "$TARGET" ]; then
    case "$TARGET" in
        opencode|v1)
            if [ -n "$CUSTOM_VER" ] && [ "$CUSTOM_VER" != "--refresh" ]; then
                SELECTED_VERSION="${CUSTOM_VER#v}"
            elif [ -t 0 ]; then
                choose_version "OpenCode v1" "$OPENCODE_INSTALLED" "${OPENCODE1_LIST[@]}" || exit 0
            else
                SELECTED_VERSION="$OPENCODE_LATEST"
            fi
            log_info "Memulai update OpenCode v1 ke versi $SELECTED_VERSION..."
            run_bin_script "bin/install-opencode.sh" "$SELECTED_VERSION" --force
            exit 0
            ;;
        opencode-v2|v2)
            if [ -n "$CUSTOM_VER" ] && [ "$CUSTOM_VER" != "--refresh" ]; then
                SELECTED_VERSION="${CUSTOM_VER#v}"
            elif [ -t 0 ]; then
                choose_version "OpenCode v2" "$OPENCODE2_INSTALLED" "${OPENCODE2_LIST[@]}" || exit 0
            else
                SELECTED_VERSION="$OPENCODE2_LATEST"
            fi
            log_info "Memulai update OpenCode v2 ke versi $SELECTED_VERSION..."
            run_bin_script "bin/install-opencode-v2.sh" "$SELECTED_VERSION" --force
            exit 0
            ;;
        agy)
            if [ -n "$CUSTOM_VER" ] && [ "$CUSTOM_VER" != "--refresh" ]; then
                SELECTED_VERSION="${CUSTOM_VER#v}"
            elif [ -t 0 ]; then
                choose_version "Antigravity CLI (AGY)" "$AGY_INSTALLED" "${AGY_LIST[@]}" || exit 0
            else
                SELECTED_VERSION="1.3.5"
            fi
            log_info "Memulai update / pasang Antigravity CLI ke versi $SELECTED_VERSION..."
            run_bin_script "bin/install-agy.sh" "$SELECTED_VERSION" --force
            exit 0
            ;;
        obscura)
            if [ -n "$CUSTOM_VER" ] && [ "$CUSTOM_VER" != "--refresh" ]; then
                SELECTED_VERSION="${CUSTOM_VER#v}"
            elif [ -t 0 ]; then
                choose_version "Obscura Browser" "$OBSCURA_INSTALLED" "${OBSCURA_LIST[@]}" || exit 0
            else
                SELECTED_VERSION="$OBSCURA_LATEST"
            fi
            log_info "Memulai update / pasang Obscura Termux ke versi $SELECTED_VERSION..."
            run_bin_script "bin/install-obscura.sh" "$SELECTED_VERSION" --force
            exit 0
            ;;
        pi|pi-coding-agent)
            if [ -n "$CUSTOM_VER" ] && [ "$CUSTOM_VER" != "--refresh" ]; then
                SELECTED_VERSION="${CUSTOM_VER#v}"
            elif [ -t 0 ]; then
                choose_version "Pi Coding Agent" "$PI_INSTALLED" "${PI_LIST[@]}" || exit 0
            else
                SELECTED_VERSION="$PI_LATEST"
            fi
            log_info "Memulai update / pasang Pi Coding Agent ke versi $SELECTED_VERSION..."
            run_bin_script "bin/install-pi.sh" "$SELECTED_VERSION" --force
            exit 0
            ;;
        custom|switch)
            custom_switcher
            exit 0
            ;;
        all)
            log_info "Mengupdate semua tools ke versi rilis terbaru / stabil..."
            run_bin_script "bin/install-opencode.sh" "$OPENCODE_LATEST" --force
            run_bin_script "bin/install-opencode-v2.sh" "$OPENCODE2_LATEST" --force
            run_bin_script "bin/install-agy.sh" "1.3.5" --force
            exit 0
            ;;
        --check|check)
            # Only status check was requested
            exit 0
            ;;
        --refresh)
            # Checked with force refresh and exit
            exit 0
            ;;
    esac
fi

# 7. Interactive menu if no arguments
echo -e "${BOLD}Pilihan tindakan:${RESET}"
echo -e "  ${GREEN}1)${RESET} OpenCode v1          (Pilih / Ganti versi)"
echo -e "  ${GREEN}2)${RESET} OpenCode v2          (Pilih / Ganti versi)"
echo -e "  ${GREEN}3)${RESET} Antigravity CLI (AGY)(Pilih / Ganti versi)"
echo -e "  ${GREEN}4)${RESET} Update Semua Tools   (Rilis terbaru)"
echo -e "  ${CYAN}5)${RESET} Ganti Versi Kustom   (Ketik versi bebas langsung)"
echo -e "  ${GREEN}7)${RESET} Obscura Browser      (Pilih / Ganti versi)"
echo -e "  ${GREEN}8)${RESET} Pi Coding Agent      (Pilih / Ganti versi)"
echo -e "  ${YELLOW}6)${RESET} Keluar"
echo ""
choice=""
prompt_read "Masukkan pilihan [1-8]: " choice

case "$choice" in
    1)
        if choose_version "OpenCode v1" "$OPENCODE_INSTALLED" "${OPENCODE1_LIST[@]}"; then
            log_info "Memulai pemasangan OpenCode v1 versi ${SELECTED_VERSION}..."
            run_bin_script "bin/install-opencode.sh" "$SELECTED_VERSION" --force
        fi
        ;;
    2)
        if choose_version "OpenCode v2" "$OPENCODE2_INSTALLED" "${OPENCODE2_LIST[@]}"; then
            log_info "Memulai pemasangan OpenCode v2 versi ${SELECTED_VERSION}..."
            run_bin_script "bin/install-opencode-v2.sh" "$SELECTED_VERSION" --force
        fi
        ;;
    3)
        if choose_version "Antigravity CLI (AGY)" "$AGY_INSTALLED" "${AGY_LIST[@]}"; then
            log_info "Memulai pemasangan Antigravity CLI versi ${SELECTED_VERSION}..."
            run_bin_script "bin/install-agy.sh" "$SELECTED_VERSION" --force
        fi
        ;;
    4)
        log_info "Mengupdate semua tools..."
        log_info "1. Mengupdate OpenCode v1 ke versi terbaru ($OPENCODE_LATEST)..."
        run_bin_script "bin/install-opencode.sh" "$OPENCODE_LATEST" --force
        log_info "2. Mengupdate OpenCode v2 ke versi terbaru ($OPENCODE2_LATEST)..."
        run_bin_script "bin/install-opencode-v2.sh" "$OPENCODE2_LATEST" --force
        log_info "3. Memasang Antigravity CLI (1.3.5 stabil)..."
        run_bin_script "bin/install-agy.sh" "1.3.5" --force
        log_ok "Semua tools berhasil diperbarui!"
        ;;
    5)
        custom_switcher
        ;;
    7)
        if choose_version "Obscura Browser" "$OBSCURA_INSTALLED" "${OBSCURA_LIST[@]}"; then
            log_info "Memulai pemasangan Obscura Termux versi ${SELECTED_VERSION}..."
            run_bin_script "bin/install-obscura.sh" "$SELECTED_VERSION" --force
        fi
        ;;
    8)
        if choose_version "Pi Coding Agent" "$PI_INSTALLED" "${PI_LIST[@]}"; then
            log_info "Memulai pemasangan Pi Coding Agent versi ${SELECTED_VERSION}..."
            run_bin_script "bin/install-pi.sh" "$SELECTED_VERSION" --force
        fi
        ;;
    *)
        echo "Selesai."
        ;;
esac
