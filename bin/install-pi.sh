#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

# ==============================================================================
# Pi Coding Agent (@earendil-works/pi-coding-agent) Installer & Updater for Termux
# Upstream: https://github.com/earendil-works/pi
# ==============================================================================

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
BIN_DIR="$PREFIX/bin"
META_DIR="$PREFIX/share/pi-coding-agent"
NPM_PKG="@earendil-works/pi-coding-agent"
REPO="earendil-works/pi"
DEFAULT_VER="1.12.0"

GREEN="\033[32m"
YELLOW="\033[33m"
CYAN="\033[36m"
RED="\033[31m"
BOLD="\033[1m"
RESET="\033[0m"

log_info() { echo -e "${CYAN}[INFO]${RESET} $1"; }
log_ok()   { echo -e "${GREEN}[OK]${RESET} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${RESET} $1"; }
log_err()  { echo -e "${RED}[ERROR]${RESET} $1"; }

# 1. Check prerequisites (nodejs, npm, git)
log_info "Memeriksa dependensi sistem (nodejs, npm, git)..."
MISSING_PKGS=()
command -v node >/dev/null 2>&1 || MISSING_PKGS+=("nodejs")
command -v npm  >/dev/null 2>&1 || MISSING_PKGS+=("nodejs")
command -v git  >/dev/null 2>&1 || MISSING_PKGS+=("git")

if [ ${#MISSING_PKGS[@]} -gt 0 ]; then
    # Deduplicate package names
    UNIQUE_PKGS=($(printf "%s\n" "${MISSING_PKGS[@]}" | sort -u))
    log_warn "Menginstall dependensi yang dibutuhkan: ${UNIQUE_PKGS[*]}..."
    if command -v pkg >/dev/null 2>&1; then
        pkg install -y "${UNIQUE_PKGS[@]}"
    else
        apt-get update -y && apt-get install -y "${UNIQUE_PKGS[@]}"
    fi
fi

# Verify Node.js version >= 22.19.0 (required by Pi v1.x)
NODE_RAW=$(node -v 2>/dev/null | sed 's/^v//' || echo "0.0.0")
NODE_OK=$(node -e '
const [maj, min, pat] = process.versions.node.split(".").map(Number);
const ok = maj > 22 || (maj === 22 && (min > 19 || (min === 19 && pat >= 0)));
process.stdout.write(ok ? "1" : "0");
' 2>/dev/null || echo "0")

if [ "$NODE_OK" != "1" ]; then
    log_warn "Node.js v${NODE_RAW} terdeteksi; Pi v1.x membutuhkan Node.js >= v22.19.0."
    if command -v pkg >/dev/null 2>&1; then
        log_info "Mencoba upgrade nodejs via pkg..."
        pkg upgrade -y nodejs || true
        NODE_RAW=$(node -v 2>/dev/null | sed 's/^v//' || echo "0.0.0")
    fi
fi

# 2. Parse arguments (optional version and --force)
TARGET_VERSION=""
FORCE_INSTALL="false"
for arg in "$@"; do
    case "$arg" in
        --force|-f)
            FORCE_INSTALL="true"
            ;;
        *)
            if [ -z "$TARGET_VERSION" ]; then
                TARGET_VERSION="${arg#v}"
            fi
            ;;
    esac
done

if [ -z "$TARGET_VERSION" ]; then
    log_info "Mencari versi terbaru Pi Coding Agent ($NPM_PKG)..."
    LATEST_VER=$(curl -fsSL --max-time 10 "https://registry.npmjs.org/-/package/@earendil-works/pi-coding-agent/dist-tags" 2>/dev/null \
        | sed -E 's/.*"latest":"([^"]+)".*/\1/' || true)
    if [ -z "$LATEST_VER" ] || [[ "$LATEST_VER" == *"{"* ]]; then
        LATEST_VER=$(npm view "$NPM_PKG" version 2>/dev/null | head -n1 || true)
    fi
    if [ -n "$LATEST_VER" ]; then
        TARGET_VERSION="${LATEST_VER#v}"
    else
        log_warn "Gagal mendeteksi versi terbaru dari npm, menggunakan default v$DEFAULT_VER"
        TARGET_VERSION="$DEFAULT_VER"
    fi
fi

# 3. Check current installed version
get_installed_pi_version() {
    local pkg_json="$PREFIX/lib/node_modules/$NPM_PKG/package.json"
    if [ -f "$pkg_json" ]; then
        sed -nE 's/^[[:space:]]*"version":[[:space:]]*"([^"]+)".*/\1/p' "$pkg_json" | head -n1
    elif [ -f "$META_DIR/VERSION" ]; then
        sed -E 's/^v//' "$META_DIR/VERSION" 2>/dev/null || true
    elif [ -x "$BIN_DIR/pi" ]; then
        "$BIN_DIR/pi" --version 2>/dev/null | head -n1 | sed -E 's/[^0-9]*([0-9]+\.[0-9]+\.[0-9]+).*/\1/' || true
    fi
}

CURRENT_VER=""
if [ -x "$BIN_DIR/pi" ]; then
    CURRENT_VER="$(get_installed_pi_version)"
    log_info "Versi terpasang saat ini : ${CURRENT_VER:-unknown}"
    log_info "Target versi instalasi   : $TARGET_VERSION"
    if [ "$CURRENT_VER" = "$TARGET_VERSION" ] && [ "$FORCE_INSTALL" != "true" ]; then
        log_ok "Pi Coding Agent sudah versi target (v$TARGET_VERSION). Gunakan --force untuk reinstall."
        exit 0
    fi
fi

# 4. Install via npm with --ignore-scripts (Termux compatibility)
log_info "Memasang $NPM_PKG@$TARGET_VERSION via npm (--ignore-scripts)..."
if ! npm install -g --ignore-scripts --no-audit --no-fund "${NPM_PKG}@${TARGET_VERSION}"; then
    log_err "Gagal memasang $NPM_PKG@$TARGET_VERSION via npm!"
    exit 1
fi

mkdir -p "$META_DIR"
printf '%s\n' "$TARGET_VERSION" > "$META_DIR/VERSION"

# 5. Verification
if [ -x "$BIN_DIR/pi" ] && "$BIN_DIR/pi" --version >/dev/null 2>&1; then
    VER_OUT=$("$BIN_DIR/pi" --version 2>/dev/null | head -n1 || echo "$TARGET_VERSION")
    log_ok "Pi Coding Agent v${TARGET_VERSION} ($VER_OUT) berhasil dipasang!"
    log_info "Jalankan 'pi' (lalu '/login' untuk auth) atau 'ai pi' dari direktori proyek Anda."
    if ! command -v termux-clipboard-set >/dev/null 2>&1; then
        log_info "Tips (Opsional): Pasang 'pkg install termux-api' untuk dukungan clipboard Android."
    fi
else
    log_err "Biner 'pi' terpasang tetapi gagal dijalankan!"
    exit 1
fi
