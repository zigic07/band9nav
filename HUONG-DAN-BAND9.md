# Band9Nav: hướng dẫn cài và thử trên Xiaomi Smart Band 9 + iPhone

Bản này là nhánh riêng của [blueband-map](https://github.com/LordierClaw/blueband-map) (Apache-2.0), chỉnh cho Band 9. Gồm hai phần: app iPhone (BlueBandMap 0.6.0) và app trên band (file `.rpk`, bản 0.7.0).

Hai phần phải đi cùng nhau: app iPhone 0.6.0 chỉ làm việc với RPK 0.7.0, vì cả hai cùng dùng khung hình 192×490. RPK cũ (0.6.24, 212×520) sẽ từ chối ảnh bản đồ của app mới.

## Trạng thái

| Hạng mục | Trạng thái |
|---|---|
| RPK 0.7.0, bố cục 192×490 | Dựng được, 69/69 kiểm thử đạt trên máy tính |
| App iPhone: bố cục 192×490, nhập AuthKey từ Mi Fitness | Kiểm thử tự động đạt trên GitHub Actions |
| App iPhone: tìm kiếm địa điểm | Đã chạy trên iPhone thật |
| Kết nối iPhone ↔ Band 9, xác thực, đọc pin và firmware | Đã chạy trên Band 9 thật (firmware 2.3.98) |
| BlueBandMap mở và chạy trên vòng | Log ngày 25/12/2026 (firmware 2.3.98, app iPhone bản 47, RPK thử v42) cho thấy vòng **đã mở được app** sau lệnh mở. Chưa xác nhận app đứng yên trên màn hình, và chưa thử lại RPK 0.7.0 đầy đủ |
| Dẫn đường trên vòng | **Chưa thử được**, vì phải mở được app trước |
| Vùng an toàn ở hai đầu bo tròn của màn hình | Ước lượng theo hình học từ Band 10, chưa đo trên Band 9 thật |

## Bước 1: cài RPK lên Band 9 (làm trước, không cần dựng app)

1. Band 9 đã ghép trong Mi Fitness trên iPhone.
2. Cài **AstroBox** từ App Store.
3. Chép file `release/band9nav-0.7.0.rpk` (nằm cạnh thư mục `band9nav`) sang iPhone bằng iCloud Drive, AirDrop hoặc cáp, lưu vào ứng dụng Tệp.
4. Trong AstroBox: thêm thiết bị (đăng nhập tài khoản Xiaomi để lấy thiết bị và AuthKey), kết nối band, chọn cài file `.rpk`.
5. AstroBox báo **Installed successfully** là xong. Trên Band 9 ghép với iPhone, biểu tượng app cài thêm bị ẩn khỏi danh sách ứng dụng, nên đừng tìm nó trên vòng. App iPhone sẽ tự mở BlueBandMap trên vòng khi kết nối (bước 6).

Nếu bước này thất bại thì dừng lại và báo lỗi hiển thị, vì các bước sau phụ thuộc vào nó.

## Bước 2: dựng app iPhone bằng GitHub Actions (không cần máy Mac)

1. Tạo một repo **công khai** trên GitHub (repo công khai được dùng máy macOS miễn phí) và đẩy thư mục `band9nav` lên nhánh `main`.
2. Vào tab **Actions**, bật workflow nếu được hỏi. Khi đẩy mã, ba workflow tự chạy:
   - **Band 9 IPA**: chỉ dựng file cài, xong trong vài phút. Có thể bấm **Run workflow** để chạy lại.
   - **iOS checks**: biên dịch và chạy toàn bộ kiểm thử trên máy mô phỏng iPhone.
   - **Repository checks**: kiểm thử gói Swift, RPK và các kiểm tra khác trên Linux.
3. Khi **Band 9 IPA** chạy xong, tải artifact `band9nav-ipa`, giải nén được `Band9Nav-unsigned.ipa`.

Nếu một workflow báo đỏ, hãy chép phần log lỗi (dòng có chữ `error:`) để sửa. **Band 9 IPA** đỏ nghĩa là chưa có file cài; hai workflow còn lại đỏ thì vẫn có file cài nhưng cần xem kiểm thử nào sai. Nếu chú thích ghi `Swift packages: Not downloaded` thì GitHub đang tạm từ chối tải thư viện, không phải lỗi mã nguồn: đợi một lúc rồi bấm **Re-run failed jobs**.

Không đưa AuthKey, khóa Vietmap hay file `manifest.sqlite` lên repo. Các khóa chỉ nhập trong app.

## Bước 3: cài IPA lên iPhone

1. Cài **Sideloadly** trên Windows (cần iTunes bản tải từ apple.com).
2. Cắm iPhone, kéo file IPA vào Sideloadly, đăng nhập Apple ID, bấm Start.
3. Trên iPhone: Cài đặt → Cài đặt chung → Quản lý VPN & Thiết bị → tin cậy Apple ID; bật Chế độ nhà phát triển trong Quyền riêng tư & Bảo mật.

Apple ID miễn phí: app hết hạn sau 7 ngày, cài lại bằng Sideloadly là dùng tiếp (dữ liệu giữ nguyên).

## Bước 4: cấu hình trong app

1. Mở BlueBandMap → **Cấu hình**.
2. **AuthKey**: bấm **Nhập từ thư mục Mi Fitness** → chọn *Trên iPhone → Mi Fitness* → Mở. Nếu có nhiều khóa, chọn dòng có tên band của bạn. Cách dự phòng: dán 32 ký tự hex lấy từ AstroBox.
3. **Vietmap TileMap key** và **Service/API key**: dán hai khóa của tài khoản Vietmap. TileMap key để vẽ bản đồ; Service key để tìm đường và tìm kiếm địa điểm.

## Bước 5: chọn điểm đến

1. Ở màn hình chính, mục **Điểm đến**, bấm **Tìm địa điểm**.
2. Gõ tên hoặc địa chỉ (từ 2 ký tự), ví dụ “chợ Bến Thành” hoặc “197 Trần Phú”. App chờ bạn ngừng gõ khoảng 0,3 giây rồi mới hỏi Vietmap.
3. Chạm một kết quả. App lấy tọa độ của nơi đó, lưu làm điểm đến và đóng màn hình tìm kiếm.

Khi đã có GPS, kết quả gần bạn được xếp trước và có ghi khoảng cách. Lần đầu mở tìm kiếm, iPhone có thể hỏi quyền vị trí.

Mỗi lần hỏi gợi ý và mỗi lần chọn kết quả tính là một lượt trong hạn mức Vietmap. Nếu app báo lỗi 423, khóa đang dùng không phải Service key hoặc đã hết hạn mức; lỗi 401 là khóa sai.

Vẫn có thể nhập tọa độ trực tiếp trong **Cấu hình → Điểm đến** khi cần.

## Bước 6: kết nối và thử

1. **Đóng hẳn Mi Fitness, AstroBox và G Navigation** (band chỉ nhận một phiên tại một thời điểm).
2. Trong app iPhone: **Kết nối** → chọn Band 9. App iPhone tự ra lệnh mở BlueBandMap trên vòng. Lần đầu app sẽ ghi nhớ dấu vân tay RPK.
3. Nếu vòng không mở BlueBandMap: thoát app đang mở trên vòng (ví dụ G Navigation) để vòng về mặt đồng hồ, bấm **Kích hoạt app trên vòng** ở mục RPK trust và để iPhone cạnh vòng khoảng 10–15 giây. App ngắt kết nối, xác thực một lần như máy Android, rồi tự nối lại như iPhone và mở BlueBandMap. Trong lúc đó vòng báo mất kết nối là bình thường.
4. Những lần sau thử **Mở app trên vòng** trước. Chỉ kích hoạt lại khi vòng không mở, ví dụ sau khi cài RPK mới.
5. Bấm **Bắt đầu điều hướng** và kiểm tra bản đồ trên band. Nếu app trên vòng đã bị đóng, nút này mở lại nó trước.

Nếu vẫn không mở được, xuất log ngay sau khi thử: **Export debug log** → **Log tóm tắt (.txt)**. Phần `bandLog` ghi từng lần xác thực, danh sách app vòng trả về, lệnh mở đã gửi, lý do nếu bị từ chối và lúc mất kết nối. Log không chứa AuthKey, nhưng có tên các app cài thêm trên vòng.

Khi gửi log, hãy nén trước: trong ứng dụng **Tệp**, nhấn giữ file → **Nén**, rồi gửi file `.zip`. File `.txt` tải về từ Zalo Web từng chỉ còn 1.025 byte đầu, mất phần quan trọng.

Đừng tắt app iPhone trước khi lưu log, vì log mất khi app đóng. Nếu không lưu được file, mở **Debug log vòng** ngay bên dưới nút đó và chụp màn hình. Trong log có dòng `rx 1/26` nghĩa là một app khác, thường là Mi Fitness, đang chen vào kết nối: đóng hẳn app đó rồi thử lại.

Ghi lại để chỉnh tiếp:

- Band có hiện bản đồ kín màn hình không, còn dải đen ở đáy hay không.
- Mũi tên rẽ, khoảng cách và tên đường ở đầu màn hình có bị góc bo tròn cắt không.
- Dấu vị trí của bạn (gần đáy) và dòng “© Vietmap” có nằm trọn trong màn hình không.
- Chữ có đọc được khi đang đi không.

## Lưu ý

- Ghép lại hoặc đặt lại band sẽ đổi AuthKey, cần nhập lại.
- Khi BlueBandMap đang giữ kết nối, Mi Fitness không đồng bộ được; ngắt kết nối trong app rồi mở Mi Fitness.
- Sau khi cài RPK mới, nếu app báo “Fingerprint RPK đã thay đổi” thì bấm **Reset trusted fingerprint** ở màn hình chính rồi kết nối lại.

## Thay đổi so với bản gốc

- **Màn hình 192×490 (Band 9)** thay cho 212×520 (Band 10), ở cả RPK và app iPhone: kích thước khung hình, vị trí dấu định vị (96, 353), vùng an toàn `BandDisplaySafeMask.smartBand9Estimate`, lưới ô bản đồ 128 px (8 ô thay vì 10), phần đầu chỉ dẫn và dòng ghi nguồn bản đồ. Phiên bản: RPK 0.7.0 (40), iOS 0.6.0 (48).
- **Tìm kiếm địa điểm**: `packages/BlueBandKit/Sources/BlueBandMapCore/VietmapPlaceSearch.swift` (Vietmap Autocomplete v4 và Place v4), `apps/ios/App/PlaceSearchView.swift`, cùng phần nối trong `AppModel.swift` và `ContentView.swift`.
- **Nhập AuthKey từ Mi Fitness**: `apps/ios/Adapters/MiFitness/MiFitnessKeyReader.swift` (phỏng theo Freeband, MIT; xem `THIRD_PARTY_NOTICES.md`), nút nhập trong `ConfigView.swift`.
- Đổi nhãn “Band 10” thành “Band 9” trong app iPhone và màn hình chờ của RPK.
- **Tự mở app trên vòng** (lệnh 20/0 rồi 20/4, giống ứng dụng chính thức): `BandSession.launchApplication()`, nút “Mở app trên vòng”; xem `docs/adr/0024-phone-launches-band-app.md`.
- **Kích hoạt app trên vòng** (xác thực một lần như máy Android) và phần `bandLog` trong Debug log: `BandSession.visitAsAndroid()`, `BandLog.swift`; xem `docs/adr/0025-android-visit-before-launch.md`.
- Thêm `.github/workflows/band9-ipa.yml`: dựng IPA chưa ký, không chạy bộ kiểm thử mô phỏng.
- Kiểm thử đi kèm đã được sửa theo kích thước mới và bổ sung cho các phần thêm vào.

## Việc tiếp theo (sau khi thử thiết bị thật)

1. Đo lại vùng an toàn hai đầu bo tròn trên Band 9 thật và chỉnh vị trí chữ nếu bị cắt.
2. Nhận điểm đến chia sẻ từ Google Maps.
3. Tối ưu pin.
