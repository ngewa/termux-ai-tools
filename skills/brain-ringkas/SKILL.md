---
name: brain-ringkas
description: Rangkum sesi Antigravity ke file markdown kecil, simpan ke Knowledge Memory, lalu bantu bersihkan scratch. Pakai saat user bilang "rangkum sesi", "simpan yang penting", atau brain/ kebesaran.
---

# Brain Ringkas

## 1. Rangkum
Tulis ke `~/brain-arsip/<UUID-sesi-ini>.md`, maksimal 150 baris.
Kalau UUID sesi tidak diketahui pasti, tanya user. Jangan menebak.
Kalau file sudah ada, perbarui isinya, jangan buang temuan lama.

```
---
title: <judul singkat>
category: solution
tags: [tag1, tag2]
id: brain-<UUID>
source_session_id: <UUID>
---
## Tujuan
## Status terakhir
## Keputusan + alasan
## Fix yang TERBUKTI jalan (command / potongan kode kunci)
## Gagal, jangan diulang
## TODO
## Lokasi file penting
```

Tandai mana yang sudah dites dan mana yang belum.
Jangan tulis token atau password. Jangan salin log mentah.

## 2. Simpan ke memory
Di folder repo termux-ai-tools:
`bash memory.sh import ~/brain-arsip/<UUID>.md --overwrite`

## 3. Bersihkan (hanya kalau diminta)
1. Tampilkan `du -sh` dan 15 file terbesar di `scratch/` sesi itu.
2. Sebutkan file yang tidak bisa dibuat ulang (source hasil modifikasi, keystore, APK asli atau final).
3. Tunggu user setuju secara eksplisit sebelum menghapus apa pun.
4. Jangan sentuh `.system_generated/`.
