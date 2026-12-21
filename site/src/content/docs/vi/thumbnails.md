---
title: Hình thu nhỏ trong Finder
description: Biểu tượng Finder đọc được cho văn bản, mã nguồn, Markdown, bản in 3D và nhiều loại khác.
section: files
order: 2
---

Finder vẽ một biểu tượng cho mỗi tệp. Với {app}, biểu tượng của những tệp nó biết sẽ cho thấy bên trong có gì, để bạn phân biệt chúng mà không cần mở.

![Biểu tượng Finder của các tệp Markdown, mã nguồn và G-code do {app} vẽ](/shots/finder-thumbnails.webp "Hình thu nhỏ trong một cửa sổ Finder")

## Những gì có hình thu nhỏ

- **Văn bản, mã nguồn, cấu hình và Markdown:** vài dòng đầu có màu trên một thẻ sáng, kèm phần mở rộng làm nhãn. Markdown hiển thị tiêu đề và những đoạn đầu; frontmatter có một dòng riêng.
- **Tệp không có phần mở rộng:** Dockerfile, LICENSE, dotfile và script cũng có thẻ giống vậy khi chứa văn bản. Tệp nhị phân giữ biểu tượng thông thường.
- **In 3D:** dự án 3MF hiển thị hình bàn in, G-code hiển thị đường chạy dao, và STL hiển thị mô hình.
- **Tệp nén, gói và đa phương tiện:** hình ảnh được lưu bên trong tệp, như biểu tượng ứng dụng hay ảnh bìa album.
- **Bí mật:** khóa riêng tư và tệp thông tin xác thực không bao giờ được vẽ; chúng giữ biểu tượng thông thường. Kubernetes Secret, tệp `secrets.yaml` và các tệp YAML, JSON, TOML có giá trị mật khẩu hoặc token chỉ được vẽ phần khóa.

## Khi macOS tự vẽ biểu tượng

macOS vẫn tự vẽ một số loại, thường là `.py`, `.md`, `.json`, `.log`, `.txt` và `.csv`, nhất là những tệp nó đã vẽ trước khi {app} được cài đặt; đăng xuất rồi đăng nhập lại có thể thay đổi điều này. Những biểu tượng đó là của Apple: chúng hiển thị tệp nguyên trạng, kể cả khóa riêng tư, và không có bản sửa lỗi văn bản tiếng Thổ Nhĩ Kỳ của {app}. Sự bảo vệ bí mật của {app} chỉ áp dụng cho những biểu tượng và bản xem trước do {app} vẽ. Phần **Chẩn đoán** của ứng dụng cho biết mỗi loại được giao cho tiện ích mở rộng nào.

## Vì sao hình thu nhỏ luôn sáng

Finder không cho tiện ích mở rộng biết máy Mac đang ở chế độ sáng hay tối, và nó giữ lại những hình thu nhỏ đã vẽ. Vì vậy hình thu nhỏ là một thẻ sáng trung tính, giống của chính Apple, và không thay đổi theo cài đặt của {app}.

## Vẽ lại hình thu nhỏ

Finder giữ hình thu nhỏ cho đến khi tệp thay đổi. Để vẽ lại tất cả, chẳng hạn sau khi cập nhật {app}, hãy chạy lệnh này trong Terminal:

```sh
qlmanage -r cache
```

Sau đó mở lại Finder: giữ <kbd>⌥</kbd>, Control-bấm vào Finder trên Dock và chọn **Mở lại**.

## Tắt hình thu nhỏ

Tắt các mục hình thu nhỏ của {app} trong Cài đặt hệ thống, như mô tả trong [Bật các tiện ích mở rộng](/docs/enable-extensions/). Finder quay về biểu tượng của chính nó.
