---
title: "Gỡ cài đặt {app}"
description: Xóa ứng dụng, cài đặt và hình thu nhỏ của nó, và trả lại cho Finder các bản xem trước của chính nó.
section: help
order: 3
---

## Xóa ứng dụng

1. Mở {app} và tắt **Xem trước tệp STL, OBJ và PLY bằng {app}** trong phần Cài đặt chung. Các bản xem trước 3D của Apple sẽ quay lại; nếu không, macOS sẽ để chúng tắt ngay cả sau khi xóa ứng dụng.
2. Thoát {app} nếu ứng dụng đang mở.
3. Di chuyển {app} từ **Ứng dụng** vào Thùng rác.
4. Tải lại Xem nhanh và hình thu nhỏ trong Terminal:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

5. Mở lại Finder: giữ <kbd>⌥</kbd>, Control-bấm vào Finder trên Dock và chọn **Mở lại**.

Finder quay về các bản xem trước và biểu tượng mà macOS có cho những tệp đó. Nếu bạn đã cài bằng Homebrew, hãy chạy `brew uninstall --cask {tap}` thay cho bước 2 và 3.

> [!WARNING]
> Nếu đã xóa {app} và các tệp STL, OBJ hoặc PLY không có bản xem trước 3D, hãy bật lại bản của Apple trong Terminal bằng `pluginkit -e default -i com.apple.HydraQLPreviewExtension`.

## Xóa cài đặt

Cài đặt nằm trong vùng chứa nhóm ứng dụng. Để xóa cả chúng, hãy di chuyển thư mục này vào Thùng rác sau khi đã xóa ứng dụng:

```text
~/Library/Group Containers/{group}
```

Trong Finder, chọn **Đi › Đi tới thư mục** (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>G</kbd>), dán đường dẫn và di chuyển thư mục vào Thùng rác. Với Homebrew, `brew uninstall --zap --cask {tap}` gỡ ứng dụng cùng với cài đặt và bộ nhớ đệm của nó.

> [!TIP]
> Để tạm ngừng dùng {app} mà không xóa, hãy tắt các mục của nó trong Cài đặt hệ thống › Cài đặt chung › Mục đăng nhập & tiện ích mở rộng › Xem nhanh.
