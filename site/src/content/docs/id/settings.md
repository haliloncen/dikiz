---
title: Pengaturan
description: Jendela pengaturan {app}, bagian demi bagian, dan tempat pilihan Anda disimpan.
section: app
order: 1
---

Buka {app} dari folder Aplikasi untuk mengubah pengaturannya. Jendelanya punya lima bagian di bar samping, dan <kbd>⌘</kbd><kbd>1</kbd> sampai <kbd>⌘</kbd><kbd>5</kbd> berpindah di antaranya. Perubahan langsung berlaku: ekstensi membaca pengaturan setiap kali menggambar, jadi pratinjau berikutnya yang Anda buka langsung mengikutinya. App tidak perlu tetap terbuka.

## Umum

![Bagian Umum di jendela pengaturan {app}](/shots/settings-general.webp "Umum")

- **Tema:** **Otomatis** mengikuti tampilan Mac Anda; **Terang** dan **Gelap** menjaga pratinjau dalam satu tampilan. Thumbnail selalu terang.
- **Ukuran font kode:** ukuran teks di pratinjau kode, dari 9 sampai 24 poin.
- **Tampilkan nomor baris** di pratinjau kode.
- **Samarkan nilai di file .env:** menyala sejak awal; lihat [Privasi dan keamanan](/docs/privacy-security/).
- **Gambar mini untuk file teks biasa dan tak dikenal:** ikon Finder untuk dotfile dan file teks lain tanpa jenis yang dikenal.
- **Buka Item Masuk & Ekstensi…** membuka daftar Quick Look di Pengaturan Sistem, tempat Anda [menyalakan ekstensinya](/docs/enable-extensions/).
- **Tampilkan bilah {app} di bawah pratinjau:** menyala sejak awal. Baris tipis di bawah setiap pratinjau berisi ikon dan nama {app} serta jenis dan ukuran file, sehingga Anda tahu bahwa {app} yang menggambar pratinjau itu. Baris ini tidak muncul di pratinjau kecil seperti tampilan kolom Finder, dan tidak pernah ada di gambar mini.
- **Segarkan Lihat Cepat** memulai ulang agen thumbnail Finder dan mengosongkan cache-nya, supaya jenis file yang digambar macOS sebelum {app} terinstal beralih ke {app}. {app} melakukannya sendiri sekali setelah setiap instalasi dan pembaruan.
- **Pratinjau file STL, OBJ, dan PLY dengan {app}:** menyala sejak awal. Ini mematikan pratinjau 3D milik Apple untuk akun pengguna Anda, supaya {app} yang menampilkan model-model ini. Matikan untuk mengembalikannya ke Apple, dan juga sebelum menghapus {app}: lihat [Hapus instalan {app}](/docs/uninstall/).
- **Pulihkan Default** mengembalikan setiap pengaturan seperti semula.

## Keluarga

![Bagian Keluarga, dengan sakelar untuk setiap keluarga file](/shots/settings-families.webp "Keluarga")

Setiap keluarga file punya sakelar, dengan jenis file yang dicakupnya dan apakah ia menggambar pratinjau, thumbnail, atau keduanya. Keluarga yang dimatikan menolak file-filenya, dan Finder menampilkan pratinjau yang dimiliki macOS untuk file tersebut, atau ikon biasanya. **Nyalakan Semua** dan **Matikan Semua** mengubah semua keluarga sekaligus.

Untuk menyerahkan suatu jenis ke app lain, matikan ekstensi {app} di Pengaturan Sistem; lihat [Nyalakan ekstensinya](/docs/enable-extensions/).

## Coba File

![Coba File dengan file GDScript, thumbnail-nya, dan waktunya](/shots/settings-try-file.webp "Coba File")

Jatuhkan file di mana saja di jendela atau klik **Pilih File…**. {app} menggambarnya dengan kode yang sama dengan ekstensinya dan menampilkan:

- pratinjau, dalam tampilan yang Anda pilih di atasnya: sesuai pengaturan, terang, atau gelap;
- thumbnail dalam ukuran-ukuran Finder, beserta labelnya;
- catatan ketika Finder akan melakukan hal lain, misalnya menampilkan pratinjau milik Apple;
- di **Detail**, jenis file, ekstensi yang akan menjawab, dan berapa lama penggambarannya.

Tidak ada yang didaftarkan atau disimpan di cache, jadi mencoba file tidak mengubah apa pun di Finder.

## Diagnostik

![Diagnostik menunjukkan ekstensi mana yang menjawab untuk setiap jenis](/shots/settings-diagnostics.webp "Diagnostik")

macOS tidak bisa ditanya ekstensi mana yang dipakai Quick Look untuk sebuah file, jadi Diagnostik memperkirakannya dari ekstensi yang terinstal dan aturan Apple. Ketik ekstensi, nama file, atau jenis seperti `net.daringfireball.markdown` di kolom pencarian, atau klik **Semua Katalog**. Untuk masing-masing Anda melihat:

- jenis yang diberikan macOS;
- pratinjau dan thumbnail mana yang menjawab, milik {app} atau app lain, dan alasannya;
- app lain yang ekstensinya menginginkan jenis yang sama.

**Salin Laporan** menyalin hasilnya sebagai teks, misalnya untuk laporan bug. **Ekstensi Lihat Cepat yang terpasang** mencantumkan setiap ekstensi di Mac Anda, siapa pembuatnya, apakah menyala, dan berapa jenis yang diklaimnya.

## Tentang

![Bagian Tentang, dengan versi, grup Pembaruan, dan perangkat lunak pihak lain](/shots/settings-about.webp "Tentang")

Versi {app}, grup **Pembaruan**, dan perangkat lunak pihak lain yang dipakainya, masing-masing dengan lisensinya.

- **Periksa pembaruan secara otomatis** dan **Periksa Sekarang:** lihat [Pembaruan](/docs/updates/).

## Yang tidak bisa dimatikan

Kata sandi, token, dan kunci di file teks, kode, dan konfigurasi, seperti file awal shell (`.zshrc`), profil konfigurasi, dan URL, selalu disamarkan, apa pun posisi sakelarnya. Di pratinjau kode, **Tampilkan nilai** memperlihatkannya untuk sekali lihat itu saja.

Kunci privat dan file kredensial tidak pernah ditampilkan atau digambar. Tidak ada pengaturan yang mengubahnya; lihat [Privasi dan keamanan](/docs/privacy-security/).

## Tempat pengaturan disimpan

Di kontainer grup app `~/Library/Group Containers/{group}/`. Ekstensi membacanya setiap kali menggambar, jadi perubahan berlaku pada pratinjau berikutnya yang Anda buka.
