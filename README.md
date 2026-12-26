# Giao Việc – PWA nội bộ

Ứng dụng PWA dùng cho nhóm khoảng 30 người, gồm quản lý, cố vấn dịch vụ và kỹ thuật viên. Ứng dụng sử dụng Supabase Auth, Postgres, Storage, Realtime và Edge Functions.

## Chức năng

- Quản lý tạo công việc, giao cho một hoặc nhiều nhân viên.
- Mỗi người được giao tự cập nhật trạng thái: chưa làm → đang làm → tạm dừng (bắt buộc ghi lý do) → hoàn thành.
- Quản lý theo dõi tiến độ riêng của từng người và lịch sử cập nhật; có thể đặt tên gợi nhớ KTV riêng cho màn hình Quản lý, lưu bền vững theo từng tài khoản quản lý và không thay đổi họ tên thật.
- Cố vấn dịch vụ tiếp nhận xe tại vị trí được gán; lưu ảnh ban đầu và có thể bổ sung nhiều ảnh báo giá/phiếu sửa chữa/biển số/phiếu kiểm tra theo từng lần cập nhật. Ảnh cũ không bị ghi đè; mỗi ảnh lưu riêng thời điểm và người tải lên. OCR chỉ gợi ý biển số để CVDV đối chiếu.
- Quản lý phân công nhiều kỹ thuật viên cho một xe; tiến độ và thời gian làm được tính riêng theo từng kỹ thuật viên.
- Mỗi kỹ thuật viên có thể nhận nhiều xe nhưng chỉ được chạy đồng hồ làm việc trên một xe tại một thời điểm; xe tạm dừng không tính thời gian.
- Cố vấn dịch vụ đánh dấu xe gấp, nhập thời gian dự kiến giao xe và ghi phụ tùng còn thiếu cần mua ngoài.
- Kỹ thuật viên và quản lý nhìn thấy mức độ gấp, giờ giao dự kiến và thời gian thực làm; CVDV theo dõi tình trạng bận/rảnh.
- Nhân viên phụ tùng có màn hình riêng gồm Phụ tùng cần mua, Phụ tùng chờ khách duyệt và Đã mua hàng; có thể xác nhận mua trực tiếp hoặc gửi giá và thời gian đặt hàng để CVDV xác nhận trước khi mua. CVDV và Quản lý theo dõi trạng thái cùng lịch sử.
- Thông báo đẩy trên trình duyệt/thiết bị đã cấp quyền.
- Lưu trữ hồ sơ tiếp nhận: chỉ xem xét dọn hồ sơ đã đóng đủ điều kiện sau 90 ngày; ảnh Storage được xử lý trước, sau đó mới xóa bản ghi. Hồ sơ còn kỹ thuật viên chưa hoàn thành không đủ điều kiện dọn.

## Vai trò

| Vai trò | Quyền chính |
|---|---|
| Admin | Giao việc, quản lý nhân sự/vị trí, xem toàn bộ công việc và hồ sơ xe, phân công kỹ thuật viên, đóng hồ sơ ngoại lệ |
| Quản lý xưởng | Xem hồ sơ xe, phân công/điều động KTV, theo dõi tiến độ và lịch sử; không có quyền quản trị tài khoản hoặc đóng ngoại lệ |
| Cố vấn dịch vụ | Tiếp nhận xe tại vị trí được gán, theo dõi KTV bận/rảnh, đánh dấu xe gấp, nhập giờ giao dự kiến và phụ tùng cần mua ngoài |
| Kỹ thuật viên | Theo dõi xe trong mục Đang sửa xe; bắt đầu, tạm dừng, tiếp tục hoặc hoàn thành; xe hoàn thành chuyển sang mục riêng; mỗi lần chỉ có một xe đang chạy |
| Nhân viên phụ tùng | Xem phụ tùng cần mua, gửi giá và thời gian đặt hàng cho CVDV xác nhận hoặc đánh dấu đã mua; theo dõi hàng chờ khách duyệt và lịch sử thao tác |
| Thủ kho | Xem toàn bộ hồ sơ xe và báo giá; cập nhật độc lập tình trạng phụ tùng trong kho và tình trạng báo giá, có lịch sử người cập nhật/thời gian; không có quyền quản trị hoặc điều hành như Quản lý |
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
- `supabase/functions/login-by-username/`: ánh xạ tên tài khoản sang email nội bộ rồi xác thực bằng Supabase Auth; endpoint không trả email cho trình duyệt và giới hạn đăng nhập sai 10 lần trong cửa sổ 15 phút theo từng tên tài khoản.
- `supabase/functions/admin-reset-password/`: Admin cấp mật khẩu tạm thời cho nhân viên; mật khẩu chỉ trả về một lần và bắt buộc đổi khi đăng nhập.
- `supabase/functions/complete-password-change/`: xác nhận hoàn tất đổi mật khẩu tạm thời.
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
- Bộ migration trên branch hiện được workflow kiểm tra theo danh sách 53 phiên bản: các migration lịch sử được khôi phục/đối chiếu với SQL Production và các migration bổ sung cho tiến độ xe/nhân viên, thời gian làm việc, giới hạn một xe đang chạy trên mỗi KTV, thông tin xe gấp/phụ tùng mua ngoài và trạng thái mua theo từng phụ tùng, lưu lịch sử mua/hoàn tác theo từng món, bảo vệ phân công khỏi việc gỡ KTV khi đang làm và tuần tự hóa khóa giữa phân công với thao tác bắt đầu/dừng đồng hồ, giới hạn quyền gọi hàm quản trị is_admin() và thu hồi quyền đọc, tạo hồ sơ và thay đổi ảnh tiếp nhận của tài khoản đã bị khóa, quyền đọc hồ sơ/báo giá chỉ dành cho Thủ kho, trạng thái kho và báo giá có lịch sử, thông báo CVDV, lưu ảnh đính kèm riêng tư, lưu tên gợi nhớ KTV riêng theo từng quản lý, đăng nhập bằng tên tài khoản, yêu cầu đổi mật khẩu tạm thời do Admin cấp, giới hạn thử sai đăng nhập và thời hạn lưu trữ 90 ngày; tách dữ liệu phụ tùng mua ngoài khỏi hồ sơ xe để giới hạn quyền đọc theo vai trò và ngăn lộ dữ liệu qua Realtime. CI dựng lại PostgreSQL cô lập, áp dụng migration và chạy regression tests; không chạy lại 11 migration lịch sử trên Production như một đợt migration mới. Trước phát hành phải đối chiếu migration history thực tế và lập kế hoạch áp dụng riêng các migration bổ sung.
- Việc chạy test trên database cô lập không thay thế kiểm thử tích hợp bằng tài khoản thực tế trên môi trường staging.

