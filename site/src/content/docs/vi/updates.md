---
title: Cập nhật
description: Cách {app} tự cập nhật, cách tự kiểm tra và điều gì thay đổi khi dùng Homebrew.
section: app
order: 3
---

## Cập nhật tự động

Khi đang mở, {app} kiểm tra phiên bản mới mỗi ngày một lần. Các tiện ích mở rộng hoạt động không cần ứng dụng, nên có thể bạn ít khi mở nó: khi đó việc kiểm tra diễn ra vào lần mở tiếp theo. Phiên bản mới được tải về trong nền và cài đặt khi bạn thoát {app}. Các tiện ích mở rộng là một phần của ứng dụng và được cập nhật cùng nó, và {app} làm mới Xem nhanh một lần sau mỗi lần cập nhật.

Mọi bản cập nhật đều được ký. {app} kiểm tra chữ ký trước khi giải nén bất cứ thứ gì, và từ chối bản cập nhật không khớp. Danh sách phiên bản đến từ `dikiz.halil.works`, còn bản cập nhật đến từ [các bản phát hành của dự án trên GitHub](https://github.com/haliloncen/dikiz/releases).

## Tự kiểm tra

Mở {app} và bấm **Kiểm tra ngay** trong mục **Cập nhật** ở phần Giới thiệu, hoặc chọn **Kiểm tra bản cập nhật…** trong menu {app}. Cửa sổ cập nhật cho biết {app} đã mới nhất, hoặc hiển thị phiên bản mới cùng các thay đổi và đề nghị cài đặt. Phần Giới thiệu cũng cho biết lần cuối {app} kiểm tra là khi nào.

## Tắt việc kiểm tra

Tắt **Tự động kiểm tra bản cập nhật** trong phần Giới thiệu. Khi đó {app} không hỏi gì cho đến khi bạn bấm **Kiểm tra ngay**. Không có gì khác trong {app} dùng mạng, và bản xem trước cùng hình thu nhỏ không bao giờ dùng; xem [Quyền riêng tư và bảo mật](/docs/privacy-security/).

## Homebrew

Nếu bạn cài {app} bằng Homebrew, ứng dụng vẫn tự cập nhật như mô tả ở đây. Vì vậy `brew upgrade` bỏ qua nó; để cập nhật cả bằng Homebrew, hãy thêm `--greedy`:

```sh
brew upgrade --cask --greedy {tap}
```

Cả hai cách đều cài cùng một ứng dụng đã ký.
