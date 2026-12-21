---
title: Cài đặt
description: Cửa sổ cài đặt của {app}, từng phần một, và nơi lựa chọn của bạn được lưu.
section: app
order: 1
---

Mở {app} từ thư mục Ứng dụng để thay đổi cài đặt. Cửa sổ có năm phần ở thanh bên, và <kbd>⌘</kbd><kbd>1</kbd> đến <kbd>⌘</kbd><kbd>5</kbd> chuyển giữa chúng. Thay đổi có hiệu lực ngay: các tiện ích mở rộng đọc cài đặt mỗi lần vẽ, nên bản xem trước tiếp theo bạn mở sẽ theo nó. Ứng dụng không cần phải mở.

## Cài đặt chung

![Phần Cài đặt chung trong cửa sổ cài đặt của {app}](/shots/settings-general.webp "Cài đặt chung")

- **Chủ đề:** **Tự động** theo giao diện của máy Mac; **Sáng** và **Tối** giữ bản xem trước ở một giao diện. Hình thu nhỏ luôn sáng.
- **Cỡ phông mã:** kích thước chữ trong bản xem trước mã nguồn, từ 9 đến 24 điểm.
- **Hiện số dòng** trong bản xem trước mã nguồn.
- **Che giá trị trong tệp .env:** bật từ đầu; xem [Quyền riêng tư và bảo mật](/docs/privacy-security/).
- **Hình thu nhỏ cho tệp văn bản thuần và không xác định:** biểu tượng Finder cho dotfile và các tệp văn bản khác không có loại đã biết.
- **Mở Mục đăng nhập & Tiện ích mở rộng…** mở danh sách Xem nhanh trong Cài đặt hệ thống, nơi bạn [bật các tiện ích mở rộng](/docs/enable-extensions/).
- **Hiện thanh {app} dưới bản xem trước:** bật từ đầu. Một dòng mảnh dưới mỗi bản xem trước, có biểu tượng và tên {app} cùng loại và kích thước tệp, để bạn biết bản xem trước do {app} vẽ. Dòng này không hiện trong các bản xem trước nhỏ như chế độ xem cột của Finder và không bao giờ có trên hình thu nhỏ.
- **Làm mới Xem nhanh** khởi động lại tác tử hình thu nhỏ của Finder và xóa bộ nhớ đệm của nó, để các loại tệp mà macOS vẽ trước khi cài {app} chuyển sang {app}. {app} tự làm việc này một lần sau mỗi lần cài đặt và cập nhật.
- **Xem trước tệp STL, OBJ và PLY bằng {app}:** bật từ đầu. Tùy chọn này tắt bản xem trước 3D của Apple cho tài khoản người dùng của bạn, để {app} hiển thị các mô hình này. Tắt nó để trả chúng lại cho Apple, và cả trước khi xóa {app}: xem [Gỡ cài đặt {app}](/docs/uninstall/).
- **Khôi phục mặc định** đưa mọi cài đặt về như ban đầu.

## Nhóm tệp

![Phần Nhóm tệp, với một công tắc cho mỗi nhóm tệp](/shots/settings-families.webp "Nhóm tệp")

Mỗi nhóm tệp có một công tắc, kèm các loại tệp mà nhóm bao gồm và việc nhóm vẽ bản xem trước, hình thu nhỏ hay cả hai. Nhóm bị tắt sẽ từ chối các tệp của mình, và Finder hiển thị bản xem trước mà macOS có cho chúng, hoặc biểu tượng thông thường. **Bật tất cả** và **Tắt tất cả** chuyển mọi nhóm cùng lúc.

Để nhường một loại cho ứng dụng khác, hãy tắt tiện ích mở rộng của {app} trong Cài đặt hệ thống; xem [Bật các tiện ích mở rộng](/docs/enable-extensions/).

## Thử một tệp

![Thử một tệp với một tệp GDScript, các hình thu nhỏ và thời gian của nó](/shots/settings-try-file.webp "Thử một tệp")

Thả một tệp vào bất kỳ đâu trên cửa sổ hoặc bấm **Chọn tệp…**. {app} vẽ tệp bằng cùng đoạn mã mà các tiện ích mở rộng dùng và hiển thị:

- bản xem trước, theo giao diện bạn chọn phía trên: theo cài đặt, sáng hoặc tối;
- hình thu nhỏ ở các kích thước của Finder, kèm nhãn của nó;
- một ghi chú khi Finder sẽ làm khác, chẳng hạn hiển thị bản xem trước của Apple;
- trong **Chi tiết**, loại của tệp, các tiện ích mở rộng sẽ phản hồi và thời gian vẽ.

Không có gì được đăng ký hay lưu vào bộ nhớ đệm, nên thử một tệp không thay đổi gì trong Finder.

## Chẩn đoán

![Chẩn đoán cho biết tiện ích mở rộng nào phản hồi cho từng loại](/shots/settings-diagnostics.webp "Chẩn đoán")

Không thể hỏi macOS rằng Xem nhanh sẽ dùng tiện ích mở rộng nào cho một tệp, nên Chẩn đoán dự đoán điều đó từ các tiện ích mở rộng đã cài và các quy tắc của Apple. Nhập phần mở rộng, tên tệp hoặc loại như `net.daringfireball.markdown` vào ô tìm kiếm, hoặc bấm **Mọi loại trong danh mục**. Với mỗi mục, bạn thấy:

- loại mà macOS gán cho nó;
- bản xem trước và hình thu nhỏ nào phản hồi, của {app} hay của ứng dụng khác, và lý do;
- các ứng dụng khác có tiện ích mở rộng muốn cùng loại đó.

**Sao chép báo cáo** sao chép kết quả dưới dạng văn bản, chẳng hạn để báo lỗi. **Tiện ích Xem nhanh đã cài** liệt kê mọi tiện ích mở rộng trên máy Mac của bạn, ai làm ra, có đang bật không và nhận bao nhiêu loại.

## Giới thiệu

![Phần Giới thiệu, với phiên bản, nhóm Cập nhật và phần mềm của người khác](/shots/settings-about.webp "Giới thiệu")

Phiên bản của {app}, nhóm **Cập nhật** và phần mềm của người khác mà nó dùng, mỗi phần kèm giấy phép của mình.

- **Tự động kiểm tra bản cập nhật** và **Kiểm tra ngay:** xem [Cập nhật](/docs/updates/).

## Những gì bạn không thể tắt

Mật khẩu, token và khóa trong các tệp văn bản, mã nguồn và tệp cấu hình, như tệp khởi động shell (`.zshrc`), hồ sơ cấu hình và URL, luôn được che, dù công tắc bật hay tắt. Trong bản xem trước mã, **Hiện giá trị** cho thấy chúng trong một lần xem đó.

Khóa riêng tư và tệp thông tin xác thực không bao giờ được hiển thị hay vẽ ra. Không cài đặt nào thay đổi được điều đó; xem [Quyền riêng tư và bảo mật](/docs/privacy-security/).

## Cài đặt được lưu ở đâu

Trong vùng chứa nhóm ứng dụng `~/Library/Group Containers/{group}/`. Các tiện ích mở rộng đọc cài đặt mỗi lần vẽ, nên thay đổi sẽ áp dụng cho bản xem trước tiếp theo bạn mở.
