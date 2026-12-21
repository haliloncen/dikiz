---
title: Instal {app}
description: Unduh app-nya, pindahkan ke Aplikasi, lalu buka sekali.
section: start
order: 1
---

## Yang Anda perlukan

- Mac dengan chip Apple dan macOS {macos} atau lebih baru.
- Beberapa menit untuk [menyalakan ekstensinya](/docs/enable-extensions/) setelah pertama kali dibuka.

## Unduh image disk

1. Unduh image disk (DMG) dari [beranda](/#install). Semua versi, beserta checksum-nya, juga ada di [halaman rilis di GitHub](https://github.com/haliloncen/dikiz/releases).
2. Buka lalu seret {app} ke folder **Aplikasi**.
3. Keluarkan image disk.

Apple telah memeriksa dan menotarisasi {app}, dan aplikasinya membawa tanda tangan Developer ID, sehingga Gatekeeper membiarkannya dibuka tanpa peringatan.

## Atau instal dengan Homebrew

```sh
brew install --cask {tap}
```

{app} memperbarui dirinya sendiri, jadi `brew upgrade` melewatinya kecuali Anda menambahkan `--greedy`. Lihat [Pembaruan](/docs/updates/).

## Buka sekali

Buka {app} dari folder Aplikasi. macOS mendaftarkan ekstensi Quick Look-nya saat app pertama kali dibuka; Anda tidak perlu membiarkannya tetap berjalan. Di app inilah Anda mengubah pengaturan dan melihat pratinjau mana yang menjawab untuk file mana.

Lalu [nyalakan ekstensinya](/docs/enable-extensions/) di Pengaturan Sistem.

> [!TIP]
> Simpan {app} di Aplikasi. macOS mencari ekstensi Quick Look di app yang sudah didaftarkannya; jika Anda memindahkan app, buka sekali lagi dari tempat barunya.