### Checklist UAT trước khi sử dụng

- [ ] Đăng ký tên tài khoản hợp lệ; thử tên trùng và tên sai định dạng.
- [ ] Đăng nhập bằng tên tài khoản đúng/sai; xác nhận không hiển thị email ở màn hình đăng nhập.
- [ ] Nhập sai mật khẩu 10 lần liên tiếp; xác nhận endpoint trả trạng thái giới hạn đăng nhập và cho phép thử lại sau 15 phút; đăng nhập thành công phải xóa bộ đếm sai.
- [ ] Admin cấp lại mật khẩu; xác nhận nhân viên chỉ thấy màn hình đổi mật khẩu và không tải dữ liệu vận hành trước khi đổi.
- [ ] Đổi mật khẩu tạm thời thành công; xác nhận lần đăng nhập tiếp theo vào đúng màn hình theo vai trò.
- [ ] Admin kích hoạt tài khoản và gán đúng vai trò.
- [ ] Gán cố vấn vào từng vị trí tiếp nhận; tài khoản chỉ thấy chức năng phù hợp.
- [ ] Tạo công việc cho một người và nhiều người; kiểm tra mỗi người có trạng thái riêng.
- [ ] Thử bắt đầu, tạm dừng có lý do, tiếp tục và hoàn thành; Admin nhìn thấy tiến độ và lịch sử đúng.
- [ ] Cố vấn tải ảnh trong giới hạn, OCR gợi ý biển số, lưu và xem lại hồ sơ.
- [ ] Admin phân công/gỡ nhiều kỹ thuật viên; mỗi kỹ thuật viên chỉ thấy phần việc của mình.
- [ ] Kiểm tra Realtime khi hai thiết bị cùng mở ứng dụng.
- [ ] Kiểm tra đồng thời trên hai thiết bị: cùng một KTV thử bắt đầu hai xe gần như cùng lúc; chỉ một thao tác được phép thành công, thao tác còn lại phải nhận thông báo đang có xe khác chạy. CI hiện đã có bài kiểm thử tranh chấp thật bằng hai kết nối PostgreSQL song song trên database cô lập; vẫn cần xác nhận trải nghiệm và thông báo trên hai thiết bị thực tế trong UAT.
- [ ] Cấp quyền thông báo trên hai thiết bị và xác nhận thông báo khi có giao việc.
- [ ] Kiểm tra quyền truy cập trái vai trò, tài khoản bị khóa và trường hợp mất mạng.
- [ ] Kiểm tra tác vụ lưu trữ chỉ xử lý hồ sơ đã đóng, đủ 90 ngày, có phân công và tất cả kỹ thuật viên đang được phân công đã hoàn thành.

## Checklist UAT kho và báo giá

- [ ] Thủ kho chọn “Chưa xuất kho xong” nhưng bỏ trống ghi chú: không được lưu.
- [ ] Thủ kho cập nhật riêng trạng thái phụ tùng và báo giá; lịch sử ghi đúng người và thời điểm.
- [ ] Chọn “Chưa có báo giá”: chỉ CVDV phụ trách nhận thông báo; đánh dấu đã đọc được.
- [ ] Hai thiết bị cùng sửa một trạng thái: không ghi đè thay đổi mới; hiển thị yêu cầu tải lại.
- [ ] Cập nhật hai trường độc lập trên hai thiết bị: không làm mất dữ liệu của nhau.
- [ ] CVDV chỉ xem xe của mình; KTV không thấy ghi chú kho; Thủ kho không có quyền quản trị.
- [ ] Bổ sung nhiều ảnh báo giá trên cùng xe; ảnh cũ, thời điểm và người tải vẫn còn.

## Nguyên tắc an toàn dữ liệu

- Không thử nghiệm xóa dữ liệu trực tiếp trên Production.
- Không đưa khóa bí mật, service-role key, token dọn dữ liệu hoặc khóa VAPID riêng tư vào Git.
- Trước phát hành phải sao lưu database, xác nhận migration history, kiểm tra cấu hình Edge Function/cron và có phương án rollback.
- Giữ riêng branch phát triển cho đến khi toàn bộ UAT và rà soát bảo mật đạt yêu cầu.
