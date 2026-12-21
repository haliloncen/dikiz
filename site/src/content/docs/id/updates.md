---
title: Pembaruan
description: Cara {app} memperbarui dirinya sendiri, cara memeriksa sendiri, dan apa yang berubah dengan Homebrew.
section: app
order: 3
---

## Pembaruan otomatis

Selama {app} terbuka, app ini memeriksa versi baru sekali sehari. Ekstensi bekerja tanpa app, jadi mungkin Anda jarang membukanya: pemeriksaan lalu terjadi saat Anda membukanya lagi. Versi baru diunduh di latar belakang dan diinstal saat Anda keluar dari {app}. Ekstensi adalah bagian dari app dan diperbarui bersamanya, dan {app} menyegarkan Quick Look sekali setelah setiap pembaruan.

Setiap pembaruan ditandatangani. {app} memeriksa tanda tangannya sebelum membongkar apa pun, dan menolak pembaruan yang tidak cocok. Daftar versi berasal dari `dikiz.halil.works`, sedangkan pembaruannya sendiri dari [rilis proyek di GitHub](https://github.com/haliloncen/dikiz/releases).

## Memeriksa sendiri

Buka {app} dan klik **Periksa Sekarang** di bawah **Pembaruan** di bagian Tentang, atau pilih **Periksa Pembaruan…** di menu {app}. Jendela pembaruan memberi tahu bahwa {app} sudah terbaru, atau menampilkan versi baru beserta perubahannya dan menawarkan untuk menginstalnya. Bagian Tentang juga menampilkan kapan {app} terakhir memeriksa.

## Mematikan pemeriksaan

Matikan **Periksa pembaruan secara otomatis** di bagian Tentang. {app} lalu tidak menanyakan apa pun sampai Anda mengklik **Periksa Sekarang**. Tidak ada hal lain di {app} yang memakai jaringan, dan pratinjau serta thumbnail tidak pernah memakainya; lihat [Privasi dan keamanan](/docs/privacy-security/).

## Homebrew

Jika Anda menginstal {app} dengan Homebrew, app ini tetap memperbarui dirinya sendiri seperti dijelaskan di sini. Karena itu `brew upgrade` melewatinya; untuk memperbaruinya lewat Homebrew juga, tambahkan `--greedy`:

```sh
brew upgrade --cask --greedy {tap}
```

Kedua cara menginstal app bertanda tangan yang sama.
