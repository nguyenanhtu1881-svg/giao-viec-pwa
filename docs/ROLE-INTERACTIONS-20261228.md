# Yêu cầu tương tác 5 bộ phận — 28/12/2026

Đặc tả cập nhật; cần triển khai và kiểm thử trên môi trường trải nghiệm, không tự động triển khai production.

| Người cập nhật | Người nhận | Nội dung |
|---|---|---|
| CVDV | Quản lý | Xe mới tiếp nhận |
| CVDV | Quản lý, KTV | Xe gấp, giờ giao dự kiến; KTV chỉ thấy sau khi được phân công và chỉ với xe của mình |
| Quản lý | KTV | Phân công công việc |
| Quản lý | KTV | Điều động sang xe khác |
| KTV | Quản lý, CVDV | Bắt đầu, dừng, tiếp tục, hoàn thành; CVDV chỉ thấy xe mình tiếp nhận |
| CVDV | Nhân viên phụ tùng | Yêu cầu vật tư |
| Nhân viên phụ tùng | CVDV, Quản lý | Đặt hàng, giá, thời gian |
| Nhân viên phụ tùng | Thủ kho, CVDV, Quản lý | Đã mua hàng |
| Thủ kho | CVDV, Quản lý | Tình trạng xuất kho |
| Thủ kho | CVDV | Yêu cầu bổ sung báo giá |
| CVDV | Thủ kho, Quản lý | Hình ảnh báo giá bổ sung |

## Nguyên tắc
- Dữ liệu và thông báo chỉ tới đúng đối tượng được phân quyền; KTV không xem thông tin phụ tùng.
- CVDV chỉ xem xe do mình tiếp nhận; KTV chỉ xem xe được phân công còn hiệu lực.
- Cập nhật thời gian thực, không làm mất nội dung đang nhập.
- Bổ sung báo giá không ghi đè ảnh cũ.
- Khi điều động, tạm dừng công việc cũ với lý do Quản lý điều động; mỗi KTV chỉ chạy một đồng hồ.
- Kiểm thử bằng tài khoản riêng của cả 5 vai trò, gồm trường hợp không được phép xem dữ liệu.
