---
name: Örnek not
description: Sentetik bir test notu; frontmatter, wikilink ve tablo içerir.
type: journal
scope: personal/mac-quicklook
created: 2026-12-19
tags: [quicklook, markdown, test]
related: ["[[plan-taslağı]]", "[[0003-gece-kararları]]"]
---

# Dikiz Markdown örneği

<!-- şablon ipucu: bu yorum görünmemeli -->

Bu paragraf **kalın**, *italik*, ~~üstü çizili~~ ve `satır içi kod` içerir.
Bağlantı: [plan sayfası](https://example.com/plan "Plan") ve https://example.org otomatik bağlantı.
Wikilink: [[Proje Notu]], takma adlı [[hedef-sayfa|görünen ad]] ve başlığa [[Not#Bölüm]].
Gömülü: ![[şema.png]] ve ![[başka-not]].

> [!NOTE]
> GitHub tarzı not çağrısı.

> [!warning]- Katlanmış uyarı
> İçerik gizli başlar.

> Sıradan alıntı.

| Ad | Değer | Bağlantı |
|:---|------:|:--------:|
| bir | 1 | [[a\|b]] |
| iki | 2.50 | `kod` |

- [x] tamamlanan görev
- [ ] bekleyen görev
  - iç içe madde

1. birinci
2. ikinci

Formül $E = mc^2$ ve fiyat $5 ile $10 arasında.

$$
\int_0^1 x^2\,dx = \frac{1}{3}
$$

```swift
let greeting = "Merhaba"
print(greeting) // yorum
```

```python
def kare(x):
    return x * x  # $not math$
```

```mermaid
graph TD
  A[Başla] --> B{Karar}
  B -->|evet| C[Bitti]
```

Dipnot örneği[^1] ve ikinci[^ikinci].

<kbd>⌘</kbd> + <kbd>Space</kbd> <script>alert(1)</script>

![göreli görsel](images/diagram.png) ![uzak](https://example.com/x.png)

[^1]: Birinci dipnot.
[^ikinci]: İkinci dipnot **kalın**.
