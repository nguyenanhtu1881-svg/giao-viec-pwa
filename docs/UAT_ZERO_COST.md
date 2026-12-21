# Hướng dẫn UAT miễn phí – Giao Việc

Tài liệu này dùng để kiểm thử nghiệp vụ trước khi phát hành. Chỉ chạy trên một Supabase project thử nghiệm riêng, không chứa dữ liệu khách hàng thật. Không dùng project Production hoặc project đang vận hành xưởng để thử nghiệm.

## 1. Nguyên tắc an toàn
- Không tạo Supabase Branch trả phí.
- Không chạy migration hoặc thử thao tác xóa trên Production.
- Không đưa service-role key, JWT, mật khẩu hoặc VAPID private key vào GitHub hay gửi trong nhóm chat.
- Dùng tài khoản thử nghiệm riêng cho từng vai trò; chỉ cấp quyền tối thiểu cần thiết.
- Nếu chưa có project Supabase thử nghiệm riêng, dừng ở kiểm thử giao diện tĩnh và CI. Không dùng project hiện tại thay thế.

## 2. Chuẩn bị tài khoản
Tạo các tài khoản thử nghiệm và nhờ Admin kích hoạt/gán vai trò:

| Tài khoản | Vai trò | Mục đích |
|---|---|---|
| UAT-ADMIN | Admin | Kích hoạt tài khoản, phân công KTV, theo dõi tiến độ |
| UAT-CVDV-1 | Cố vấn dịch vụ | Tiếp nhận xe, cập nhật xe gấp, giờ giao, phụ tùng |
| UAT-KTV-A | Kỹ thuật viên | Nhận nhiều xe, chạy/dừng/tiếp tục đồng hồ |
| UAT-KTV-B | Kỹ thuật viên | Kiểm tra phân công nhiều KTV trên cùng xe |
| UAT-PHUTUNG | Nhân viên phụ tùng | Xác nhận từng món phụ tùng mua ngoài |
| UAT-THUKHO | Thủ kho | Xem toàn bộ hồ sơ xe/báo giá; cập nhật độc lập tình trạng phụ tùng trong kho và báo giá |

Dùng tên/biển số giả, ví dụ 50H-00123, không nhập thông tin khách hàng thật.

## 3. Kịch bản kiểm thử
Đánh dấu từng mục sau khi thực hiện trên điện thoại hoặc máy tính. Ghi lại kết quả thực tế, thiết bị và thời điểm nếu có lỗi.

### A. Tài khoản và phân quyền
- [ ] Mở app lần đầu: màn hình đăng nhập và đăng ký hiển thị rõ ràng.
- [ ] Đăng ký chỉ yêu cầu họ tên, tên tài khoản không dấu, mật khẩu, vị trí công việc và CAPTCHA dạng ảnh; không yêu cầu email hoặc số điện thoại người dùng.
- [ ] CAPTCHA ảnh đổi được khi tải lại; nhập sai hoặc bỏ trống CAPTCHA thì không tạo tài khoản.
- [ ] Đăng ký mới phải chọn đúng vị trí công việc: CVDV, KTV, Nhân viên phụ tùng, Thủ kho hoặc Quản lý xưởng.
- [ ] Hồ sơ mới lưu vị trí đã chọn nhưng vẫn ở trạng thái chưa kích hoạt; người dùng chưa vào được màn hình nghiệp vụ.
- [ ] Admin nhìn thấy vị trí người đăng ký đã chọn, kiểm tra/điều chỉnh vị trí rồi mới kích hoạt tài khoản.
- [ ] Đăng ký vị trí Quản lý không tự cấp quyền Admin; chỉ Admin chính được chủ động duyệt quyền Admin riêng nếu tài khoản thực sự cần điều hành hệ thống.
- [ ] Với tài khoản chọn Quản lý nhưng chưa được cấp quyền Admin, danh sách duyệt hiển thị nhắc nhở phân biệt vị trí công việc và quyền điều hành hệ thống.
- [ ] Sau khi được duyệt, đăng nhập từng tài khoản và xác nhận chỉ màn hình đúng vị trí được hiển thị; không thấy các khu vực của bộ phận khác.
- [ ] Admin kích hoạt và gán đúng vai trò: tài khoản chỉ thấy màn hình tương ứng.
- [ ] Tài khoản vị trí Quản lý đã được duyệt chỉ thấy màn hình điều phối xưởng; xem được xe, KTV và lịch sử nhưng không thấy quản trị nhân sự/cấu hình hoặc nút đóng ngoại lệ.
- [ ] Quản lý phân công KTV; khi điều động KTV đang làm xe khác, hệ thống yêu cầu xác nhận, tự tạm dừng xe cũ và ghi đúng lý do “Quản lý điều động”; Admin vẫn giữ quyền quản trị riêng.
- [ ] Admin reset mật khẩu: chỉ cấp mật khẩu tạm thời một lần, không xem được mật khẩu cũ; người dùng buộc đổi mật khẩu trước khi vào màn hình nghiệp vụ.
- [ ] Thử đăng nhập sai 10 lần liên tiếp cùng tên tài khoản: bị giới hạn 15 phút; đăng nhập đúng sau khi hết hạn hoạt động bình thường.
- [ ] Khóa một tài khoản đang đăng nhập: thao tác tiếp theo bị từ chối; đăng nhập lại không thành công.
- [ ] Tài khoản kho không xem được màn hình CVDV/KTV và không truy cập trực tiếp dữ liệu tiếp nhận.

