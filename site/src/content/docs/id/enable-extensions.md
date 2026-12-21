---
title: Nyalakan ekstensinya
description: Izinkan macOS memakai pratinjau dan thumbnail {app}, di Pengaturan Sistem.
section: start
order: 2
---

macOS hanya menjalankan ekstensi Quick Look sebuah app setelah Anda menyalakannya. {app} punya satu ekstensi pratinjau untuk setiap keluarga file dan beberapa untuk thumbnail, jadi Anda bisa menyimpan tepat yang Anda inginkan.

## Nyalakan

1. Buka **Pengaturan Sistem**.
2. Pilih **Umum**, lalu **Item Masuk & Ekstensi**.
3. Gulir ke **Ekstensi**. Jika daftar diurutkan menurut app, pilih **Menurut Kategori**.
4. Klik tombol info <kbd>ⓘ</kbd> di samping **Quick Look**.
5. Nyalakan item {app} yang Anda inginkan, lalu klik **Selesai**.

App {app} punya tombol **Buka Item Masuk & Ekstensi** yang langsung membawa Anda ke langkah 3.

Sekarang pilih file di Finder, misalnya catatan Markdown atau proyek 3MF, lalu tekan <kbd>Space</kbd>.

## Item yang tersedia

| Item | Yang dipratinjaunya |
|---|---|
| Markdown | Markdown, MDX, R Markdown, Quarto, notebook Jupyter, Mermaid |
| Code | Kode sumber, konfigurasi, log, diff, dotfile, file `.env`, JSON |
| Plain | File tanpa ekstensi dan file yang tidak diklaim ekstensi lain |
| 3D Print | 3MF, G-code, STL, OBJ, PLY, glTF |
| Data | CSV dan TSV, daftar properti, file lokalisasi, SQLite, HAR |
| Archive dan Package | Arsip, penginstal, image disk, app, biner |
| Media, Design, Ebook, Diagram | Keluarga dengan nama tersebut |
| Folder | Isi folder |
| Thumbnail | Ikon Finder untuk teks, kode, Markdown, cetak 3D, dan lainnya |

Daftar lengkapnya bertambah di setiap [versi](/docs/file-types/).

## Matikan sebuah keluarga

Matikan itemnya di daftar yang sama. Finder kembali ke pratinjau yang dimiliki macOS untuk file tersebut, atau ke ikon biasa. Anda juga bisa mematikan keluarga di dalam app, di [Pengaturan](/docs/settings/).

## Jika {app} tidak ada di daftar

- Pastikan {app} ada di folder **Aplikasi**, lalu buka sekali.
- Buka Terminal dan jalankan `qlmanage -r`, lalu periksa lagi.
- Masih tidak ada? Lihat [Pemecahan masalah](/docs/troubleshooting/).
