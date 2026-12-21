---
title: Thumbnail Finder
description: Ikon Finder yang bisa dibaca untuk teks, kode, Markdown, cetak 3D, dan lainnya.
section: files
order: 2
---

Finder menggambar ikon untuk setiap file. Dengan {app}, ikon file yang dikenalnya menampilkan isinya, jadi Anda bisa membedakannya tanpa membukanya.

![Ikon Finder untuk file Markdown, kode, dan G-code yang digambar oleh {app}](/shots/finder-thumbnails.webp "Thumbnail di jendela Finder")

## Yang mendapat thumbnail

- **Teks, kode, konfigurasi, dan Markdown:** baris pertamanya berwarna di atas kartu terang, dengan ekstensi sebagai lencana. Markdown menampilkan judul dan paragraf pertamanya; frontmatter mendapat barisnya sendiri.
- **File tanpa ekstensi:** Dockerfile, LICENSE, dotfile, dan skrip mendapat kartu yang sama jika berisi teks. File biner tetap memakai ikon biasanya.
- **Cetak 3D:** proyek 3MF menampilkan gambar pelatnya, G-code jalur alatnya, dan STL modelnya.
- **Arsip, paket, dan media:** gambar yang tersimpan di dalam file, seperti ikon app atau sampul album.
- **Rahasia:** kunci privat dan file kredensial tidak pernah digambar; ikonnya tetap ikon biasa. Kubernetes Secret, file `secrets.yaml`, dan nilai kata sandi atau token di file YAML, JSON, dan TOML digambar hanya dengan kuncinya.

## Saat macOS yang menggambar ikon

macOS tetap menggambar sendiri beberapa jenis, sering kali `.py`, `.md`, `.json`, `.log`, `.txt`, dan `.csv`, terutama file yang sudah digambarnya sebelum {app} diinstal; keluar lalu masuk lagi ke akun bisa mengubahnya. Ikon-ikon itu milik Apple: ikon tersebut menampilkan file apa adanya, termasuk kunci privat, dan tanpa perbaikan teks Turki dari {app}. Perlindungan rahasia {app} hanya mencakup ikon dan pratinjau yang digambar {app}. Panel **Diagnostik** di app menunjukkan ke ekstensi mana setiap jenis diarahkan.

## Mengapa thumbnail selalu terang

Finder tidak memberi tahu ekstensi apakah Mac Anda dalam mode terang atau gelap, dan Finder menyimpan thumbnail yang sudah digambarnya. Jadi thumbnail berupa kartu terang yang netral, seperti milik Apple sendiri, dan tidak berubah mengikuti pengaturan {app}.

## Gambar ulang thumbnail

Finder menyimpan thumbnail sampai file berubah. Agar semuanya digambar ulang, misalnya setelah memperbarui {app}, jalankan ini di Terminal:

```sh
qlmanage -r cache
```

Lalu luncurkan ulang Finder: tahan <kbd>⌥</kbd>, klik Finder di Dock sambil menekan Control, lalu pilih **Luncurkan Ulang**.

## Matikan thumbnail

Matikan item thumbnail {app} di Pengaturan Sistem, seperti dijelaskan di [Nyalakan ekstensinya](/docs/enable-extensions/). Finder kembali ke ikonnya sendiri.