### B. Tiếp nhận xe và OCR
- [ ] CVDV được gán vị trí tiếp nhận có thể tạo hồ sơ; người chưa được gán vị trí không thể gửi hồ sơ.
- [ ] Ảnh JPG/PNG/WebP hợp lệ, dung lượng không quá 8 MB được chấp nhận.
- [ ] Ảnh sai định dạng hoặc vượt giới hạn bị từ chối và có thông báo dễ hiểu.
- [ ] OCR gợi ý biển số; CVDV có thể sửa biển số trước khi lưu.
- [ ] Đổi ảnh sau khi OCR: kết quả OCR cũ không bị lưu nhầm vào hồ sơ mới.
- [ ] Mất mạng khi gửi: tải lại lịch sử trước khi gửi lại để tránh tạo hồ sơ trùng.
- [ ] Admin xem được ảnh và thông tin tiếp nhận sau khi lưu.
- [ ] CVDV tải nhiều ảnh báo giá cập nhật cho cùng một xe: ảnh cũ vẫn còn, không bị ghi đè; từng ảnh hiển thị đúng ngày giờ và người tải lên.
- [ ] Hai tài khoản CVDV khác nhau: mỗi tài khoản chỉ xem được hồ sơ xe do chính mình tiếp nhận; không thể mở hồ sơ/ảnh của CVDV còn lại.

### C. Phân công và đồng hồ KTV
- [ ] Admin phân công hai KTV cho cùng một xe; mỗi KTV thấy phần việc của mình.
- [ ] KTV-A được giao nhiều xe; chỉ một xe được chạy đồng hồ tại một thời điểm.
- [ ] Bắt đầu xe 1, sau đó thử bắt đầu xe 2 trên thiết bị khác: xe 2 phải bị từ chối nếu xe 1 vẫn đang chạy.
- [ ] Tạm dừng không nhập lý do: thao tác không được lưu.
- [ ] Tạm dừng có lý do, tiếp tục và hoàn thành: thời gian làm cộng dồn đúng, thời gian tạm dừng không bị tính.
- [ ] KTV-B bắt đầu công việc của mình không làm thay đổi đồng hồ KTV-A.
- [ ] Admin xem được tiến độ và lịch sử bắt đầu/tạm dừng/tiếp tục/hoàn thành.
- [ ] Không thể gỡ KTV đang có đồng hồ chạy hoặc làm mất lịch sử thao tác.

### D. Màn hình CVDV
- [ ] CVDV nhìn thấy trạng thái rảnh/bận/tạm dừng/đã nhận việc của KTV.
- [ ] Bật/tắt cờ Xe gấp và lưu thành công.
- [ ] Nhập thời gian dự kiến giao xe; KTV và quản lý nhìn thấy đúng thời gian.
- [ ] Nhập danh sách phụ tùng mua ngoài, mỗi phụ tùng một dòng.
- [ ] Sửa danh sách nhưng giữ lại một món đã mua: trạng thái món đó vẫn được giữ.

