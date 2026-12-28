#!/data/data/com.termux/files/usr/bin/bash
set -e

# ==============================================================================
# Termux AI Tools Doctor & Diagnostics Script
# Memeriksa kesehatan lingkungan, glibc, sertifikat TLS, memori, biner & auth.
# ==============================================================================

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
HOME_DIR="${HOME:-/data/data/com.termux/files/home}"
LOADER="$PREFIX/glibc/lib/ld-linux-aarch64.so.1"
CERT_PEM="$PREFIX/etc/tls/cert.pem"

GREEN="\033[32m"
YELLOW="\033[33m"
CYAN="\033[36m"
RED="\033[31m"
BOLD="\033[1m"
RESET="\033[0m"

PASS="${GREEN}✔ PASS${RESET}"
WARN="${YELLOW}⚠ WARN${RESET}"
FAIL="${RED}✖ FAIL${RESET}"

TOTAL_CHECKS=0
PASSED_CHECKS=0
WARNINGS=0
ERRORS=0

AUTO_FIX=false
for arg in "$@"; do
    if [ "$arg" = "--fix" ] || [ "$arg" = "-f" ]; then
        AUTO_FIX=true
    fi
done

echo -e "\n${BOLD}${CYAN}=================================================="
echo "    🩺 Termux AI Tools - System & Health Doctor    "
echo -e "==================================================${RESET}\n"

# ------------------------------------------------------------------------------
# 1. Pengecekan Sistem & Arsitektur
# ------------------------------------------------------------------------------
echo -e "${BOLD}1. Sistem & Arsitektur:${RESET}"

# CPU Architecture
ARCH="$(uname -m)"
TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
if [ "$ARCH" = "aarch64" ]; then
    echo -e "  [${PASS}] Arsitektur CPU: ${GREEN}aarch64 (ARM64)${RESET}"
    PASSED_CHECKS=$((PASSED_CHECKS + 1))
else
    echo -e "  [${FAIL}] Arsitektur CPU: ${RED}$ARCH${RESET} (Hanya aarch64 yang didukung)"
    ERRORS=$((ERRORS + 1))
fi

# Kernel & OS
KERNEL_VER="$(uname -r 2>/dev/null || echo 'Unknown')"
echo -e "  [${PASS}] Kernel Linux: ${CYAN}$KERNEL_VER${RESET}"

# Storage Space (using df -k for Toybox/Termux compatibility)
FREE_DISK_KB=$(df -k "$PREFIX" 2>/dev/null | awk 'NR==2 {print $4}')
FREE_DISK_MB=$(( ${FREE_DISK_KB:-0} / 1024 ))
TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
if [ "$FREE_DISK_MB" -gt 2048 ] 2>/dev/null; then
    echo -e "  [${PASS}] Ruang Penyimpanan: ${GREEN}$((FREE_DISK_MB / 1024)) GB bebas${RESET}"
    PASSED_CHECKS=$((PASSED_CHECKS + 1))
elif [ "$FREE_DISK_MB" -gt 500 ] 2>/dev/null; then
    echo -e "  [${WARN}] Ruang Penyimpanan: ${YELLOW}${FREE_DISK_MB} MB bebas${RESET} (Disarankan minimal 1 GB)"
    WARNINGS=$((WARNINGS + 1))
else
    echo -e "  [${FAIL}] Ruang Penyimpanan kritis: ${RED}${FREE_DISK_MB} MB bebas${RESET}"
    ERRORS=$((ERRORS + 1))
fi


# ------------------------------------------------------------------------------
# 2. Lingkungan glibc & Dynamic Linker
# ------------------------------------------------------------------------------
echo -e "\n${BOLD}2. Lingkungan glibc & Dynamic Linker:${RESET}"

# glibc loader check
TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
if [ -x "$LOADER" ]; then
    echo -e "  [${PASS}] glibc dynamic loader: ${GREEN}$LOADER${RESET}"
    PASSED_CHECKS=$((PASSED_CHECKS + 1))
