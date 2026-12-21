---
title: Finder küçük resimleri
description: Metin, kod, Markdown, 3D baskı ve diğer dosyalar için okunabilen Finder simgeleri.
section: files
order: 2
---

Finder her dosya için bir simge çizer. {app} ile, tanıdığı dosyaların simgeleri içlerinde ne olduğunu gösterir; dosyaları açmadan ayırt edersiniz.

![{app} tarafından çizilmiş Markdown, kod ve G-code dosyalarının Finder simgeleri](/shots/finder-thumbnails.webp "Bir Finder penceresinde küçük resimler")

## Neler küçük resim alır

- **Metin, kod, config ve Markdown:** açık renkli bir kartta renkli ilk satırlar ve rozet olarak uzantı. Markdown başlığını ve ilk paragraflarını gösterir; frontmatter ayrı bir satır alır.
- **Uzantısız dosyalar:** Dockerfile, LICENSE, dotfile'lar ve betikler, içlerinde metin varsa aynı kartı alır. İkili dosyalar her zamanki simgelerini korur.
- **3D baskı:** bir 3MF projesi tablasının resmini, G-code takım yolunu, STL de modelini gösterir.
- **Arşivler, paketler ve medya:** bir uygulamanın simgesi ya da albüm kapağı gibi dosyanın içine kaydedilmiş resimler.
- **Gizli dosyalar:** özel anahtarlar ve kimlik dosyaları asla çizilmez; düz simgelerini korur. Kubernetes Secret'ları, `secrets.yaml` dosyaları ve YAML, JSON, TOML dosyalarındaki parola ya da token değerleri yalnız anahtar adlarıyla çizilir.

## Simgeyi macOS çizdiğinde

macOS bazı türleri kendisi çizmeyi sürdürür; çoğu zaman `.py`, `.md`, `.json`, `.log`, `.txt` ve `.csv`, özellikle {app} kurulmadan önce çizdiği dosyalarda. Oturumu kapatıp açmak bunu değiştirebilir. Bu simgeler Apple'ındır: dosyayı olduğu gibi gösterir, içindeki özel anahtar da dahil, ve {app}'in Türkçe metin düzeltmesi olmadan. {app}'in gizli içerik koruması yalnız {app}'in çizdiği simgeleri ve önizlemeleri kapsar. Uygulamanın **Tanılama** bölümü her türün hangi uzantıya gittiğini gösterir.

## Küçük resimler neden hep açık renkli

Finder, Mac'inizin açık mı koyu mu olduğunu uzantılara söylemez ve çizdiği küçük resimleri saklar. Bu yüzden küçük resimler, Apple'ınkiler gibi nötr, açık renkli bir karttır ve {app} ayarlarıyla değişmez.

## Küçük resimleri yeniden çizdirin

Finder küçük resimleri dosya değişene kadar saklar. Hepsinin yeniden çizilmesi için, örneğin {app} güncellendikten sonra, Terminal'de şunu çalıştırın:

```sh
qlmanage -r cache
```

Sonra Finder'ı yeniden başlatın: <kbd>⌥</kbd> tuşunu basılı tutup Dock'taki Finder simgesine Control tuşuyla tıklayın ve **Yeniden Başlat**'ı seçin.

## Küçük resimleri kapatın

[Uzantıları açın](/docs/enable-extensions/) sayfasında anlatıldığı gibi, Sistem Ayarları'nda {app} küçük resim öğelerini kapatın. Finder kendi simgelerine döner.
