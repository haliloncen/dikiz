---
title: Privasi dan keamanan
description: Apa yang dibaca {app}, apa yang tidak pernah dilakukannya, dan bagaimana rahasia dijauhkan dari pandangan.
section: app
order: 2
---

Quick Look membuka file yang belum pernah Anda buka, terkadang file yang baru saja Anda unduh. {app} dibuat agar melihat sebuah file selalu aman.

## Jaringan: hanya pemeriksaan pembaruan

Ekstensi {app} berjalan di sandbox Apple dan tidak pernah memuat apa pun dari internet: Mermaid, rumus, dan diagram digambar oleh kode di dalam app. Tiga ekstensi (Markdown, Diagram, dan Media) memegang izin jaringan keluar dari Apple hanya karena WebKit, yang menggambar halamannya, tidak bisa menjalankan proses pembantunya tanpa izin itu. Setiap permintaan dari halaman-halaman itu diblokir oleh daftar aturan konten dan Content-Security-Policy, jadi tidak ada yang diambil.

App-nya sendiri hanya membuat satu jenis permintaan: sekali sehari selama terbuka, app menanyakan ke `dikiz.halil.works` apakah ada versi baru, lalu mengunduh pembaruan dari rilis proyek di GitHub. Seperti pemeriksaan pembaruan mana pun, permintaan itu memberi tahu server versi {app} dan versi macOS yang Anda pakai, dan tidak ada apa pun tentang file Anda. Anda bisa mematikan pemeriksaan ini; lihat [Pembaruan](/docs/updates/). {app} tidak punya analitik dan tidak mengirim apa pun lagi ke mana pun.

## Tidak ada isi file yang dijalankan

- Skrip di file Markdown, HTML, dan SVG tidak dijalankan; hanya kode penggambar milik {app} sendiri yang berjalan.
- File XML tidak memuat definisi atau entitas dari luar.
- Arsip dibaca, tidak pernah dibongkar ke disk, dan isinya tidak dibuka oleh app lain.
- Biner dibaca sebagai data: arsitektur dan pustakanya dicantumkan, tetapi tidak ada kode yang dimuat.

## File rahasia tidak pernah ditampilkan

Sebelum menampilkan teks apa pun, {app} memeriksa apakah file berisi rahasia, berdasarkan isi dan namanya:

- kunci privat (kunci PEM, OpenSSH, dan PuTTY), dan file bernama seperti `id_rsa` atau `id_ed25519`;
- file `kubeconfig` dengan kunci klien atau token;
- kredensial AWS, serta file `.netrc`, `.pgpass`, dan `.htpasswd`;
- file `.key`, `.p8`, `.p12`, dan `.pem` yang berisi kunci privat.

Untuk file-file ini, pratinjau hanya menampilkan kartu yang menyatakan bahwa isinya tidak ditampilkan, dan tidak ada thumbnail yang digambar. Ini tidak bisa dimatikan.

Pemeriksaan ini mencakup semua yang ditampilkan pratinjau, bukan hanya awal file: akhir log yang panjang, file di dalam arsip, bagian yang sudah didekode dari arsip web atau notebook, dan teks diagram.

## Nilai tersembunyi

- File `.env` dan templat seperti `.env.example` menampilkan kuncinya, dengan nilai tersembunyi sampai Anda mengklik **Tampilkan nilai**. Anda bisa mengubahnya di [Pengaturan](/docs/settings/).
- Cookie di file HAR, kata sandi di profil konfigurasi, dan kunci di file VPN juga disembunyikan.
- Manifest Kubernetes Secret dan file bernama seperti `secrets.yaml` menampilkan kuncinya dengan semua nilai tersembunyi; nilai kata sandi, token, dan kunci API di file YAML, JSON, TOML, dan INI lainnya disembunyikan dengan cara yang sama. **Tampilkan nilai** memperlihatkannya.
- Di semua file teks, kode, dan konfigurasi lainnya, termasuk file awal shell seperti `.zshrc`, daftar properti, Markdown, dan file di dalam arsip, format token yang dikenal (seperti token GitHub, Slack, dan Stripe serta kunci akses AWS), kata sandi di URL, dan nilai variabel yang namanya seperti kata sandi atau token selalu disembunyikan, apa pun pengaturannya. Di pratinjau kode, **Tampilkan nilai** memperlihatkannya untuk sekali lihat itu saja.

## Tempat macOS menampilkan file

Beberapa jenis tetap ditangani ekstensi milik Apple sendiri: macOS mempertahankan pratinjau `.txt`, `.csv`, dan `.svg`, dan sering juga thumbnail `.py`, `.md`, `.json`, dan `.log` (lihat [Thumbnail Finder](/docs/thumbnails/)). Apa yang ditampilkan Apple berada di luar perlindungan {app}: kunci privat di file seperti itu bisa muncul di pratinjau atau ikonnya, dan pratinjau SVG milik Apple bisa memuat gambar dan gaya dari internet.

## Arsip yang mencoba mengelabui

Pratinjau arsip memperingatkan entri dengan jalur `../` atau jalur absolut, nama dengan karakter kanan-ke-kiri, dan arsip yang akan membengkak jauh melebihi ukurannya saat dibongkar. Arsip di dalam arsip dibuka paling dalam dua tingkat, dan setiap daftar punya batas waktu, entri, dan byte.

## Log

{app} hanya menulis ke log sistem hal yang membantu menemukan kesalahan, seperti berapa lama sebuah pratinjau berlangsung. Jalur dan isi file ditandai privat, jadi tidak muncul di log yang Anda bagikan.