else
    echo -e "  [${FAIL}] glibc dynamic loader ${RED}tidak ditemukan${RESET}!"
    ERRORS=$((ERRORS + 1))
    if [ "$AUTO_FIX" = "true" ]; then
        echo -e "         ${CYAN}[Auto-Fix] Menginstall glibc-repo dan glibc...${RESET}"
        if ! dpkg -s glibc-repo >/dev/null 2>&1; then
            if command -v pkg >/dev/null 2>&1; then
                pkg install glibc-repo -y
            else
                apt-get update -y && apt-get install -y glibc-repo
            fi
        fi
        apt-get update -y && apt-get install -y glibc
    fi
fi

# glibc libc.so.6 check
TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
if [ -f "$PREFIX/glibc/lib/libc.so.6" ]; then
    echo -e "  [${PASS}] glibc core libraries: ${GREEN}libc.so.6 terdeteksi${RESET}"
    PASSED_CHECKS=$((PASSED_CHECKS + 1))
else
    echo -e "  [${FAIL}] glibc core libraries: ${RED}libc.so.6 tidak ditemukan${RESET}"
    ERRORS=$((ERRORS + 1))
fi

# glibc dynamic linker cache check (mencegah bad ELF magic 2f2a2047 pada biner Termux/Bionic)
TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
if [ -f "$PREFIX/glibc/etc/ld.so.cache" ]; then
    echo -e "  [${PASS}] glibc dynamic linker cache: ${GREEN}ld.so.cache aktif${RESET}"
    PASSED_CHECKS=$((PASSED_CHECKS + 1))
elif [ -x "$PREFIX/glibc/bin/ldconfig" ]; then
    echo -e "  [${WARN}] glibc dynamic linker cache: ${YELLOW}belum dibuat (ld.so.cache)${RESET}"
    WARNINGS=$((WARNINGS + 1))
    if [ "$AUTO_FIX" = "true" ]; then
        echo -e "         ${CYAN}[Auto-Fix] Mengonfigurasi ld.so.conf dan menjalankan ldconfig...${RESET}"
        mkdir -p "$PREFIX/glibc/etc"
        if ! grep -qsF "$PREFIX/glibc/lib" "$PREFIX/glibc/etc/ld.so.conf" 2>/dev/null; then
            echo "$PREFIX/glibc/lib" >> "$PREFIX/glibc/etc/ld.so.conf"
        fi
        chmod 644 "$PREFIX/glibc/etc/ld.so.conf" 2>/dev/null || true
        "$PREFIX/glibc/bin/ldconfig" >/dev/null 2>&1 || true
    fi
else
    echo -e "  [${WARN}] glibc ldconfig: ${YELLOW}tidak ditemukan${RESET}"
    WARNINGS=$((WARNINGS + 1))
fi

# Tools & dependencies
DEPS=("clang" "curl" "tar" "python" "patchelf")
MISSING_DEPS=()
for dep in "${DEPS[@]}"; do
    TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
    if command -v "$dep" >/dev/null 2>&1; then
        echo -e "  [${PASS}] Dependensi binary: ${GREEN}$dep${RESET}"
        PASSED_CHECKS=$((PASSED_CHECKS + 1))
    else
        echo -e "  [${WARN}] Dependensi binary: ${YELLOW}$dep belum terpasang${RESET}"
        MISSING_DEPS+=("$dep")
        WARNINGS=$((WARNINGS + 1))
    fi
done

