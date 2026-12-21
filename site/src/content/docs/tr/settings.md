---
title: Ayarlar
description: "{app} ayar penceresi bölüm bölüm ve seçimlerinizin saklandığı yer."
section: app
order: 1
---

Ayarlarını değiştirmek için {app} uygulamasını Uygulamalar klasöründen açın. Pencerenin kenar çubuğunda beş bölüm var; <kbd>⌘</kbd><kbd>1</kbd> ile <kbd>⌘</kbd><kbd>5</kbd> arası bu bölümler arasında geçiş yapar. Bir değişiklik hemen geçerli olur: uzantılar ayarları her çizimde yeniden okur, açtığınız bir sonraki önizleme ona uyar. Uygulamanın açık kalması gerekmez.

## Genel

![{app} ayar penceresinin Genel bölümü](/shots/settings-general.webp "Genel")

- **Tema:** **Otomatik** Mac'inizin görünümüne uyar; **Açık** ve **Koyu** önizlemeleri tek bir görünümde tutar. Küçük resimler her zaman açıktır.
- **Kod yazı boyutu:** kod önizlemelerindeki yazının boyutu, 9 ile 24 punto arası.
- **Satır numaralarını göster:** kod önizlemelerinde.
- **.env dosyalarındaki değerleri maskele:** başta açıktır; [Gizlilik ve güvenlik](/docs/privacy-security/) sayfasına bakın.
- **Düz ve tanınmayan metin dosyaları için küçük resim:** dotfile'lar ve türü bilinmeyen diğer metin dosyaları için Finder simgeleri.
- **Giriş Öğeleri ve Uzantılar'ı Aç…** Sistem Ayarları'nın Quick Look listesini açar; [uzantıları](/docs/enable-extensions/) orada açarsınız.
- **Önizlemelerin altında {app} şeridini göster:** başta açıktır. Her önizlemenin altında {app} simgesi ve adıyla dosyanın türünü ve boyutunu gösteren ince bir satır; önizlemeyi {app} uygulamasının çizdiğini buradan anlarsınız. Finder'ın sütun görünümü gibi küçük önizlemelerde çıkmaz; küçük resimlerde hiç yoktur.
- **Quick Look'u Yenile** Finder'ın küçük resim aracını yeniden başlatır ve önbelleğini temizler; böylece macOS'un {app} kurulmadan önce çizdiği dosya türleri de {app} uygulamasına gelir. {app} bunu her kurulumdan ve güncellemeden sonra bir kez kendisi yapar.
- **STL, OBJ ve PLY dosyalarını {app} önizlesin:** başta açıktır. Bu modelleri {app} göstersin diye Apple'ın kendi 3D önizlemesini kullanıcı hesabınız için kapatır. Onları Apple'a geri vermek için kapatın; {app} uygulamasını silmeden önce de kapatın: [{app} uygulamasını kaldırın](/docs/uninstall/) sayfasına bakın.
- **Varsayılanlara Dön** bütün ayarları başlangıçtaki hâline getirir.

## Aileler

![Her dosya ailesi için bir anahtarın olduğu Aileler bölümü](/shots/settings-families.webp "Aileler")

Her dosya ailesinin bir anahtarı var; yanında kapsadığı dosya çeşitleri ve önizleme mi, küçük resim mi, ikisini birden mi çizdiği yazar. Kapalı bir aile dosyalarını geri çevirir; Finder da bu dosyalar için macOS'un kendi önizlemesini ya da düz simgeyi gösterir. **Hepsini Aç** ve **Hepsini Kapat** bütün aileleri bir kerede açar ya da kapatır.

Bir türü bunun yerine başka bir uygulamaya bırakmak için {app} uzantısını Sistem Ayarları'nda kapatın; [Uzantıları açın](/docs/enable-extensions/) sayfasına bakın.

## Dosya Dene

![Bir GDScript dosyasını küçük resimleri ve süreleriyle gösteren Dosya Dene](/shots/settings-try-file.webp "Dosya Dene")

Pencerenin herhangi bir yerine bir dosya bırakın ya da **Dosya Seç…** düğmesine tıklayın. {app} dosyayı uzantılarının kullandığı kodla çizer ve şunları gösterir:

- önizlemeyi, üstünde seçtiğiniz görünümde: Ayarlardaki, Açık ya da Koyu;
- küçük resmi, Finder'ın boyutlarında ve etiketiyle;
- Finder başka bir şey yapacaksa, örneğin Apple'ın kendi önizlemesini gösterecekse bir not;
- **Ayrıntılar** altında dosyanın türünü, yanıt verecek uzantıları ve çizimin ne kadar sürdüğünü.

Hiçbir şey kaydedilmez ya da önbelleğe alınmaz; bir dosyayı denemek Finder'da hiçbir şeyi değiştirmez.

## Tanılama

![Her tür için hangi uzantının yanıt verdiğini gösteren Tanılama](/shots/settings-diagnostics.webp "Tanılama")

Quick Look'un bir dosya için hangi uzantıyı kullandığını macOS'a sormanın yolu yok; Tanılama bunu kurulu uzantılardan ve Apple'ın kurallarından tahmin eder. Arama alanına uzantılar, dosya adları ya da `net.daringfireball.markdown` gibi türler yazın ya da **Tüm Katalog Türleri** düğmesine tıklayın. Her biri için şunları görürsünüz:

- macOS'un ona verdiği tür;
- hangi önizlemenin ve hangi küçük resmin yanıt verdiği, {app} uzantısı mı başka bir uygulamanınki mi, ve neden;
- aynı türü isteyen uzantıları olan diğer uygulamalar.

**Raporu Kopyala** sonucu bir hata bildirimi için metin olarak kopyalar. **Kurulu Quick Look uzantıları** Mac'inizdeki bütün uzantıları, kimin yaptığını, açık olup olmadığını ve kaç türü üstlendiğini listeler.

## Hakkında

![Hakkında bölümü: sürüm, Güncellemeler grubu ve başkalarına ait yazılımlar](/shots/settings-about.webp "Hakkında")

{app} uygulamasının sürümü, **Güncellemeler** grubu ve kullandığı, başkalarına ait yazılımlar, her biri lisansıyla birlikte.

- **Güncellemeleri otomatik denetle** ve **Şimdi Denetle:** [Güncellemeler](/docs/updates/) sayfasına bakın.

## Kapatamayacağınız şey

Metin, kod ve yapılandırma dosyalarındaki parolalar, token'lar ve anahtarlar (`.zshrc` gibi kabuk başlangıç dosyaları, yapılandırma profilleri, URL'ler) .env anahtarı açık da olsa kapalı da olsa maskelenir. Bir kod önizlemesinde **Değerleri göster** onları yalnızca o bakış için açar.

Özel anahtarlar ve kimlik dosyaları asla gösterilmez, çizilmez. Bunu hiçbir ayar değiştirmez; [Gizlilik ve güvenlik](/docs/privacy-security/) sayfasına bakın.

## Ayarlar nerede saklanır

Uygulama grubu kabında: `~/Library/Group Containers/{group}/`. Uzantılar ayarları her çizimde yeniden okur; bir değişiklik açtığınız bir sonraki önizlemede geçerli olur.
