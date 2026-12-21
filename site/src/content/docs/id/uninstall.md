---
title: Hapus instalan {app}
description: Hapus app-nya, pengaturannya, dan thumbnail-nya, lalu kembalikan pratinjau bawaan Finder.
section: help
order: 3
---

## Hapus app-nya

1. Buka {app} dan matikan **Pratinjau file STL, OBJ, dan PLY dengan {app}** di Umum. Pratinjau 3D milik Apple kembali; kalau tidak, macOS akan membiarkannya mati bahkan setelah app dihapus.
2. Tutup {app} jika sedang terbuka.
3. Pindahkan {app} dari **Aplikasi** ke Tempat Sampah.
4. Muat ulang Quick Look dan thumbnail-nya di Terminal:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

5. Luncurkan ulang Finder: tahan <kbd>⌥</kbd>, klik Finder di Dock sambil menekan Control, lalu pilih **Luncurkan Ulang**.

Finder kembali ke pratinjau dan ikon yang dimiliki macOS untuk file tersebut. Jika Anda menginstal dengan Homebrew, jalankan `brew uninstall --cask {tap}` sebagai ganti langkah 2 dan 3.

> [!WARNING]
> Jika {app} sudah dihapus dan file STL, OBJ, atau PLY tidak punya pratinjau 3D, nyalakan lagi pratinjau Apple di Terminal dengan `pluginkit -e default -i com.apple.HydraQLPreviewExtension`.

## Hapus pengaturannya

Pengaturan disimpan di kontainer grup app. Untuk menghapusnya juga, pindahkan folder ini ke Tempat Sampah setelah app dihapus:

```text
~/Library/Group Containers/{group}
```

Di Finder, pilih **Pergi › Pergi ke Folder** (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>G</kbd>), tempel jalurnya, lalu pindahkan folder ke Tempat Sampah. Dengan Homebrew, `brew uninstall --zap --cask {tap}` menghapus app beserta pengaturan dan cache-nya.

> [!TIP]
> Untuk berhenti memakai {app} sementara tanpa menghapusnya, matikan itemnya di Pengaturan Sistem › Umum › Item Masuk & Ekstensi › Quick Look.