if [ ${#MISSING_DEPS[@]} -gt 0 ] && [ "$AUTO_FIX" = "true" ]; then
    echo -e "         ${CYAN}[Auto-Fix] Menginstall dependensi: ${MISSING_DEPS[*]}...${RESET}"
    apt-get update -y && apt-get install -y "${MISSING_DEPS[@]}"
fi

# ------------------------------------------------------------------------------
# 3. Jaringan, DNS & Sertifikat TLS/SSL
# ------------------------------------------------------------------------------
echo -e "\n${BOLD}3. Jaringan & Sertifikat TLS/SSL:${RESET}"

# TLS Cert PEM check
TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
if [ -s "$CERT_PEM" ]; then
    echo -e "  [${PASS}] TLS/SSL Certificate: ${GREEN}$CERT_PEM (${RESET}$(du -h "$CERT_PEM" | cut -f1)${GREEN})${RESET}"
    PASSED_CHECKS=$((PASSED_CHECKS + 1))
else
    echo -e "  [${FAIL}] TLS/SSL Certificate: ${RED}$CERT_PEM tidak ditemukan atau kosong${RESET}"
    ERRORS=$((ERRORS + 1))
    if [ "$AUTO_FIX" = "true" ]; then
        echo -e "         ${CYAN}[Auto-Fix] Memperbaiki sertifikat ca-certificates...${RESET}"
        apt-get install -y ca-certificates
        mkdir -p "$PREFIX/etc/tls"
        cp "$PREFIX/etc/ssl/certs/ca-certificates.crt" "$CERT_PEM" 2>/dev/null || true
    fi
fi

# HTTPS Connectivity check (GitHub API)
TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
if curl -s --max-time 5 -I "https://api.github.com" >/dev/null 2>&1; then
    echo -e "  [${PASS}] Koneksi HTTPS ke GitHub API: ${GREEN}Normal (200/OK)${RESET}"
    PASSED_CHECKS=$((PASSED_CHECKS + 1))
else
    echo -e "  [${WARN}] Koneksi HTTPS ke GitHub API: ${YELLOW}Lambat / Gagal terhubung${RESET}"
    WARNINGS=$((WARNINGS + 1))
fi

# HTTPS Connectivity check (npm registry)
TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
if curl -s --max-time 5 -I "https://registry.npmjs.org" >/dev/null 2>&1; then
    echo -e "  [${PASS}] Koneksi HTTPS ke npm registry: ${GREEN}Normal (200/OK)${RESET}"
    PASSED_CHECKS=$((PASSED_CHECKS + 1))
else
    echo -e "  [${WARN}] Koneksi HTTPS ke npm registry: ${YELLOW}Lambat / Gagal terhubung${RESET}"
    WARNINGS=$((WARNINGS + 1))
fi

# ------------------------------------------------------------------------------
# 4. Analisis Memori RAM & Swap / zRAM
# ------------------------------------------------------------------------------
echo -e "\n${BOLD}4. Analisis Memori RAM & Swap (OOM Prevention):${RESET}"

MEM_TOTAL_KB=$(grep MemTotal /proc/meminfo 2>/dev/null | awk '{print $2}')
MEM_AVAIL_KB=$(grep MemAvailable /proc/meminfo 2>/dev/null | awk '{print $2}')
SWAP_TOTAL_KB=$(grep SwapTotal /proc/meminfo 2>/dev/null | awk '{print $2}')
SWAP_FREE_KB=$(grep SwapFree /proc/meminfo 2>/dev/null | awk '{print $2}')

if [ -n "$MEM_TOTAL_KB" ] && [ -n "$MEM_AVAIL_KB" ]; then
    MEM_TOTAL_MB=$((MEM_TOTAL_KB / 1024))
    MEM_AVAIL_MB=$((MEM_AVAIL_KB / 1024))
    TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
    
    if [ "$MEM_AVAIL_MB" -gt 1500 ]; then
        echo -e "  [${PASS}] RAM Tersedia: ${GREEN}${MEM_AVAIL_MB} MB / ${MEM_TOTAL_MB} MB${RESET} (Sangat aman untuk LLM agent)"
        PASSED_CHECKS=$((PASSED_CHECKS + 1))
    elif [ "$MEM_AVAIL_MB" -gt 600 ]; then
        echo -e "  [${PASS}] RAM Tersedia: ${GREEN}${MEM_AVAIL_MB} MB / ${MEM_TOTAL_MB} MB${RESET} (Cukup)"
        PASSED_CHECKS=$((PASSED_CHECKS + 1))
    else
        echo -e "  [${WARN}] RAM Tersedia: ${YELLOW}${MEM_AVAIL_MB} MB${RESET} (Waspada Android OOM Killer saat prompt panjang)"
        WARNINGS=$((WARNINGS + 1))
    fi
fi

if [ -n "$SWAP_TOTAL_KB" ] && [ "$SWAP_TOTAL_KB" -gt 0 ]; then
    SWAP_TOTAL_MB=$((SWAP_TOTAL_KB / 1024))
    SWAP_FREE_MB=$((SWAP_FREE_KB / 1024))
    echo -e "  [${PASS}] Swap / zRAM: ${CYAN}${SWAP_FREE_MB} MB bebas / ${SWAP_TOTAL_MB} MB${RESET}"
else
    echo -e "  [${WARN}] Swap / zRAM: ${YELLOW}Tidak terdeteksi${RESET} (Disarankan mengaktifkan zRAM jika RAM < 4GB)"
fi

# ------------------------------------------------------------------------------
# 5. Status & Integritas Biner AI Tools
# ------------------------------------------------------------------------------
echo -e "\n${BOLD}5. Status & Integritas Biner AI Tools:${RESET}"

ensure_glibc_ldcache() {
    if [ -d "$PREFIX/glibc/etc" ] && [ -x "$PREFIX/glibc/bin/ldconfig" ]; then
        mkdir -p "$PREFIX/glibc/etc"
        if ! grep -qsF "$PREFIX/glibc/lib" "$PREFIX/glibc/etc/ld.so.conf" 2>/dev/null; then
            echo "$PREFIX/glibc/lib" >> "$PREFIX/glibc/etc/ld.so.conf"
        fi
        chmod 644 "$PREFIX/glibc/etc/ld.so.conf" 2>/dev/null || true
        "$PREFIX/glibc/bin/ldconfig" >/dev/null 2>&1 || true
    fi
}

check_and_fix_proc_self_exe() {
    local tool_name="$1"
    local wrapper_bin="$2"
    local real_bin="$3"
    local cur_interp=""
    local needs_fix=false

    if command -v patchelf >/dev/null 2>&1; then
        cur_interp=$(patchelf --print-interpreter "$real_bin" 2>/dev/null || echo "")
        if [ "$cur_interp" != "$LOADER" ]; then
            needs_fix=true
        fi
    else
        cur_interp="(patchelf tidak tersedia)"
    fi
    if grep -qF -- "--library-path" "$wrapper_bin" 2>/dev/null; then
        needs_fix=true
    fi

    if [ "$needs_fix" = "true" ]; then
        TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
        echo -e "  [${WARN}] $tool_name: ${YELLOW}Interpreter tidak sesuai (${cur_interp:-tidak terbaca}), diharapkan $LOADER${RESET}"
        WARNINGS=$((WARNINGS + 1))
        if [ "$AUTO_FIX" = "true" ]; then
            if command -v patchelf >/dev/null 2>&1 && command -v clang >/dev/null 2>&1; then
                echo -e "         ${CYAN}[Auto-Fix] Mem-patch interpreter $tool_name dan mengompilasi ulang wrapper...${RESET}"
                ensure_glibc_ldcache
                if patchelf --set-interpreter "$LOADER" "$real_bin" 2>/dev/null; then
                    local safe_name="${tool_name// /_}"
                    local tmp_c="${TMPDIR:-$PREFIX/tmp}/fix_${safe_name}_$$.c"
                    cat > "$tmp_c" <<C_EOF
#include <stdlib.h>
#include <unistd.h>
#include <stdio.h>

int main(int argc, char** argv) {
    unsetenv("LD_PRELOAD");
    unsetenv("LD_LIBRARY_PATH");
    setenv("GODEBUG", "netdns=cgo", 1);
    setenv("SSL_CERT_FILE", "$CERT_PEM", 1);

    char real_bin[] = "$real_bin";
    char** new_argv = malloc((argc + 1) * sizeof(char*));
    if (!new_argv) return 1;
    new_argv[0] = real_bin;
    for (int i = 1; i < argc; i++) new_argv[i] = argv[i];
    new_argv[argc] = NULL;

    execv(real_bin, new_argv);
    perror("execv");
    free(new_argv);
    return 1;
}
C_EOF
                    if clang -O2 -o "$wrapper_bin" "$tmp_c"; then
                        chmod 755 "$wrapper_bin"
                        echo -e "         ${GREEN}[Auto-Fix] Wrapper $tool_name berhasil diperbarui ke mode patchelf langsung.${RESET}"
                        local verify_out
                        verify_out=$("$wrapper_bin" --version 2>/dev/null || echo "")
                        if [ -n "$verify_out" ]; then
                            echo -e "         ${GREEN}[Auto-Fix] Verifikasi $tool_name berhasil ($verify_out).${RESET}"
                        else
                            echo -e "         ${RED}[Auto-Fix] Verifikasi $tool_name gagal setelah perbaikan.${RESET}"
                            ERRORS=$((ERRORS + 1))
                        fi
                    else
                        echo -e "         ${RED}[Auto-Fix] Gagal mengompilasi ulang wrapper $tool_name.${RESET}"
                        ERRORS=$((ERRORS + 1))
                    fi
                    rm -f "$tmp_c"
                else
                    echo -e "         ${RED}[Auto-Fix] Gagal mem-patch interpreter $real_bin.${RESET}"
                    ERRORS=$((ERRORS + 1))
                fi
            else
                echo -e "         ${RED}[Auto-Fix] Membutuhkan 'patchelf' dan 'clang' untuk memperbaiki $tool_name.${RESET}"
            fi
        fi
    fi
}

# OpenCode v1
TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
if [ -f "$PREFIX/bin/opencode" ] && [ -f "$PREFIX/share/opencode/opencode.real" ]; then
    V1_VER=$("$PREFIX/bin/opencode" --version 2>/dev/null || echo "Error")
    if [ "$V1_VER" != "Error" ]; then
        echo -e "  [${PASS}] OpenCode v1: ${GREEN}Terpasang (v${V1_VER})${RESET}"
        PASSED_CHECKS=$((PASSED_CHECKS + 1))
    else
        echo -e "  [${FAIL}] OpenCode v1: ${RED}Biner tidak dapat dieksekusi${RESET}"
        ERRORS=$((ERRORS + 1))
    fi
    check_and_fix_proc_self_exe "OpenCode v1" "$PREFIX/bin/opencode" "$PREFIX/share/opencode/opencode.real"
else
    echo -e "  [INFO] OpenCode v1: Belum terpasang di sistem"
fi

# OpenCode v2
TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
if [ -f "$PREFIX/bin/opencode-v2" ] && [ -f "$PREFIX/share/opencode-v2/opencode.real" ]; then
    V2_VER=$("$PREFIX/bin/opencode-v2" --version 2>/dev/null || echo "Error")
    if [ "$V2_VER" != "Error" ]; then
        echo -e "  [${PASS}] OpenCode v2: ${GREEN}Terpasang (${V2_VER})${RESET}"
        PASSED_CHECKS=$((PASSED_CHECKS + 1))
    else
        echo -e "  [${FAIL}] OpenCode v2: ${RED}Biner tidak dapat dieksekusi${RESET}"
        ERRORS=$((ERRORS + 1))
    fi
    check_and_fix_proc_self_exe "OpenCode v2" "$PREFIX/bin/opencode-v2" "$PREFIX/share/opencode-v2/opencode.real"
else
    echo -e "  [INFO] OpenCode v2: Belum terpasang di sistem"
fi

# OpenCode Cache Binaries (rg, opencode-pty)
OPENCODE_CACHE_BIN="$HOME_DIR/.cache/opencode/bin"
if [ -d "$OPENCODE_CACHE_BIN" ] && command -v patchelf >/dev/null 2>&1; then
    while IFS= read -r -d '' cache_bin; do
        cur_interp=$(patchelf --print-interpreter "$cache_bin" 2>/dev/null || echo "")
        if [ -n "$cur_interp" ] && [ "$cur_interp" != "$LOADER" ]; then
            TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
            bin_name=$(basename "$cache_bin")
            echo -e "  [${WARN}] OpenCode Cache ($bin_name): ${YELLOW}Interpreter masih $cur_interp (menyebabkan @ file search/pty gagal)${RESET}"
            WARNINGS=$((WARNINGS + 1))
            if [ "$AUTO_FIX" = "true" ]; then
                if patchelf --set-interpreter "$LOADER" "$cache_bin" 2>/dev/null; then
                    echo -e "         ${GREEN}[Auto-Fix] Interpreter $bin_name berhasil di-patch ke glibc Termux.${RESET}"
                else
                    echo -e "         ${RED}[Auto-Fix] Gagal mem-patch $cache_bin.${RESET}"
                fi
            fi
        fi
    done < <(find "$OPENCODE_CACHE_BIN" -type f -perm -111 -print0 2>/dev/null)
fi

# Antigravity CLI
TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
if [ -f "$PREFIX/bin/agy" ] && [ -f "$PREFIX/share/antigravity-cli/agy.real" ]; then
    AGY_VER=$("$PREFIX/bin/agy" --version 2>/dev/null || echo "Error")
    if [ "$AGY_VER" != "Error" ] && [ -n "$AGY_VER" ]; then
        echo -e "  [${PASS}] Antigravity CLI (agy): ${GREEN}Terpasang (v${AGY_VER})${RESET}"
        PASSED_CHECKS=$((PASSED_CHECKS + 1))
    else
        echo -e "  [${FAIL}] Antigravity CLI: ${RED}Biner gagal dieksekusi${RESET}"
        ERRORS=$((ERRORS + 1))
    fi

    AGY_NEEDS_REPAIR=false
    AGY_CUR_INTERP=""
    if command -v patchelf >/dev/null 2>&1; then
        AGY_CUR_INTERP=$(patchelf --print-interpreter "$PREFIX/share/antigravity-cli/agy.real" 2>/dev/null || echo "")
        [ "$AGY_CUR_INTERP" != "$LOADER" ] && AGY_NEEDS_REPAIR=true
    fi
    if [ ! -x "$PREFIX/share/antigravity-cli/patch-agy.sh" ] || ! grep -qF "patch-agy.sh" "$PREFIX/bin/agy" 2>/dev/null; then
        AGY_NEEDS_REPAIR=true
    fi

    if [ "$AGY_NEEDS_REPAIR" = "true" ]; then
        TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
        echo -e "  [${WARN}] Antigravity CLI Auto-Recovery: ${YELLOW}Wrapper self-healing belum aktif atau interpreter tidak sesuai (${AGY_CUR_INTERP:-unknown})${RESET}"
        WARNINGS=$((WARNINGS + 1))
        if [ "$AUTO_FIX" = "true" ]; then
            DOC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || echo "")"
            if [ -n "$DOC_DIR" ] && [ -f "$DOC_DIR/install-agy.sh" ]; then
                echo -e "         ${CYAN}[Auto-Fix] Mengaktifkan self-healing wrapper & patch helper AGY...${RESET}"
                if bash "$DOC_DIR/install-agy.sh" --repair-wrapper; then
                    echo -e "         ${GREEN}[Auto-Fix] Self-healing wrapper AGY aktif.${RESET}"
                else
                    echo -e "         ${RED}[Auto-Fix] Gagal memperbaiki wrapper AGY.${RESET}"
                    ERRORS=$((ERRORS + 1))
                fi
            else
                check_and_fix_proc_self_exe "Antigravity CLI" "$PREFIX/bin/agy" "$PREFIX/share/antigravity-cli/agy.real"
            fi
        fi
    else
        TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
        echo -e "  [${PASS}] Antigravity CLI Auto-Recovery: ${GREEN}Self-healing wrapper & patch-agy.sh aktif${RESET}"
        PASSED_CHECKS=$((PASSED_CHECKS + 1))
    fi
else
    echo -e "  [INFO] Antigravity CLI: Belum terpasang di sistem"
fi

# Obscura Termux
if [ -x "$PREFIX/bin/obscura" ]; then
    TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
    OBS_VER=$("$PREFIX/bin/obscura" --version 2>/dev/null | head -n1 || echo "Error")
    if [ "$OBS_VER" != "Error" ] && [ -n "$OBS_VER" ]; then
        echo -e "  [${PASS}] Obscura Browser: ${GREEN}Terpasang (${OBS_VER})${RESET}"
        PASSED_CHECKS=$((PASSED_CHECKS + 1))
    else
        echo -e "  [${FAIL}] Obscura Browser: ${RED}Biner gagal dieksekusi${RESET}"
        ERRORS=$((ERRORS + 1))
    fi
else
    echo -e "  [INFO] Obscura Browser: Belum terpasang di sistem"
fi

# Pi Coding Agent
if [ -x "$PREFIX/bin/pi" ]; then
    TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
    PI_VER=$("$PREFIX/bin/pi" --version 2>/dev/null | head -n1 || echo "Error")
    if [ "$PI_VER" != "Error" ] && [ -n "$PI_VER" ]; then
        echo -e "  [${PASS}] Pi Coding Agent: ${GREEN}Terpasang (${PI_VER})${RESET}"
        PASSED_CHECKS=$((PASSED_CHECKS + 1))
    else
        echo -e "  [${FAIL}] Pi Coding Agent: ${RED}Biner gagal dieksekusi${RESET}"
        ERRORS=$((ERRORS + 1))
    fi
else
    echo -e "  [INFO] Pi Coding Agent: Belum terpasang di sistem"
fi

# ------------------------------------------------------------------------------
# 6. Status Kredensial & Autentikasi
# ------------------------------------------------------------------------------
echo -e "\n${BOLD}6. Status Kredensial & Autentikasi:${RESET}"

# OpenCode Auth
OC_AUTH_FILE="$HOME_DIR/.local/share/opencode/auth.json"
TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
if [ -s "$OC_AUTH_FILE" ]; then
    PROVIDERS=$(grep -E '^[[:space:]]*"[^"]+":[[:space:]]*\{' "$OC_AUTH_FILE" 2>/dev/null | sed -E 's/^[[:space:]]*"([^"]+)".*/\1/' | paste -sd, -)
    echo -e "  [${PASS}] OpenCode Auth: ${GREEN}Terkonfigurasi${RESET} (Provider: ${CYAN}${PROVIDERS:-Aktif}${RESET})"
    PASSED_CHECKS=$((PASSED_CHECKS + 1))
else
    echo -e "  [${WARN}] OpenCode Auth: ${YELLOW}Belum ada API key terdaftar${RESET} (Jalankan 'opencode auth' atau isi opencode.jsonc)"
    WARNINGS=$((WARNINGS + 1))
fi


# Antigravity OAuth Token
AGY_TOKEN_FILE="$HOME_DIR/.gemini/antigravity-cli/antigravity-oauth-token"
TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
if [ -f "$AGY_TOKEN_FILE" ]; then
    # Check permissions
    PERM=$(stat -c "%a" "$AGY_TOKEN_FILE" 2>/dev/null || echo "unknown")
    if [ "$PERM" = "600" ]; then
        echo -e "  [${PASS}] Antigravity OAuth Token: ${GREEN}Tersedia & aman (chmod 600)${RESET}"
        PASSED_CHECKS=$((PASSED_CHECKS + 1))
    else
        echo -e "  [${WARN}] Antigravity OAuth Token: Izin file ${YELLOW}$PERM${RESET} (Disarankan 600)"
        WARNINGS=$((WARNINGS + 1))
        if [ "$AUTO_FIX" = "true" ]; then
            chmod 600 "$AGY_TOKEN_FILE"
            echo -e "         ${CYAN}[Auto-Fix] Izin file diperbaiki ke 600.${RESET}"
        fi
    fi
else
    echo -e "  [${WARN}] Antigravity OAuth Token: ${YELLOW}Belum login${RESET} (Jalankan 'agy' untuk login via browser)"
    WARNINGS=$((WARNINGS + 1))
fi

# Antigravity Default Model Check
AGY_SETTINGS_FILE="$HOME_DIR/.gemini/antigravity-cli/settings.json"
if [ -f "$AGY_SETTINGS_FILE" ]; then
    TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
    CUR_AGY_MOD=$(python3 -c "import json; print(json.load(open('$AGY_SETTINGS_FILE')).get('model', ''))" 2>/dev/null || echo "")
    if [ -n "$CUR_AGY_MOD" ]; then
        if [[ "$CUR_AGY_MOD" == *"/"* ]] || [[ "$CUR_AGY_MOD" == *"luna"* ]]; then
            echo -e "  [${WARN}] Antigravity Model: ${YELLOW}Model tidak kompatibel ($CUR_AGY_MOD)${RESET}"
            echo -e "         ${DIM}Model ini memicu warning 'is no longer available' di agy.${RESET}"
            WARNINGS=$((WARNINGS + 1))
            if [ "$AUTO_FIX" = "true" ]; then
                python3 -c "import json; p='$AGY_SETTINGS_FILE'; d=json.load(open(p)); d['model']='Gemini 3.8 Flash (High)'; json.dump(d,open(p,'w'),indent=2)" 2>/dev/null
                echo -e "         ${CYAN}[Auto-Fix] Model Antigravity direset ke 'Gemini 3.8 Flash (High)'.${RESET}"
            fi
        else
            echo -e "  [${PASS}] Antigravity Model: ${GREEN}Valid ($CUR_AGY_MOD)${RESET}"
            PASSED_CHECKS=$((PASSED_CHECKS + 1))
        fi
    fi
fi

# ------------------------------------------------------------------------------
# 7. Knowledge Memory & AI Brain Health
# ------------------------------------------------------------------------------
echo -e "\n${BOLD}7. Knowledge Memory & AI Brain Health:${RESET}"

# Check Python SQLite & FTS5
TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
if python3 -c "import sqlite3; con=sqlite3.connect(':memory:'); cur=con.cursor(); cur.execute('CREATE VIRTUAL TABLE t USING fts5(c);');" >/dev/null 2>&1; then
    echo -e "  [${PASS}] SQLite3 & Mesin FTS5: ${GREEN}Tersedia & Aktif (High Speed Search)${RESET}"
    PASSED_CHECKS=$((PASSED_CHECKS + 1))
else
    echo -e "  [${WARN}] SQLite3 FTS5: ${YELLOW}Tidak aktif / Fallback ke LIKE${RESET}"
    WARNINGS=$((WARNINGS + 1))
fi

# Check Memory DB and directory permissions
MEMORY_DIR="$HOME_DIR/.local/share/termux-ai"
MEMORY_DB="$MEMORY_DIR/memory.db"
TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
if [ -d "$MEMORY_DIR" ]; then
    DIR_PERM=$(stat -c "%a" "$MEMORY_DIR" 2>/dev/null || echo "unknown")
    if [ "$DIR_PERM" = "700" ]; then
        echo -e "  [${PASS}] Knowledge Memory Storage: ${GREEN}Aman (chmod 700)${RESET}"
        PASSED_CHECKS=$((PASSED_CHECKS + 1))
    else
        echo -e "  [${WARN}] Knowledge Memory Storage: Izin direktori ${YELLOW}$DIR_PERM${RESET} (Disarankan 700)"
        WARNINGS=$((WARNINGS + 1))
        if [ "$AUTO_FIX" = "true" ]; then
            chmod 700 "$MEMORY_DIR"
            [ -f "$MEMORY_DB" ] && chmod 600 "$MEMORY_DB"
            echo -e "         ${CYAN}[Auto-Fix] Izin direktori diperbaiki ke 700.${RESET}"
        fi
    fi
else
    echo -e "  [${PASS}] Knowledge Memory Storage: ${GREEN}Siap diinisialisasi${RESET}"
    PASSED_CHECKS=$((PASSED_CHECKS + 1))
fi

# ------------------------------------------------------------------------------
# 8. Ringkasan Diagnostik & Skor Kesehatan
# ------------------------------------------------------------------------------
echo -e "\n${BOLD}${CYAN}=================================================="
echo "               Ringkasan Diagnostik               "
echo -e "==================================================${RESET}"


if [ "$TOTAL_CHECKS" -gt 0 ]; then
    HEALTH_SCORE=$(( (PASSED_CHECKS * 100) / TOTAL_CHECKS ))
else
    HEALTH_SCORE=100
fi

echo -e "Total Pengecekan : $TOTAL_CHECKS"
echo -e "Lolos (Pass)     : ${GREEN}$PASSED_CHECKS${RESET}"
echo -e "Peringatan (Warn): ${YELLOW}$WARNINGS${RESET}"
echo -e "Masalah (Error)  : ${RED}$ERRORS${RESET}"
echo -e "Skor Kesehatan   : ${BOLD}${CYAN}${HEALTH_SCORE}%${RESET}"
echo ""

if [ "$ERRORS" -eq 0 ] && [ "$WARNINGS" -eq 0 ]; then
    echo -e "${GREEN}${BOLD}🎉 SEMUA SISTEM NORMAL! Lingkungan Termux AI Tools 100% prima.${RESET}\n"
elif [ "$ERRORS" -eq 0 ]; then
    echo -e "${YELLOW}${BOLD}✔ Sistem berfungsi dengan baik, ada $WARNINGS peringatan ringan yang dapat diabaikan atau disesuaikan.${RESET}\n"
else
    echo -e "${RED}${BOLD}✖ Ditemukan $ERRORS masalah kritis yang perlu diperbaiki!${RESET}"
    echo -e "Jalankan perintah ini untuk perbaikan otomatis: ${BOLD}./doctor.sh --fix${RESET}\n"
fi
