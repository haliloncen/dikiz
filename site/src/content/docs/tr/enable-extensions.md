---
title: Uzantıları açın
description: Sistem Ayarları'nda macOS'un {app} önizlemelerini ve küçük resimlerini kullanmasına izin verin.
section: start
order: 2
---

macOS, bir uygulamanın Quick Look uzantılarını ancak siz açtıktan sonra çalıştırır. {app} uygulamasında her dosya ailesi için bir önizleme uzantısı ve küçük resimler için birkaç uzantı var; böylece tam istediklerinizi açık tutabilirsiniz.

## Uzantıları açın

1. **Sistem Ayarları**'nı açın.
2. Önce **Genel**'i, sonra **Giriş Öğeleri ve Uzantılar**'ı seçin.
3. **Uzantılar** bölümüne kaydırın. Liste uygulamalara göre sıralıysa **Kategoriye Göre**'yi seçin.
4. **Quick Look**'un yanındaki bilgi düğmesini <kbd>ⓘ</kbd> tıklayın.
5. İstediğiniz {app} öğelerini açın ve **Bitti**'yi tıklayın.

{app} uygulamasındaki **Giriş Öğeleri ve Uzantılar'ı Aç** düğmesi sizi doğrudan 3. adıma götürür.

Şimdi Finder'da bir dosya seçin, örneğin bir Markdown notu ya da bir 3MF projesi, ve <kbd>Boşluk</kbd> tuşuna basın.

## Hangi öğeler var

| Öğe | Neyi önizler |
|---|---|
| Markdown | Markdown, MDX, R Markdown, Quarto, Jupyter not defterleri, Mermaid |
| Code | Kaynak kodu, config, loglar, diff'ler, dotfile'lar, `.env` dosyaları, JSON |
| Plain | Uzantısız dosyalar ve başka hiçbir uzantının istemediği dosyalar |
| 3D Print | 3MF, G-code, STL, OBJ, PLY, glTF |
| Data | CSV ve TSV, property list'ler, yerelleştirme dosyaları, SQLite, HAR |
| Archive ve Package | Arşivler, kurulum paketleri, disk görüntüleri, uygulamalar, ikili dosyalar |
| Media, Design, Ebook, Diagram | Bu adları taşıyan aileler |
| Folder | Klasörlerin içindekiler |
| Küçük resimler | Metin, kod, Markdown, 3D baskı ve diğer dosyalar için Finder simgeleri |

Liste her [sürümle](/docs/file-types/) büyüyor.

## Bir aileyi kapatın

Aynı listede o ailenin öğesini kapatın. Finder bu dosyalar için macOS'un kendi önizlemesine ya da düz simgeye döner. Aileleri uygulamanın içinden, [Ayarlar](/docs/settings/) bölümünden de kapatabilirsiniz.

## {app} listede yoksa

- {app} uygulamasının **Uygulamalar** klasöründe olduğundan emin olun ve bir kez açın.
- Terminal'i açıp `qlmanage -r` komutunu çalıştırın, sonra listeye yeniden bakın.
- Hâlâ yok mu? [Sorun giderme](/docs/troubleshooting/) sayfasına bakın.