### E. Màn hình Nhân viên phụ tùng
- [ ] Kho chỉ thấy xe còn phụ tùng mua ngoài chưa được xác nhận đã mua.
- [ ] Với từng yêu cầu mua ngoài, Nhân viên phụ tùng có thể chọn “Đặt hàng” và ghi nhận thời điểm đặt cùng giá đặt hàng.
- [ ] Nhân viên phụ tùng có thể chọn “Đã mua hàng”; trạng thái đặt hàng/đã mua được phân biệt rõ và lưu lịch sử người cập nhật, thời điểm.
- [ ] Mỗi phụ tùng có nút xác nhận riêng; xác nhận một món không tự xác nhận các món còn lại.
- [ ] CVDV và quản lý nhìn thấy trạng thái Đã mua hàng.
- [ ] Hoàn tác xác nhận nhầm: món hàng quay lại trạng thái chờ mua.
- [ ] Khi tất cả phụ tùng đã mua, xe rời danh sách chờ mua của Nhân viên phụ tùng nhưng CVDV vẫn xem được trạng thái.

### E1. Màn hình Thủ kho
- [ ] Thủ kho xem được toàn bộ hồ sơ xe và các phiên bản báo giá, nhưng không thấy chức năng quản trị tài khoản hoặc điều hành/phân công như Quản lý.
- [ ] Thủ kho cập nhật tình trạng phụ tùng trong kho và tình trạng báo giá ở hai trường độc lập.
- [ ] Lịch sử mỗi lần cập nhật thể hiện đúng nội dung, người cập nhật và thời điểm; thay đổi một trường không làm thay đổi trường còn lại.
- [ ] Chỉ thay đổi tình trạng báo giá không làm mất hoặc thay đổi tình trạng phụ tùng và ghi chú thiếu hàng đã lưu.
- [ ] Hai tài khoản Thủ kho cùng mở một xe: người lưu sau phải nhận cảnh báo xung đột, không được ghi đè dữ liệu mới; có thể bỏ bản nháp và tải trạng thái mới.
- [ ] Thủ kho không thể sửa, xóa hoặc thay thế ảnh/báo giá đã được CVDV tải lên.

### F. Đồng bộ, thiết bị và thông báo
- [ ] Hai thiết bị cùng mở một hồ sơ: thay đổi trạng thái được cập nhật sau Realtime.
- [ ] Đưa ứng dụng xuống nền rồi mở lại: dữ liệu được tải lại đúng.
- [ ] Ngắt mạng rồi kết nối lại: dữ liệu được đồng bộ, không nhân đôi thao tác.
- [ ] Cấp quyền thông báo và thử giao việc: thiết bị nhận thông báo; nếu không nhận, giao việc vẫn được lưu và giao diện báo rõ.
- [ ] Nếu trước đó đã chặn thông báo trong trình duyệt: nút bật thông báo hướng dẫn mở cài đặt quyền của trang web, chuyển Thông báo sang Cho phép, rồi đồng bộ lại thành công.
- [ ] Đăng xuất tài khoản A rồi đăng nhập B trên cùng thiết bị: không còn hiển thị dữ liệu của A.

### G. Lưu trữ 90 ngày
- [ ] Chỉ kiểm tra bằng dữ liệu giả trong môi trường thử nghiệm.
- [ ] Hồ sơ chưa đóng hoặc còn KTV chưa hoàn thành không bị dọn.
- [ ] Hồ sơ đóng chưa đủ 90 ngày không bị dọn.
- [ ] Chỉ hồ sơ đủ điều kiện mới được xử lý; xác nhận ảnh Storage và bản ghi DB được xử lý theo đúng thứ tự an toàn.
- [ ] Không chạy thử tác vụ dọn dữ liệu trên Production.

## 4. Ghi nhận lỗi
Với mỗi lỗi, ghi: mã kịch bản; vai trò đang đăng nhập; thiết bị/trình duyệt; các bước tái hiện; kết quả mong đợi và thực tế; ảnh chụp màn hình đã che email, biển số và thông tin cá nhân.

## 5. Điều kiện đề nghị phát hành
1. Tất cả kịch bản quan trọng về phân quyền, đồng hồ KTV, phụ tùng và lưu trữ đều đạt.
2. Không còn lỗi nghiêm trọng hoặc lỗi có nguy cơ sai dữ liệu.
3. Đã đối chiếu đủ 44 phiên bản migration trên nhánh phát triển với migration history thực tế; không chạy lại 11 migration lịch sử như migration mới và có kế hoạch riêng cho các migration bổ sung.
4. Đã sao lưu, chuẩn bị phương án rollback và xác nhận cấu hình Edge Functions/Storage/Realtime.
5. Chủ dự án phê duyệt rõ việc triển khai Production.

CI xanh chỉ xác nhận kiểm thử tự động trong môi trường cô lập; không thay thế UAT và không tự động cho phép phát hành.