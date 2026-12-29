# Final 2 — Kế hoạch tối ưu hiệu suất
Giữ nguyên giao diện và nghiệp vụ Final 1. Chỉ làm trên nhánh staging; không thay đổi Production hoặc dữ liệu thật khi chưa được phép.

1. Cập nhật từng phần thay đổi, giữ vị trí cuộn, hồ sơ mở và dữ liệu đang nhập.
2. Tải dữ liệu theo nhu cầu, phân trang lịch sử, không bỏ sót xe đang xử lý; chỉ tải ảnh, báo giá và lịch sử chi tiết khi mở.
3. Gộp và loại bỏ truy vấn trùng, tránh các lượt đồng bộ chồng nhau.
6. Đồng bộ nền không làm gián đoạn thao tác; xử lý mất mạng và kết nối lại.
7. Đo truy vấn Supabase, tối ưu trường dữ liệu, chỉ mục và truy vấn sau khi kiểm tra; không thay đổi dữ liệu thật.
8. Mục tiêu đo kiểm: phản hồi nút <100 ms, danh sách <1 giây, chuyển tab <300 ms trong điều kiện thử nghiệm xác định; không nhấp nháy, không mất nội dung đang nhập. Đây là mục tiêu, chưa phải kết quả.
