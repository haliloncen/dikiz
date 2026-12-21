---
title: "{app} uygulamasını kurun"
description: Uygulamayı indirin, Uygulamalar klasörüne taşıyın ve bir kez açın.
section: start
order: 1
---

## Neye ihtiyacınız var

- macOS {macos} veya sonrasının kurulu olduğu, Apple çipli bir Mac.
- İlk açılıştan sonra [uzantıları açmak](/docs/enable-extensions/) için birkaç dakika.

## Disk görüntüsünü indirin

1. Disk görüntüsünü (DMG) [ana sayfadan](/#install) indirin. Bütün sürümler, sağlama toplamlarıyla birlikte, [GitHub'daki sürümler sayfasında](https://github.com/haliloncen/dikiz/releases) da var.
2. Açın ve {app} uygulamasını **Uygulamalar** klasörüne sürükleyin.
3. Disk görüntüsünü çıkarın.

Apple {app} uygulamasını denetleyip onayladı (notarization) ve uygulama Developer ID imzası taşıyor; bu yüzden Gatekeeper uyarı vermeden açılmasına izin verir.

## Ya da Homebrew ile kurun

```sh
brew install --cask {tap}
```

{app} kendini güncellediği için `brew upgrade`, `--greedy` eklemezseniz ona dokunmaz. [Güncellemeler](/docs/updates/) sayfasına bakın.

## Bir kez açın

{app} uygulamasını Uygulamalar klasöründen açın. macOS, Quick Look uzantılarını uygulama ilk açıldığında kaydeder; uygulamayı açık tutmanız gerekmez. Uygulama, ayarları değiştirdiğiniz ve hangi dosyaya hangi önizlemenin yanıt verdiğini gördüğünüz yerdir.

Ardından Sistem Ayarları'nda [uzantıları açın](/docs/enable-extensions/).

> [!TIP]
> {app} uygulamasını Uygulamalar klasöründe tutun. macOS, Quick Look uzantılarını kaydettiği uygulamalarda arar; uygulamayı taşırsanız yeni yerinden bir kez daha açın.
