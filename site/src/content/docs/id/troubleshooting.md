---
title: Pemecahan masalah
description: Yang perlu dilakukan saat pratinjau tidak muncul, tampak salah, atau berasal dari app lain.
section: help
order: 1
---

## File tidak menampilkan pratinjau, atau hanya pratinjau polos

Ikuti daftar ini dari atas; kebanyakan masalah selesai di langkah pertama atau kedua.

1. **Ekstensinya mati.** Buka Pengaturan Sistem › Umum › Item Masuk & Ekstensi › Quick Look dan pastikan item {app} untuk keluarga tersebut menyala. Lihat [Nyalakan ekstensinya](/docs/enable-extensions/).
2. **Keluarganya mati di app.** Buka {app} dan periksa sakelarnya di [Pengaturan](/docs/settings/).
3. **Quick Look belum menyadarinya.** Klik **Segarkan Lihat Cepat** di bagian Umum {app}, atau muat ulang daftar ekstensi dan thumbnail-nya di Terminal:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

   Lalu luncurkan ulang Finder: tahan <kbd>⌥</kbd>, klik Finder di Dock sambil menekan Control, lalu pilih **Luncurkan Ulang**.
4. **{app} tidak berada di tempat yang diharapkan macOS.** Pastikan app ada di **Aplikasi**, lalu buka sekali.
5. **Pratinjau lain yang menjawab.** Bagian Diagnostik di app menunjukkan ekstensi mana yang menjawab untuk file tersebut; lihat di bawah.

## Pratinjau app lain yang muncul

Jika dua app punya ekstensi untuk jenis yang sama, macOS memilih salah satunya. Di Pengaturan Sistem › Umum › Item Masuk & Ekstensi › Quick Look, matikan ekstensi app lain untuk jenis yang ingin ditampilkan oleh {app}, lalu jalankan `qlmanage -r`.

## Markdown, JSON, atau teks biasa masih tampak seperti pratinjau Apple

macOS punya pratinjau sendiri untuk Markdown, JSON, XML, daftar properti, dan teks biasa. {app} meminta jenis-jenis ini, tetapi macOS yang memutuskan pratinjau mana yang menang, dan itu bisa berubah dari satu versi macOS ke versi berikutnya. Bagian Diagnostik di {app} memberi tahu mana yang menjawab. Model STL, OBJ, dan PLY ditangani {app} selama **Pratinjau file STL, OBJ, dan PLY dengan {app}** menyala di Umum.

## File `.ts` menampilkan ikon video

macOS memberi file `.ts` jenis video MPEG, karena ekstensi yang sama dipakai untuk aliran video. {app} melihat isinya dan menampilkan TypeScript sebagai kode saat Anda menekan <kbd>Space</kbd>, tetapi thumbnail Finder tetap ikon video. File `.mts` dan `.cts` berlaku sama.

## Thumbnail sudah usang

Finder menyimpan thumbnail yang sudah digambarnya. Jalankan `qlmanage -r cache` lalu luncurkan ulang Finder; lihat [Thumbnail Finder](/docs/thumbnails/).

## File besar hanya menampilkan bagian awalnya

Itu batas untuk file besar, dan catatan di atas menyebutkan seberapa banyak yang ditampilkan. Untuk melihat semuanya, buka file di sebuah app.

## File menyatakan isinya tidak ditampilkan

{app} mengenali kunci privat atau file kredensial dan sengaja menjauhkannya dari pandangan. Lihat [Privasi dan keamanan](/docs/privacy-security/).

## Periksa dari Terminal

Untuk melihat pratinjau tanpa Finder, jalankan:

```sh
qlmanage -p ~/Desktop/notes.md
```

Tutup jendelanya dengan <kbd>Esc</kbd>. Untuk menampilkan daftar ekstensi pratinjau {app} sebagaimana dilihat macOS:

```sh
pluginkit -m -p com.apple.quicklook.preview | grep {bundle}
```

Tanda `+` di depan nama berarti Anda menyalakannya, tanda `-` berarti Anda mematikannya.
