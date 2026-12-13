#!/data/data/com.termux/files/usr/bin/bash
# pakai: bash brain-slim.sh           -> simulasi (tidak mengubah apa pun)
#        bash brain-slim.sh --apply   -> jalankan
set -euo pipefail
B="$HOME/.gemini/antigravity-cli/brain"
KEEP=2   # jumlah *test.apk terbaru yang disimpan per sesi
APPLY="${1:-}"
h() { numfmt --to=iec "$1"; }
total_apk=0; total_log=0

for s in "$B"/*/scratch; do
  [ -d "$s" ] || continue
  echo "== $(basename "$(dirname "$s")")"

  # 1) APK hasil build: semua unsigned/aligned, dan *test.apk lama
  while IFS= read -r f; do
    n=$(stat -c %s "$f"); total_apk=$((total_apk+n))
    echo "  HAPUS    $(h "$n")  ${f#"$s"/}"
    if [ "$APPLY" = "--apply" ]; then rm -f -- "$f"; fi
  done < <(
    find "$s" -type f -path '*_build/*' \( -name unsigned.apk -o -name aligned.apk \)
    find "$s" -type f -path '*_build/*' -name '*test.apk' -printf '%T@ %p\n' |
      sort -rn | tail -n +$((KEEP+1)) | cut -d' ' -f2-
  )

  # 2) log besar: dikompres, isinya tetap utuh
  while IFS= read -r -d '' f; do
    n=$(stat -c %s "$f"); total_log=$((total_log+n))
    echo "  KOMPRES  $(h "$n")  ${f#"$s"/}"
    if [ "$APPLY" = "--apply" ]; then gzip -9 -- "$f" || echo "  gagal: $f"; fi
  done < <(find "$s" -type f \( -name '*.log' -o -name '*logcat*.txt' \) -size +1M -print0)
done

echo
echo "APK dihapus : $(h $total_apk)"
echo "Log dikompres (ukuran asli): $(h $total_log)"
if [ "$APPLY" != "--apply" ]; then echo "Ini simulasi. Tambahkan --apply untuk menjalankan."; fi
