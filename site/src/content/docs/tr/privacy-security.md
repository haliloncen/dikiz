---
title: Gizlilik ve güvenlik
description: "{app} neyi okur, neyi asla yapmaz ve gizli olanı nasıl gözden uzak tutar."
section: app
order: 2
---

Quick Look henüz açmadığınız dosyaları, bazen de az önce indirdiğiniz dosyaları açar. {app}, bir dosyaya bakmak her zaman güvenli olsun diye yapıldı.

## Ağ: yalnızca güncelleme denetimi

{app} uzantıları Apple'ın sandbox'ında çalışır ve internetten asla bir şey yüklemez: Mermaid, matematik ve diyagramları uygulamanın içindeki kod çizer. Üç uzantı (Markdown, Diagram ve Media) Apple'ın dışarı bağlantı iznini yalnızca sayfalarını çizen WebKit, yardımcı süreçlerini bu izin olmadan başlatamadığı için taşır. Bu sayfalardan çıkan her istek bir içerik kuralı listesi ve Content-Security-Policy ile engellenir; hiçbir şey indirilmez.

Uygulamanın kendisi tek bir çeşit istek yapar: açıkken günde bir kez `dikiz.halil.works` adresine yeni bir sürüm olup olmadığını sorar ve güncellemeyi projenin GitHub'daki sürümlerinden indirir. Her güncelleme denetiminde olduğu gibi istek de sunucuya {app} ve macOS sürümünüzü söyler; dosyalarınız hakkında hiçbir şey söylemez. Denetimi kapatabilirsiniz; [Güncellemeler](/docs/updates/) sayfasına bakın. {app} analitik kullanmaz ve başka hiçbir yere bir şey göndermez.

## Bir dosyanın içindeki hiçbir şey çalıştırılmaz

- Markdown, HTML ve SVG dosyalarındaki betikler çalışmaz; yalnızca {app} uygulamasının kendi çizim kodu çalışır.
- XML dosyaları dışarıdaki tanımları ve varlıkları (entity) yüklemez.
- Arşivler okunur ama asla diske açılmaz; içlerindeki hiçbir şey başka bir uygulamayla açılmaz.
- İkili dosyalar veri olarak okunur: mimarileri ve kütüphaneleri listelenir ama hiçbir kod yüklenmez.

## Gizli dosyalar asla gösterilmez

{app}, herhangi bir metni göstermeden önce dosyanın içeriğine ve adına bakarak bir sır taşıyıp taşımadığını denetler:

- özel anahtarlar (PEM, OpenSSH ve PuTTY anahtarları) ve `id_rsa` ya da `id_ed25519` gibi adlar taşıyan dosyalar;
- istemci anahtarı ya da token içeren `kubeconfig` dosyaları;
- AWS kimlik bilgileri, `.netrc`, `.pgpass` ve `.htpasswd` dosyaları;
- özel anahtar içeren `.key`, `.p8`, `.p12` ve `.pem` dosyaları.

Bu dosyalar için önizleme yalnızca içeriğin gösterilmediğini söyleyen bir kart gösterir ve küçük resim çizilmez. Bu kapatılamaz.

Denetim yalnız dosyanın başına değil, önizlemenin gösterdiği her şeye bakar: uzun bir logun sonuna, bir arşivin içindeki dosyaya, bir web arşivinin ya da not defterinin çözülmüş parçalarına ve bir diyagramın metnine.

## Gizlenen değerler

- `.env` dosyaları ve `.env.example` gibi şablonlar anahtarlarını gösterir; değerler siz **Değerleri göster**'i tıklayana kadar gizli kalır. Bunu [Ayarlar](/docs/settings/) bölümünden değiştirebilirsiniz.
- HAR dosyalarındaki çerezler, yapılandırma profillerindeki parolalar ve VPN dosyalarındaki anahtarlar da gizlenir.
- Kubernetes Secret manifestleri ve `secrets.yaml` gibi adlı dosyalar anahtarlarını gösterir, bütün değerleri gizlenir; başka YAML, JSON, TOML ve INI dosyalarındaki parola, token ve API anahtarı değerleri de aynı biçimde gizlenir. **Değerleri göster** onları açar.
- Diğer bütün metin, kod ve yapılandırma dosyalarında, `.zshrc` gibi kabuk başlangıç dosyaları, özellik listeleri (plist), Markdown ve arşivlerin içindeki dosyalar dahil, bilinen token biçimleri (GitHub, Slack ve Stripe token'ları, AWS erişim anahtarları gibi), URL'lerdeki parolalar ve parola ya da token gibi adlandırılmış değişkenlerin değerleri ayar ne olursa olsun her zaman gizlenir. Bir kod önizlemesinde **Değerleri göster** onları yalnızca o bakış için açar.

## Dosyayı macOS gösterdiğinde

Bazı türler Apple'ın kendi uzantılarında kalır: macOS `.txt`, `.csv` ve `.svg` önizlemelerini, çoğu zaman da `.py`, `.md`, `.json` ve `.log` küçük resimlerini tutar ([Finder küçük resimleri](/docs/thumbnails/)). Apple'ın gösterdiği {app}'in korumasının dışındadır: böyle bir dosyadaki özel anahtar önizlemesinde ya da simgesinde görünebilir ve Apple'ın SVG önizlemesi internetten görsel ve stil yükleyebilir.

## Hile deneyen arşivler

Arşiv önizlemeleri `../` ya da mutlak yol içeren girdilere, sağdan sola karakterler taşıyan adlara ve açıldığında boyutunun çok üstüne çıkacak arşivlere karşı uyarır. Arşiv içindeki arşivler en çok iki düzey açılır; her listelemenin süre, girdi ve bayt sınırı vardır.

## Kayıtlar

{app}, sistem kaydına yalnızca bir arızayı bulmaya yarayanı yazar; örneğin bir önizlemenin ne kadar sürdüğünü. Dosya yolları ve içerikler gizli olarak işaretlenir; paylaştığınız kayıtlarda görünmez.
