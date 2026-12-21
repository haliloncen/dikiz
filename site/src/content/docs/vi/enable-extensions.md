---
title: Bật các tiện ích mở rộng
description: Cho phép macOS dùng bản xem trước và hình thu nhỏ của {app}, trong Cài đặt hệ thống.
section: start
order: 2
---

macOS chỉ chạy các tiện ích mở rộng Xem nhanh của một ứng dụng sau khi bạn bật chúng. {app} có một tiện ích mở rộng xem trước cho mỗi nhóm tệp và vài tiện ích cho hình thu nhỏ, nên bạn có thể giữ đúng những gì mình muốn.

## Bật chúng

1. Mở **Cài đặt hệ thống**.
2. Chọn **Cài đặt chung**, rồi **Mục đăng nhập & tiện ích mở rộng**.
3. Cuộn đến **Tiện ích mở rộng**. Nếu danh sách được sắp xếp theo ứng dụng, hãy chọn **Theo danh mục**.
4. Bấm vào nút thông tin <kbd>ⓘ</kbd> bên cạnh **Xem nhanh**.
5. Bật các mục {app} bạn muốn, rồi bấm **Xong**.

Ứng dụng {app} có nút **Mở Mục đăng nhập & Tiện ích mở rộng** đưa bạn thẳng đến bước 3.

Giờ hãy chọn một tệp trong Finder, chẳng hạn một ghi chú Markdown hay một dự án 3MF, rồi nhấn <kbd>Phím cách</kbd>.

## Có những mục nào

| Mục | Xem trước những gì |
|---|---|
| Markdown | Markdown, MDX, R Markdown, Quarto, notebook Jupyter, Mermaid |
| Code | Mã nguồn, cấu hình, nhật ký, diff, dotfile, tệp `.env`, JSON |
| Plain | Tệp không có phần mở rộng và tệp không tiện ích nào khác nhận |
| 3D Print | 3MF, G-code, STL, OBJ, PLY, glTF |
| Data | CSV và TSV, danh sách thuộc tính, tệp bản địa hóa, SQLite, HAR |
| Archive và Package | Tệp nén, trình cài đặt, ảnh đĩa, ứng dụng, tệp nhị phân |
| Media, Design, Ebook, Diagram | Các nhóm mang những tên đó |
| Folder | Nội dung của thư mục |
| Hình thu nhỏ | Biểu tượng Finder cho văn bản, mã nguồn, Markdown, bản in 3D và nhiều loại khác |

Danh sách chính xác tăng dần theo từng [phiên bản](/docs/file-types/).

## Tắt một nhóm

Tắt mục của nhóm đó trong cùng danh sách. Finder quay về bản xem trước mà macOS có cho những tệp đó, hoặc biểu tượng thông thường. Bạn cũng có thể tắt các nhóm ngay trong ứng dụng, ở phần [Cài đặt](/docs/settings/).

## Khi {app} không có trong danh sách

- Kiểm tra {app} có nằm trong thư mục **Ứng dụng** không, và mở ứng dụng một lần.
- Mở Terminal và chạy `qlmanage -r`, rồi xem lại.
- Vẫn không thấy? Hãy xem [Khắc phục sự cố](/docs/troubleshooting/).
