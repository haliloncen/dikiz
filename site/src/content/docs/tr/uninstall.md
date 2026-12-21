---
title: "{app} uygulamasını kaldırın"
description: Uygulamayı, ayarlarını ve küçük resimlerini kaldırın; Finder'a kendi önizlemelerini geri verin.
section: help
order: 3
---

## Uygulamayı kaldırın

1. {app} uygulamasını açın ve Genel'de **STL, OBJ ve PLY dosyalarını {app} önizlesin** anahtarını kapatın. Apple'ın kendi 3D önizlemeleri geri gelir; macOS onları uygulama gittikten sonra da kapalı tutardı.
2. {app} uygulamasından çıkın.
3. {app} uygulamasını **Uygulamalar** klasöründen Çöp Sepeti'ne taşıyın.
4. Terminal'de Quick Look'u ve küçük resimlerini yeniden yükleyin:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

5. Finder'ı yeniden başlatın: <kbd>⌥</kbd> tuşunu basılı tutup Dock'taki Finder simgesine Control tuşuyla tıklayın ve **Yeniden Başlat**'ı seçin.

Finder bu dosyalar için macOS'un kendi önizlemelerine ve simgelerine döner. Homebrew ile kurduysanız 2. ve 3. adımların yerine `brew uninstall --cask {tap}` komutunu çalıştırın.

> [!WARNING]
> {app} zaten silindiyse ve STL, OBJ ya da PLY dosyaları 3D önizleme almıyorsa, Apple'ınkini Terminal'de `pluginkit -e default -i com.apple.HydraQLPreviewExtension` komutuyla yeniden açın.

## Ayarlarını kaldırın

Ayarlar uygulama grubu kabında durur. Onları da kaldırmak için, uygulama gittikten sonra bu klasörü Çöp Sepeti'ne taşıyın:

```text
~/Library/Group Containers/{group}
```

Finder'da **Git › Klasöre Git**'i (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>G</kbd>) seçin, yolu yapıştırın ve klasörü Çöp Sepeti'ne taşıyın. Homebrew'da `brew uninstall --zap --cask {tap}` uygulamayı ayarları ve önbellekleriyle birlikte kaldırır.

> [!TIP]
> {app} uygulamasını kaldırmadan bir süre kullanmamak için öğelerini Sistem Ayarları › Genel › Giriş Öğeleri ve Uzantılar › Quick Look bölümünden kapatın.
