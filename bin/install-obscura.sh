#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

# ==============================================================================
# Obscura Termux Installer & Updater (Native Bionic ARM64 Headless Browser)
# Upstream: https://github.com/ngewa/obscura-termux (fork of bd-loser/obscura-termux)
# ==============================================================================

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
BIN_DIR="$PREFIX/bin"
META_DIR="$PREFIX/share/obscura-termux"
TMP_DIR="${TMPDIR:-$PREFIX/tmp}"
REPO="ngewa/obscura-termux"
DEFAULT_TAG="v0.2.6"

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

# 1. Architecture check
ARCH="$(uname -m)"
if [ "$ARCH" != "aarch64" ]; then
    log_err "Hanya arsitektur aarch64 (ARM64) yang didukung. Arsitektur Anda: $ARCH"
    exit 1
fi

# 2. Check prerequisites
log_info "Memeriksa dependensi sistem..."
MISSING_PKGS=()
for cmd in curl tar sha256sum; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        case "$cmd" in
            sha256sum) MISSING_PKGS+=("coreutils") ;;
            *) MISSING_PKGS+=("$cmd") ;;
        esac
    fi
done

if [ ${#MISSING_PKGS[@]} -gt 0 ]; then
    log_warn "Menginstall dependensi yang dibutuhkan: ${MISSING_PKGS[*]}..."
    if command -v pkg >/dev/null 2>&1; then
        pkg install -y "${MISSING_PKGS[@]}"
    else
        apt-get update -y && apt-get install -y "${MISSING_PKGS[@]}"
    fi
fi

# 3. Parse arguments (optional version and --force)
TARGET_VERSION=""
FORCE_INSTALL="false"
for arg in "$@"; do
    case "$arg" in
        --force|-f)
            FORCE_INSTALL="true"
            ;;
        *)
            if [ -z "$TARGET_VERSION" ]; then
                TARGET_VERSION="$arg"
            fi
            ;;
    esac
done

if [ -z "$TARGET_VERSION" ]; then
    log_info "Mencari versi terbaru Obscura Termux dari GitHub ($REPO)..."
    LATEST_TAG=$(curl -fsSL --max-time 15 "https://api.github.com/repos/$REPO/releases/latest" 2>/dev/null \
        | grep '"tag_name":' | head -n 1 | sed -E 's/.*"([^"]+)".*/\1/' || true)
    if [ -n "$LATEST_TAG" ]; then
        TARGET_TAG="$LATEST_TAG"
    else
        log_warn "Gagal mendeteksi rilis terbaru via API GitHub, menggunakan default $DEFAULT_TAG"
        TARGET_TAG="$DEFAULT_TAG"
    fi
else
    case "$TARGET_VERSION" in
        v*) TARGET_TAG="$TARGET_VERSION" ;;
        *)  TARGET_TAG="v$TARGET_VERSION" ;;
    esac
fi

# Check current version
if [ -x "$BIN_DIR/obscura" ] && [ -x "$BIN_DIR/obscura-worker" ]; then
    CURRENT_TAG=""
    if [ -f "$META_DIR/VERSION" ]; then
        CURRENT_TAG=$(cat "$META_DIR/VERSION" 2>/dev/null || true)
    fi
    CURRENT_BIN_VER=$("$BIN_DIR/obscura" --version 2>/dev/null | head -n1 || echo "unknown")
    log_info "Versi terpasang saat ini : ${CURRENT_TAG:-$CURRENT_BIN_VER}"
    log_info "Target versi instalasi   : $TARGET_TAG"
    if [ "$CURRENT_TAG" = "$TARGET_TAG" ] && [ "$FORCE_INSTALL" != "true" ]; then
        log_ok "Obscura Termux sudah versi target ($TARGET_TAG). Gunakan --force untuk reinstall."
        exit 0
    fi
fi

mkdir -p "$TMP_DIR"
STAGE=$(mktemp -d "$TMP_DIR/obscura-install.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT

ARCHIVE_NAME="obscura-termux-${TARGET_TAG}-aarch64.tar.gz"
BASE_URL="https://github.com/$REPO/releases/download/${TARGET_TAG}"

# 4. Download archive & SHA256SUMS
log_info "Mengunduh Obscura Termux ${TARGET_TAG} ($ARCHIVE_NAME)..."
if ! curl -fL --retry 3 --max-time 600 -o "$STAGE/$ARCHIVE_NAME" "$BASE_URL/$ARCHIVE_NAME"; then
    log_err "Gagal mengunduh $BASE_URL/$ARCHIVE_NAME"
    exit 1
fi

if curl -fsSL --max-time 30 -o "$STAGE/SHA256SUMS" "$BASE_URL/SHA256SUMS" 2>/dev/null; then
    log_info "Memverifikasi checksum SHA256..."
    if (cd "$STAGE" && grep -F "$ARCHIVE_NAME" SHA256SUMS | sha256sum -c - >/dev/null 2>&1); then
        log_ok "Verifikasi checksum SHA256 valid!"
    else
        log_err "Checksum SHA256 tidak cocok! Instalasi dibatalkan."
        exit 1
    fi
else
    log_warn "File SHA256SUMS tidak ditemukan, melewati verifikasi checksum."
fi

# 5. Extract & install binaries
log_info "Mengekstrak dan memasang biner obscura & obscura-worker ke $BIN_DIR..."
tar -xzf "$STAGE/$ARCHIVE_NAME" -C "$STAGE"

OBSCURA_BIN=$(find "$STAGE" -type f -name "obscura" | head -n 1 || true)
WORKER_BIN=$(find "$STAGE" -type f -name "obscura-worker" | head -n 1 || true)

if [ -z "$OBSCURA_BIN" ] || [ -z "$WORKER_BIN" ]; then
    log_err "Biner obscura atau obscura-worker tidak ditemukan dalam arsip!"
    exit 1
fi

mkdir -p "$BIN_DIR" "$META_DIR"
install -m 755 "$OBSCURA_BIN" "$BIN_DIR/obscura"
install -m 755 "$WORKER_BIN" "$BIN_DIR/obscura-worker"
printf '%s\n' "$TARGET_TAG" > "$META_DIR/VERSION"

# 6. Verification
if "$BIN_DIR/obscura" --version >/dev/null 2>&1; then
    VER_OUT=$("$BIN_DIR/obscura" --version 2>/dev/null | head -n1 || echo "$TARGET_TAG")
    log_ok "Obscura Termux ${TARGET_TAG} ($VER_OUT) berhasil dipasang!"
    log_info "Gunakan: 'obscura --help', 'obscura mcp', atau 'ai obscura'"
else
    log_err "Biner obscura terpasang tetapi gagal dijalankan!"
    exit 1
fi
