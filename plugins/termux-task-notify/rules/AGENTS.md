# Termux Task Completion Notification Rule

Setiap kali menyelesaikan sebuah task atau permintaan kerja dari user (edit file, debug, build, riset, konfigurasi, dsb.), panggil tool MCP `termux-device` sebagai penanda selesai sebelum mengakhiri respons:

1. **Getar**: Panggil `termux_vibrate` dengan `{"duration_ms": 400}`.
2. **Notifikasi + Suara**: Panggil `termux_notify` dengan `{"title": "Task Selesai", "content": "<ringkasan singkat 1 kalimat>", "sound": true}`.

## Pengecualian
- Jangan memanggil notifikasi jika respons hanya berupa pertanyaan klarifikasi singkat atau belum ada task yang diselesaikan.
- Jika tool `termux-device` gagal/tidak tersedia, abaikan error secara diam-diam dan tetap laporkan hasil task ke user.
