---
title: Güncellemeler
description: "{app} kendini nasıl güncel tutar, elle nasıl denetlenir ve Homebrew'da ne değişir."
section: app
order: 3
---

## Otomatik güncellemeler

{app} açıkken günde bir kez yeni bir sürüm olup olmadığına bakar. Uzantılar uygulama olmadan da çalıştığı için onu nadiren açıyor olabilirsiniz; denetim o zaman bir sonraki açışınızda yapılır. Yeni sürüm arka planda iner ve {app} uygulamasından çıktığınızda kurulur. Uzantılar uygulamanın parçasıdır ve onunla birlikte güncellenir; {app} her güncellemeden sonra Quick Look'u bir kez yeniler.

Her güncelleme imzalıdır. {app} hiçbir şeyi açmadan önce imzayı denetler ve uymayan bir güncellemeyi reddeder. Sürüm listesi `dikiz.halil.works` adresinden, güncellemenin kendisi projenin [GitHub'daki sürümlerinden](https://github.com/haliloncen/dikiz/releases) gelir.

## Elle denetleyin

{app} uygulamasını açıp Hakkında bölümündeki **Güncellemeler** altında **Şimdi Denetle** düğmesine tıklayın ya da {app} menüsünden **Güncellemeleri Denetle…** komutunu seçin. Güncelleme penceresi {app} uygulamasının güncel olduğunu söyler ya da yeni sürümü, neyin değiştiğiyle birlikte gösterip kurmayı önerir. Hakkında bölümü, en son ne zaman denetlendiğini de söyler.

## Denetimleri kapatın

Hakkında bölümünde **Güncellemeleri otomatik denetle** anahtarını kapatın. {app} bundan sonra siz **Şimdi Denetle** düğmesine tıklayana kadar hiçbir şey sormaz. {app} uygulamasında ağı kullanan başka bir şey yoktur; önizlemeler ve küçük resimler hiç kullanmaz. [Gizlilik ve güvenlik](/docs/privacy-security/) sayfasına bakın.

## Homebrew

{app} uygulamasını Homebrew ile kurduysanız da burada anlatıldığı gibi kendini günceller. Bu yüzden `brew upgrade` ona dokunmaz; Homebrew üzerinden de güncellemek için `--greedy` ekleyin:

```sh
brew upgrade --cask --greedy {tap}
```

İki yol da aynı imzalı uygulamayı kurar.
