---
title: Sorun giderme
description: Bir önizleme görünmediğinde, yanlış göründüğünde ya da başka bir uygulamadan geldiğinde ne yapmalı.
section: help
order: 1
---

## Bir dosya önizleme göstermiyor ya da düz bir önizleme gösteriyor

Bu listeyi yukarıdan aşağı izleyin; sorunların çoğu ilk ya da ikinci adımda biter.

1. **Uzantı kapalı.** Sistem Ayarları › Genel › Giriş Öğeleri ve Uzantılar › Quick Look bölümünü açın ve o aile için {app} öğesinin açık olduğunu denetleyin. [Uzantıları açın](/docs/enable-extensions/) sayfasına bakın.
2. **Aile uygulamada kapalı.** {app} uygulamasını açın ve [Ayarlar](/docs/settings/) bölümünde ailenin anahtarına bakın.
3. **Quick Look henüz fark etmedi.** {app} uygulamasının Genel bölümünde **Quick Look'u Yenile** düğmesine tıklayın ya da Terminal'de Quick Look'un uzantı listesini ve küçük resimleri yeniden yükleyin:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

   Sonra Finder'ı yeniden başlatın: <kbd>⌥</kbd> tuşunu basılı tutup Dock'taki Finder simgesine Control tuşuyla tıklayın ve **Yeniden Başlat**'ı seçin.
4. **{app}, macOS'un beklediği yerde değil.** Uygulamanın **Uygulamalar** klasöründe olduğundan emin olun ve bir kez açın.
5. **Başka bir önizleme yanıt veriyor.** Dosyaya hangi uzantının yanıt verdiğini uygulamanın Tanılama bölümü gösterir; aşağıya bakın.

## Onun yerine başka bir uygulamanın önizlemesi çıkıyor

İki uygulamanın aynı tür için uzantısı olduğunda macOS birini seçer. Sistem Ayarları › Genel › Giriş Öğeleri ve Uzantılar › Quick Look bölümünde, {app} ile görmek istediğiniz türler için diğer uygulamanın uzantılarını kapatın, sonra `qlmanage -r` komutunu çalıştırın.

## Markdown, JSON ya da düz metin hâlâ Apple'ın önizlemesi gibi görünüyor

macOS'un Markdown, JSON, XML, property list'ler ve düz metin için kendi önizlemeleri var. {app} bu türleri ister, ama hangi önizlemenin kazanacağına macOS karar verir ve bu bir macOS sürümünden ötekine değişebilir. Hangisinin yanıt verdiğini {app} uygulamasının Tanılama bölümü söyler. STL, OBJ ve PLY modelleri ise Genel'de **STL, OBJ ve PLY dosyalarını {app} önizlesin** açık olduğu sürece {app} uygulamasına gelir.

## `.ts` dosyaları video simgesiyle görünüyor

Aynı uzantı video akışları için de kullanıldığından macOS, `.ts` dosyalarına MPEG videosu türünü verir. {app} içine bakar ve <kbd>Boşluk</kbd> tuşuna bastığınızda TypeScript'i kod olarak önizler, ama Finder'daki küçük resim video simgesi olarak kalır. `.mts` ve `.cts` dosyaları da aynı şekilde çalışır.

## Bir küçük resim eski kalmış

Finder çizdiği küçük resimleri saklar. `qlmanage -r cache` komutunu çalıştırın ve Finder'ı yeniden başlatın; [Finder küçük resimleri](/docs/thumbnails/) sayfasına bakın.

## Büyük bir dosya yalnızca başını gösteriyor

Bu, büyük dosyalar için konan sınırın işi; üstteki not ne kadarının gösterildiğini söyler. Tamamını görmek için dosyayı bir uygulamada açın.

## Bir dosya içeriğinin gösterilmediğini söylüyor

{app} bir özel anahtar ya da kimlik dosyası tanıdı ve onu bilerek gözden uzak tutuyor. [Gizlilik ve güvenlik](/docs/privacy-security/) sayfasına bakın.

## Terminal'den denetleyin

Bir önizlemeyi Finder olmadan görmek için şunu çalıştırın:

```sh
qlmanage -p ~/Desktop/notes.md
```

Pencereyi <kbd>Esc</kbd> ile kapatın. macOS'un gördüğü hâliyle {app} önizleme uzantılarını listelemek için:

```sh
pluginkit -m -p com.apple.quicklook.preview | grep {bundle}
```

Bir adın önündeki `+` onu açtığınızı, `-` kapattığınızı gösterir.
