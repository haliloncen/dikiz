---
title: Quyền riêng tư và bảo mật
description: "{app} đọc gì, không bao giờ làm gì, và giữ bí mật khỏi tầm mắt ra sao."
section: app
order: 2
---

Xem nhanh mở những tệp bạn chưa mở, đôi khi là những tệp bạn vừa tải về. {app} được xây dựng để việc xem một tệp luôn an toàn.

## Mạng: chỉ việc kiểm tra bản cập nhật

Các tiện ích mở rộng của {app} chạy trong sandbox của Apple và không bao giờ tải gì từ internet: Mermaid, công thức và sơ đồ được vẽ bằng mã bên trong ứng dụng. Ba tiện ích mở rộng (Markdown, Diagram và Media) có quyền kết nối mạng ra ngoài của Apple chỉ vì WebKit, thứ vẽ các trang của chúng, không thể khởi động các tiến trình hỗ trợ nếu thiếu quyền đó. Mọi yêu cầu từ các trang này đều bị chặn bởi một danh sách quy tắc nội dung và một Content-Security-Policy, nên không có gì được tải về.

Bản thân ứng dụng chỉ gửi một loại yêu cầu: mỗi ngày một lần khi đang mở, ứng dụng hỏi `dikiz.halil.works` xem có phiên bản mới không, và tải bản cập nhật từ các bản phát hành của dự án trên GitHub. Như mọi lần kiểm tra bản cập nhật, yêu cầu này cho máy chủ biết phiên bản {app} và phiên bản macOS bạn đang dùng, và không nói gì về tệp của bạn. Bạn có thể tắt việc kiểm tra này; xem [Cập nhật](/docs/updates/). {app} không có phân tích và không gửi gì khác đi đâu cả.

## Không gì trong tệp được chạy

- Script trong tệp Markdown, HTML và SVG không chạy; chỉ có mã vẽ của chính {app} chạy.
- Tệp XML không tải định nghĩa hay thực thể bên ngoài.
- Tệp nén chỉ được đọc, không bao giờ được giải nén xuống đĩa, và không gì bên trong được mở bằng ứng dụng khác.
- Tệp nhị phân được đọc như dữ liệu: kiến trúc và thư viện được liệt kê, nhưng không mã nào được nạp.

## Tệp bí mật không bao giờ được hiển thị

Trước khi hiển thị bất kỳ văn bản nào, {app} kiểm tra xem tệp có chứa bí mật không, dựa vào nội dung và tên tệp:

- khóa riêng tư (khóa PEM, OpenSSH và PuTTY), và các tệp có tên như `id_rsa` hay `id_ed25519`;
- tệp `kubeconfig` có khóa máy khách hoặc token;
- thông tin xác thực AWS, tệp `.netrc`, `.pgpass` và `.htpasswd`;
- tệp `.key`, `.p8`, `.p12` và `.pem` chứa khóa riêng tư.

Với những tệp này, bản xem trước chỉ hiện một thẻ cho biết nội dung không được hiển thị, và không có hình thu nhỏ nào được vẽ. Không thể tắt điều này.

Việc kiểm tra bao trùm mọi thứ bản xem trước hiển thị, không chỉ phần đầu tệp: phần cuối của một tệp nhật ký dài, một tệp bên trong tệp nén, các phần được giải mã của một kho lưu trữ web hay notebook, và văn bản của một sơ đồ.

## Giá trị bị ẩn

- Tệp `.env` và các tệp mẫu như `.env.example` hiển thị các khóa, còn giá trị bị ẩn cho đến khi bạn bấm **Hiện giá trị**. Bạn có thể thay đổi điều này trong [Cài đặt](/docs/settings/).
- Cookie trong tệp HAR, mật khẩu trong hồ sơ cấu hình và khóa trong tệp VPN cũng bị ẩn.
- Tệp kê khai Kubernetes Secret và các tệp có tên như `secrets.yaml` hiển thị các khóa, còn mọi giá trị đều bị ẩn; giá trị mật khẩu, token và khóa API trong các tệp YAML, JSON, TOML và INI khác cũng bị ẩn theo cách đó. **Hiện giá trị** sẽ cho thấy chúng.
- Trong mọi tệp văn bản, mã nguồn và tệp cấu hình khác, kể cả tệp khởi động shell như `.zshrc`, danh sách thuộc tính, Markdown và tệp bên trong kho nén, các định dạng token đã biết (như token GitHub, Slack, Stripe và khóa truy cập AWS), mật khẩu trong URL và giá trị của các biến có tên như mật khẩu hay token luôn bị ẩn, bất kể cài đặt. Trong bản xem trước mã, **Hiện giá trị** cho thấy chúng trong một lần xem đó.

## Khi macOS hiển thị tệp

Một số loại vẫn do các tiện ích mở rộng của chính Apple đảm nhận: macOS giữ bản xem trước của `.txt`, `.csv` và `.svg`, và thường cả hình thu nhỏ của `.py`, `.md`, `.json` và `.log` (xem [Hình thu nhỏ trong Finder](/docs/thumbnails/)). Những gì Apple hiển thị nằm ngoài sự bảo vệ của {app}: khóa riêng tư trong một tệp như vậy có thể xuất hiện trong bản xem trước hoặc biểu tượng của nó, và bản xem trước SVG của Apple có thể tải hình ảnh và kiểu dáng từ internet.

## Tệp nén giở trò

Bản xem trước tệp nén cảnh báo về các mục có `../` hoặc đường dẫn tuyệt đối, tên có ký tự viết từ phải sang trái, và tệp nén sẽ phình to vượt xa kích thước của nó khi giải nén. Tệp nén lồng trong tệp nén chỉ được mở tối đa hai cấp, và mọi danh sách đều có giới hạn về thời gian, số mục và số byte.

## Nhật ký

{app} chỉ ghi vào nhật ký hệ thống những gì giúp tìm lỗi, chẳng hạn một bản xem trước mất bao lâu. Đường dẫn và nội dung tệp được đánh dấu là riêng tư, nên chúng không xuất hiện trong nhật ký bạn chia sẻ.
