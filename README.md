# Giao Việc – PWA nội bộ

Ứng dụng PWA dùng cho nhóm khoảng 30 người, gồm quản lý, cố vấn dịch vụ và kỹ thuật viên. Ứng dụng sử dụng Supabase Auth, Postgres, Storage, Realtime và Edge Functions.

## Chức năng

- Quản lý tạo công việc, giao cho một hoặc nhiều nhân viên.
- Mỗi người được giao tự cập nhật trạng thái: chưa làm → đang làm → tạm dừng (bắt buộc ghi lý do) → hoàn thành.
- Quản lý theo dõi tiến độ riêng của từng người và lịch sử cập nhật.
- Cố vấn dịch vụ tiếp nhận xe tại vị trí được gán; lưu một ảnh báo giá hoặc phiếu kiểm tra, thông tin xe và gợi ý biển số bằng OCR.
- Quản lý phân công nhiều kỹ thuật viên cho một xe.
- Kỹ thuật viên theo dõi xe được giao và tự cập nhật tiến độ riêng.
- Thông báo đẩy trên trình duyệt/thiết bị đã cấp quyền.
- Lưu trữ hồ sơ tiếp nhận: chỉ xem xét dọn hồ sơ đã đóng đủ điều kiện sau 45 ngày; ảnh Storage được xử lý trước, sau đó mới xóa bản ghi. Hồ sơ còn kỹ thuật viên chưa hoàn thành không đủ điều kiện dọn.

## Vai trò

| Vai trò | Quyền chính |
|---|---|
| Admin | Giao việc, quản lý nhân sự/vị trí, xem toàn bộ công việc và hồ sơ xe, phân công kỹ thuật viên, đóng hồ sơ ngoại lệ |
| Cố vấn dịch vụ | Tiếp nhận xe tại vị trí được gán, xem hồ sơ do mình tiếp nhận |
| Kỹ thuật viên | Xem xe được phân công, bắt đầu/tạm dừng/tiếp tục/hoàn thành phần việc của mình |
| Nhân viên | Xem và cập nhật các công việc được giao |

Tài khoản tự đăng ký ở trạng thái chờ kích hoạt. Chỉ tài khoản Admin được phép quản lý mới kích hoạt và gán vai trò.

## Cấu trúc chính

- `index.html`: giao diện và các khu vực chức năng.
- `app.js`: đăng nhập, giao việc, tiếp nhận xe, tiến độ và đồng bộ dữ liệu.
- `styles.css`: giao diện responsive.
- `sw.js`: cache PWA và nhận thông báo đẩy.
- `manifest.webmanifest`: cấu hình cài đặt PWA.
- `supabase/migrations/`: lịch sử thay đổi cấu trúc và hàm nghiệp vụ.
- `supabase/functions/push-notifications/`: gửi Web Push.
- `supabase/functions/cleanup-vehicle-intakes/`: dọn hồ sơ đã đủ điều kiện.

## Chạy giao diện để kiểm tra

1. Cần có quyền truy cập repository và một trình duyệt hiện đại.
2. Kiểm tra `SUPABASE_URL` và khóa publishable/anon công khai trong `app.js`. Không đưa service-role key hoặc secret vào mã trình duyệt.
3. Phục vụ thư mục bằng web server tĩnh (ví dụ `python -m http.server 8000`), sau đó mở `http://localhost:8000`.
4. Đăng nhập bằng tài khoản thử nghiệm đã được Admin kích hoạt. Không dùng tài khoản Production để thử các thao tác có thể thay đổi dữ liệu.

PWA, camera và thông báo đẩy cần ngữ cảnh an toàn (HTTPS hoặc localhost). OCR cần tải được thư viện OCR từ nguồn CDN đã cấu hình trong trang.

## Kiểm thử và phát hành

- Branch phát triển hiện tại: `codex/giao-viec-technical-fixes`.
- Workflow GitHub Actions **Validate Supabase migrations** kiểm tra cú pháp JavaScript/Service Worker/Edge Functions và dựng lại database thử nghiệm để chạy regression tests.
- Không merge vào `main`, không chạy migration trên Supabase Production và không deploy Edge Functions khi chưa hoàn tất rà soát, sao lưu và có xác nhận phát hành.
- Bộ migration trên branch có 13 file: 11 migration lịch sử được khôi phục/đối chiếu với SQL Production và 2 migration bổ sung cho tiến độ riêng của kỹ thuật viên, dọn dữ liệu an toàn và tiến độ riêng từng người được giao việc. Không chạy lại 11 migration lịch sử trên Production như một đợt migration mới; cần đối chiếu migration history của dự án trước khi áp dụng hai migration bổ sung.
- Việc chạy test trên database cô lập không thay thế kiểm thử tích hợp bằng tài khoản thực tế trên môi trường staging.

### Checklist UAT trước khi sử dụng

- [ ] Admin kích hoạt tài khoản và gán đúng vai trò.
- [ ] Gán cố vấn vào từng vị trí tiếp nhận; tài khoản chỉ thấy chức năng phù hợp.
- [ ] Tạo công việc cho một người và nhiều người; kiểm tra mỗi người có trạng thái riêng.
- [ ] Thử bắt đầu, tạm dừng có lý do, tiếp tục và hoàn thành; Admin nhìn thấy tiến độ và lịch sử đúng.
- [ ] Cố vấn tải ảnh trong giới hạn, OCR gợi ý biển số, lưu và xem lại hồ sơ.
- [ ] Admin phân công/gỡ nhiều kỹ thuật viên; mỗi kỹ thuật viên chỉ thấy phần việc của mình.
- [ ] Kiểm tra Realtime khi hai thiết bị cùng mở ứng dụng.
- [ ] Cấp quyền thông báo trên hai thiết bị và xác nhận thông báo khi có giao việc.
- [ ] Kiểm tra quyền truy cập trái vai trò, tài khoản bị khóa và trường hợp mất mạng.
- [ ] Kiểm tra tác vụ lưu trữ chỉ xử lý hồ sơ đã đóng, đủ 45 ngày, có phân công và tất cả kỹ thuật viên đang được phân công đã hoàn thành.

## Nguyên tắc an toàn dữ liệu

- Không thử nghiệm xóa dữ liệu trực tiếp trên Production.
- Không đưa khóa bí mật, service-role key, token dọn dữ liệu hoặc khóa VAPID riêng tư vào Git.
- Trước phát hành phải sao lưu database, xác nhận migration history, kiểm tra cấu hình Edge Function/cron và có phương án rollback.
- Giữ riêng branch phát triển cho đến khi toàn bộ UAT và rà soát bảo mật đạt yêu cầu.
