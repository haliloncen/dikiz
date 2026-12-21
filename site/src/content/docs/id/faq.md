---
title: Tanya jawab
description: Harga, Mac yang didukung, pratinjau bawaan Apple, app Quick Look lain, dan namanya.
section: help
order: 2
---

## Apakah {app} berbayar?

Tidak. {app} gratis dan sumber terbuka dengan lisensi [Apache 2.0](https://github.com/haliloncen/dikiz/blob/main/LICENSE). Lihat [Tentang](/about/).

## Berjalan di Mac yang mana?

Semua Mac dengan chip Apple dan macOS {macos} atau lebih baru. Sejak macOS 15, plug-in Quick Look lama (`.qlgenerator`) tidak lagi dimuat; {app} dibangun di atas ekstensi Quick Look baru yang menggantikannya.

## Di mana saya bisa mendapatkannya?

Unduh image disk dari [beranda](/#install) atau instal dengan Homebrew. [Instal {app}](/docs/install/) menjelaskan keduanya. Setelah itu, {app} memperbarui dirinya sendiri; lihat [Pembaruan](/docs/updates/).

## Apakah menggantikan pratinjau Apple?

Hanya jika hasilnya lebih baik. File yang sudah ditampilkan macOS dengan baik, seperti foto, PDF, dokumen Office, dan video, dibiarkan apa adanya. Untuk Markdown, JSON, teks biasa, dan beberapa jenis lain, macOS punya pratinjau sendiri; {app} juga memintanya, dan macOS yang menentukan mana yang dipakai Finder. Lihat [Jenis file yang didukung](/docs/file-types/).

## Apakah bisa dipakai bersama app Quick Look lain?

Bisa, tetapi jika dua app menginginkan jenis yang sama, macOS memilih salah satunya. Matikan ekstensi yang tidak Anda inginkan di Pengaturan Sistem; lihat [Pemecahan masalah](/docs/troubleshooting/).

## Apakah membaca file saya atau mengirim sesuatu?

File hanya dibaca untuk menggambar pratinjaunya, di dalam sandbox Apple, dan pratinjau tidak pernah memuat apa pun dari jaringan. App-nya sendiri hanya memeriksa pembaruan, dan itu bisa Anda matikan. Tidak ada yang dikumpulkan. Lihat [Privasi dan keamanan](/docs/privacy-security/).

## Bisakah mengedit file?

Tidak. Quick Look hanya menampilkan file; {app} tidak pernah mengubahnya.

## Mengapa thumbnail terang padahal Mac saya gelap?

Finder tidak memberi tahu ekstensi tampilan mana yang sedang dipakai, dan Finder menyimpan thumbnail yang sudah digambarnya, jadi thumbnail berupa kartu terang yang netral. Pratinjau tetap mengikuti tampilan Mac Anda. Lihat [Thumbnail Finder](/docs/thumbnails/).

## Bisakah saya meminta jenis file?

Bisa: buka issue di [GitHub](https://github.com/haliloncen/dikiz/issues). Halaman [Jenis file yang didukung](/docs/file-types/) menunjukkan apa yang ditampilkan {app} sekarang dan apa yang direncanakan nanti.

## Apa arti namanya?

*{app}* dalam bahasa Turki berarti mengintip sekilas lewat celah, persis kegunaan Quick Look.
