---
title: Hỏi và đáp
description: Giá, máy Mac, bản xem trước của chính Apple, các ứng dụng Xem nhanh khác, và cái tên.
section: help
order: 2
---

## {app} có mất phí không?

Không. {app} miễn phí và là mã nguồn mở theo giấy phép [Apache 2.0](https://github.com/haliloncen/dikiz/blob/main/LICENSE). Xem [Giới thiệu](/about/).

## Ứng dụng chạy trên những máy Mac nào?

Bất kỳ máy Mac nào có chip Apple chạy macOS {macos} trở lên. Từ macOS 15, các plug-in Xem nhanh cũ (`.qlgenerator`) không còn được tải; {app} được xây dựng trên các tiện ích mở rộng Xem nhanh mới đã thay thế chúng.

## Tôi tải ứng dụng ở đâu?

Tải ảnh đĩa từ [trang chủ](/#install) hoặc cài bằng Homebrew. [Cài đặt {app}](/docs/install/) hướng dẫn cả hai cách. Sau đó {app} tự cập nhật; xem [Cập nhật](/docs/updates/).

## Ứng dụng có thay thế bản xem trước của Apple không?

Chỉ ở những chỗ nó làm tốt hơn. Những tệp macOS đã hiển thị tốt, như ảnh, PDF, tài liệu Office và video, được giữ nguyên. Với Markdown, JSON, văn bản thuần và một vài loại khác, macOS có bản xem trước riêng; {app} cũng nhận chúng, và macOS quyết định Finder dùng bản nào. Xem [Các loại tệp được hỗ trợ](/docs/file-types/).

## Ứng dụng có dùng chung được với các ứng dụng Xem nhanh khác không?

Có, nhưng khi hai ứng dụng cùng muốn xử lý một loại tệp, macOS sẽ chọn một. Hãy tắt những tiện ích mở rộng bạn không muốn trong Cài đặt hệ thống; xem [Khắc phục sự cố](/docs/troubleshooting/).

## Ứng dụng có đọc tệp của tôi hay gửi gì đi không?

Ứng dụng chỉ đọc tệp để vẽ bản xem trước, bên trong sandbox của Apple, và các bản xem trước không bao giờ tải gì từ mạng. Bản thân ứng dụng chỉ kiểm tra bản cập nhật, và bạn có thể tắt việc đó. Ứng dụng không thu thập gì. Xem [Quyền riêng tư và bảo mật](/docs/privacy-security/).

## Ứng dụng có sửa được tệp không?

Không. Xem nhanh chỉ hiển thị tệp; {app} không bao giờ thay đổi chúng.

## Vì sao hình thu nhỏ lại sáng khi máy Mac của tôi đang ở chế độ tối?

Finder không cho tiện ích mở rộng biết nó đang ở giao diện nào, và nó giữ lại những hình thu nhỏ đã vẽ, nên hình thu nhỏ là một thẻ sáng trung tính. Bản xem trước thì có theo giao diện của máy Mac. Xem [Hình thu nhỏ trong Finder](/docs/thumbnails/).

## Tôi có thể đề nghị hỗ trợ một loại tệp không?

Có: mở một issue trên [GitHub](https://github.com/haliloncen/dikiz/issues). Trang [Các loại tệp được hỗ trợ](/docs/file-types/) cho biết {app} hiện hiển thị gì và những gì dự kiến sau này.

## Cái tên có nghĩa là gì?

*{app}* trong tiếng Thổ Nhĩ Kỳ nghĩa là ghé mắt nhìn nhanh qua một khe hở, cũng chính là việc của Xem nhanh.
