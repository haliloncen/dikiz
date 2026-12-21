---
title: Khắc phục sự cố
description: Phải làm gì khi bản xem trước không xuất hiện, trông sai hoặc đến từ ứng dụng khác.
section: help
order: 1
---

## Tệp không có bản xem trước, hoặc chỉ có bản xem trước đơn giản

Lần lượt kiểm tra danh sách này; phần lớn sự cố được giải quyết ở bước đầu tiên hoặc thứ hai.

1. **Tiện ích mở rộng đang tắt.** Mở Cài đặt hệ thống › Cài đặt chung › Mục đăng nhập & tiện ích mở rộng › Xem nhanh và kiểm tra mục {app} của nhóm đó đã bật. Xem [Bật các tiện ích mở rộng](/docs/enable-extensions/).
2. **Nhóm đang tắt trong ứng dụng.** Mở {app} và kiểm tra công tắc của nhóm trong [Cài đặt](/docs/settings/).
3. **Xem nhanh chưa nhận ra.** Bấm **Làm mới Xem nhanh** trong phần Cài đặt chung của {app}, hoặc tải lại danh sách tiện ích mở rộng và hình thu nhỏ trong Terminal:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

   Sau đó mở lại Finder: giữ <kbd>⌥</kbd>, Control-bấm vào Finder trên Dock và chọn **Mở lại**.
4. **{app} không nằm ở nơi macOS mong đợi.** Đảm bảo ứng dụng nằm trong **Ứng dụng** và mở nó một lần.
5. **Một bản xem trước khác phản hồi.** Phần Chẩn đoán của ứng dụng cho biết tiện ích mở rộng nào phản hồi cho tệp; xem bên dưới.

## Bản xem trước của ứng dụng khác xuất hiện thay thế

Khi hai ứng dụng có tiện ích mở rộng cho cùng một loại tệp, macOS chọn một. Trong Cài đặt hệ thống › Cài đặt chung › Mục đăng nhập & tiện ích mở rộng › Xem nhanh, hãy tắt tiện ích mở rộng của ứng dụng kia cho những loại tệp bạn muốn {app} hiển thị, rồi chạy `qlmanage -r`.

## Markdown, JSON hay văn bản thuần vẫn trông như bản xem trước của Apple

macOS có các bản xem trước riêng cho Markdown, JSON, XML, danh sách thuộc tính và văn bản thuần. {app} cũng xin các loại này, nhưng macOS quyết định bản xem trước nào thắng, và điều đó có thể thay đổi giữa các phiên bản macOS. Phần Chẩn đoán của {app} cho bạn biết bản nào phản hồi. Mô hình STL, OBJ và PLY thuộc về {app} khi **Xem trước tệp STL, OBJ và PLY bằng {app}** đang bật trong phần Cài đặt chung.

## Tệp `.ts` hiện biểu tượng video

macOS gán cho tệp `.ts` loại video MPEG, vì cùng phần mở rộng này được dùng cho luồng video. {app} xem bên trong và hiển thị TypeScript dưới dạng mã nguồn khi bạn nhấn <kbd>Phím cách</kbd>, nhưng hình thu nhỏ trong Finder vẫn là biểu tượng video. Tệp `.mts` và `.cts` cũng như vậy.

## Hình thu nhỏ đã cũ

Finder giữ lại những hình thu nhỏ đã vẽ. Hãy chạy `qlmanage -r cache` và mở lại Finder; xem [Hình thu nhỏ trong Finder](/docs/thumbnails/).

## Tệp lớn chỉ hiển thị phần đầu

Đó là giới hạn cho tệp lớn, và ghi chú ở đầu cho biết đã hiển thị bao nhiêu. Để xem toàn bộ, hãy mở tệp trong một ứng dụng.

## Tệp báo rằng nội dung không được hiển thị

{app} đã nhận ra một khóa riêng tư hoặc tệp thông tin xác thực và cố ý giữ nó khỏi tầm mắt. Xem [Quyền riêng tư và bảo mật](/docs/privacy-security/).

## Kiểm tra từ Terminal

Để xem bản xem trước mà không cần Finder, hãy chạy:

```sh
qlmanage -p ~/Desktop/notes.md
```

Đóng cửa sổ bằng <kbd>Esc</kbd>. Để liệt kê các tiện ích mở rộng xem trước của {app} theo cách macOS thấy:

```sh
pluginkit -m -p com.apple.quicklook.preview | grep {bundle}
```

Dấu `+` trước một tên nghĩa là bạn đã bật nó, dấu `-` nghĩa là bạn đã tắt nó.
