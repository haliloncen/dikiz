---
title: "Cài đặt {app}"
description: Tải ứng dụng về, di chuyển vào Ứng dụng và mở một lần.
section: start
order: 1
---

## Bạn cần gì

- Một máy Mac có chip Apple chạy macOS {macos} trở lên.
- Vài phút để [bật các tiện ích mở rộng](/docs/enable-extensions/) sau lần mở đầu tiên.

## Tải ảnh đĩa về

1. Tải ảnh đĩa (DMG) từ [trang chủ](/#install). Mọi phiên bản, cùng mã kiểm tra của chúng, cũng có trên [trang phát hành trên GitHub](https://github.com/haliloncen/dikiz/releases).
2. Mở ảnh đĩa và kéo {app} vào thư mục **Ứng dụng**.
3. Đẩy ảnh đĩa ra.

Apple đã kiểm tra và công chứng {app}, ứng dụng cũng mang chữ ký Developer ID, nên Gatekeeper cho phép mở mà không cảnh báo.

## Hoặc cài đặt bằng Homebrew

```sh
brew install --cask {tap}
```

{app} tự cập nhật, nên `brew upgrade` sẽ bỏ qua nó trừ khi bạn thêm `--greedy`. Xem [Cập nhật](/docs/updates/).

## Mở một lần

Mở {app} từ thư mục Ứng dụng. macOS đăng ký các tiện ích mở rộng Xem nhanh của ứng dụng vào lần đầu ứng dụng được mở; bạn không cần để ứng dụng chạy liên tục. Ứng dụng là nơi bạn thay đổi cài đặt và xem bản xem trước nào phản hồi cho tệp nào.

Sau đó hãy [bật các tiện ích mở rộng](/docs/enable-extensions/) trong Cài đặt hệ thống.

> [!TIP]
> Hãy để {app} trong Ứng dụng. macOS tìm tiện ích mở rộng Xem nhanh trong các ứng dụng mà nó đã đăng ký; nếu bạn di chuyển ứng dụng, hãy mở lại một lần từ vị trí mới.
