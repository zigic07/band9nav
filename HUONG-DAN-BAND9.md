# Band9Nav: hướng dẫn cài và thử trên Xiaomi Smart Band 9 + iPhone

Bản này là nhánh riêng của [blueband-map](https://github.com/LordierClaw/blueband-map) (Apache-2.0), chỉnh cho Band 9. Gồm hai phần: app iPhone (BlueBandMap 0.6.0) và app trên band (file `.rpk`, bản 0.7.0).

Hai phần phải đi cùng nhau: app iPhone 0.6.0 chỉ làm việc với RPK 0.7.0, vì cả hai cùng dùng khung hình 192×490. RPK cũ (0.6.24, 212×520) sẽ từ chối ảnh bản đồ của app mới.

## Trạng thái

| Hạng mục | Trạng thái |
|---|---|
| RPK 0.7.0, bố cục 192×490 | Bản cài lên vòng là **v47**, dùng với app iPhone bản **51** |
| App iPhone: bố cục 192×490, nhập AuthKey từ Mi Fitness | Kiểm thử tự động đạt trên GitHub Actions |
| App iPhone: tìm kiếm địa điểm | Đã chạy trên iPhone thật |
| Kết nối iPhone ↔ Band 9, xác thực, đọc pin và firmware | Đã chạy trên Band 9 thật (firmware 2.3.98) |
| BlueBandMap mở và chạy trên vòng | Ngày 25/12/2026 (firmware 2.3.98, app iPhone bản 48, RPK v41): vòng **mở được app và app đứng yên** |
| App trên vòng nhận ra iPhone, bản đồ hiện trên vòng | **Đã chạy trên vòng thật** ngày 25/12/2026 với RPK v46, nhưng vòng tự quay về mặt đồng hồ |
| Tốc độ, giới hạn, rung cảnh báo, màn hình luôn sáng, tự mở lại app | Ngày 26/12/2026 (RPK v47, app iPhone bản 50): vòng mở được app, hiện bản đồ và **có rung**. Hai chuyến đều dưới 3 phút nên **chưa biết** màn hình có sáng suốt cả chuyến không |
| App iPhone ba thẻ, bản đồ lớn, chọn tuyến, HUD khi không dẫn đường | Có từ bản 51, kiểm thử tự động trên GitHub Actions, **chưa thử trên máy thật** |
| Vùng an toàn ở hai đầu bo tròn của màn hình | Ước lượng theo hình học từ Band 10, chưa đo trên Band 9 thật |

## Bước 1: cài RPK lên Band 9 (làm trước, không cần dựng app)

1. Band 9 đã ghép trong Mi Fitness trên iPhone.
2. Cài **AstroBox** từ App Store.
3. Tải RPK: vào tab **Actions** của repo → **Band package checks** → lần chạy mới nhất **có dấu xanh** → artifact `band9-rpk-v47` (cần đăng nhập GitHub), giải nén được hai file `.rpk`. Dùng `bluebandmap-band9-v47.rpk`. File `bluebandmap-band9-v48-du-phong.rpk` là bản dự phòng, không giữ sáng và không rung, chỉ dùng khi vòng không mở được v47. Chép file sang iPhone bằng iCloud Drive, AirDrop hoặc cáp, lưu vào ứng dụng Tệp.
4. Band chỉ nhận một phiên tại một thời điểm: nếu app iPhone BlueBandMap đang nối với vòng, bấm **Ngắt** ở thẻ **Đồng hồ** trước, rồi đóng hẳn BlueBandMap và Mi Fitness. Trong AstroBox: thêm thiết bị (đăng nhập tài khoản Xiaomi để lấy thiết bị và AuthKey) và kết nối band. Nếu trên vòng đã có BlueBandMap thì **gỡ bản cũ trước**, vì mỗi lần dựng RPK được ký bằng một chứng chỉ mới. Sau đó chọn cài file `.rpk`.
5. AstroBox báo **Installed successfully** là xong. Nếu trước đó đã cài bản khác, mở app iPhone, ở thẻ **Đồng hồ** bấm nút ba chấm rồi chọn **Đặt lại vân tay app** một lần trước khi kết nối. Trên Band 9 ghép với iPhone, biểu tượng app cài thêm bị ẩn khỏi danh sách ứng dụng, nên đừng tìm nó trên vòng. App iPhone sẽ tự mở BlueBandMap trên vòng khi kết nối (bước 6).
6. Nếu vòng không mở được v47, bấm **Kích hoạt app trên vòng** trước (bước 6, mục 3). Vẫn không mở thì cài đè bản dự phòng v48 lên, không cần gỡ và không cần **Đặt lại vân tay app**, rồi kết nối và kích hoạt lại một lần. Vẫn không được thì gỡ ra, cài lại v46 rồi chọn **Đặt lại vân tay app** một lần. App iPhone bản 51 vẫn chạy với v46 theo bố cục cũ.

Nếu bước này thất bại thì dừng lại và báo lỗi hiển thị, vì các bước sau phụ thuộc vào nó.

## Bước 2: dựng app iPhone bằng GitHub Actions (không cần máy Mac)

1. Tạo một repo **công khai** trên GitHub (repo công khai được dùng máy macOS miễn phí) và đẩy thư mục `band9nav` lên nhánh `main`.
2. Vào tab **Actions**, bật workflow nếu được hỏi. Khi đẩy mã, các workflow liên quan tự chạy:
   - **Band 9 IPA**: chỉ dựng file cài, xong trong vài phút. Có thể bấm **Run workflow** để chạy lại.
   - **iOS checks**: chạy toàn bộ kiểm thử trên máy mô phỏng iPhone, sau đó cũng dựng file cài bằng cùng lệnh với **Band 9 IPA**.
   - **Band package checks**: kiểm thử app trên vòng và dựng RPK cho Band 9.
   - **Repository checks**: kiểm thử gói Swift, RPK và các kiểm tra khác trên Linux.
3. Khi **Band 9 IPA** chạy xong, tải artifact `band9nav-ipa`, giải nén được `Band9Nav-unsigned.ipa`. Nếu **Band 9 IPA** đỏ mà **iOS checks** của cùng commit xanh, tải artifact `blueband-map-ios-…` ở **iOS checks**, giải nén được `BlueBandMap-unsigned.ipa`. Hai file dùng như nhau.

Nếu một workflow báo đỏ, hãy chép phần log lỗi (dòng có chữ `error:`) để sửa. Chỉ khi **Band 9 IPA** và **iOS checks** cùng đỏ thì mới chưa có file IPA; **Band package checks** đỏ nghĩa là chưa có file RPK. Các trường hợp đỏ khác vẫn có file cài nhưng cần xem kiểm thử nào sai. Nếu chú thích ghi `The job was not acquired by Runner` thì GitHub đang thiếu máy macOS, còn `Swift packages: Not downloaded` là GitHub tạm từ chối tải thư viện. Cả hai đều không phải lỗi mã nguồn: đợi một lúc rồi bấm **Re-run failed jobs**.

Không đưa AuthKey, khóa Vietmap hay file `manifest.sqlite` lên repo. Các khóa chỉ nhập trong app.

## Bước 3: cài IPA lên iPhone

1. Cài **Sideloadly** trên Windows (cần iTunes bản tải từ apple.com).
2. Cắm iPhone, kéo file IPA vào Sideloadly, đăng nhập Apple ID, bấm Start.
3. Trên iPhone: Cài đặt → Cài đặt chung → Quản lý VPN & Thiết bị → tin cậy Apple ID; bật Chế độ nhà phát triển trong Quyền riêng tư & Bảo mật.
4. Mở BlueBandMap: ô **Phiên bản** ở thẻ **Đồng hồ** phải ghi `0.6.0 (51)`. Nếu app không có ba thẻ ở cạnh dưới thì đó là bản cũ.

Apple ID miễn phí: app hết hạn sau 7 ngày, cài lại bằng Sideloadly là dùng tiếp (dữ liệu giữ nguyên).

## Bước 4: cấu hình trong app

1. Mở BlueBandMap → thẻ **Cài đặt**.
2. **Khóa vòng (AuthKey)**: bấm **Nhập từ thư mục Mi Fitness** → chọn *Trên iPhone → Mi Fitness* → Mở. Nếu có nhiều khóa, chọn dòng có tên band của bạn. Cách dự phòng: dán 32 ký tự hex lấy từ AstroBox.
3. **Khóa bản đồ Vietmap**: dán hai khóa của tài khoản Vietmap. TileMap key để vẽ bản đồ; Service/API key để tìm đường và tìm kiếm địa điểm.
4. **Phương tiện**: chọn xe máy hoặc ô tô. Vietmap chưa có tuyến cho người đi bộ và xe đạp.

Mục **Hướng dẫn kết nối** trong app đánh dấu những bước đã xong.

## Bước 5: chọn điểm đến và tuyến

1. Mở thẻ **Dẫn đường**, bấm ô **Tìm điểm đến** ở trên bản đồ.
2. Gõ tên hoặc địa chỉ (từ 2 ký tự), ví dụ “chợ Bến Thành” hoặc “197 Trần Phú”. App chờ bạn ngừng gõ khoảng 0,3 giây rồi mới hỏi Vietmap.
3. Chạm một kết quả. App lấy tọa độ của nơi đó, đặt làm điểm đến rồi tìm đường.
4. App hiện tối đa ba tuyến, trên bản đồ và ở khung bên dưới. Chạm một tuyến để chọn; tuyến đang chọn có màu xanh. Vietmap có khi chỉ trả về một tuyến.

Khi đã có GPS, kết quả gần bạn được xếp trước và có ghi khoảng cách. Lần đầu mở tìm kiếm, iPhone có thể hỏi quyền vị trí.

Mỗi lần hỏi gợi ý, chọn kết quả và tìm đường đều tính vào hạn mức Vietmap, kể cả các ô bản đồ hiện trên iPhone. Nếu app báo lỗi 423, khóa đang dùng không phải Service key hoặc đã hết hạn mức; lỗi 401 là khóa sai.

Cũng có thể gõ hoặc dán tọa độ ở mục **Nhập tọa độ** cuối màn hình tìm kiếm.

Kéo bản đồ bằng ngón tay để xem chỗ khác; nút tròn có mũi tên đưa bản đồ về vị trí của bạn. Khi đang dẫn đường, bản đồ xoay theo hướng đi và tự về vị trí của bạn sau 15 giây.

## Bước 6: kết nối và thử

1. **Đóng hẳn Mi Fitness, AstroBox và G Navigation** (band chỉ nhận một phiên tại một thời điểm).
2. Trong app iPhone, thẻ **Đồng hồ**: **Kết nối** → chọn Band 9. App iPhone tự ra lệnh mở BlueBandMap trên vòng. Lần đầu app sẽ ghi nhớ dấu vân tay RPK.
3. Nếu vòng không mở BlueBandMap: thoát app đang mở trên vòng (ví dụ G Navigation) để vòng về mặt đồng hồ, bấm nút ba chấm ở thẻ **Đồng hồ**, chọn **Kích hoạt app trên vòng** và để iPhone cạnh vòng khoảng 10–15 giây. App ngắt kết nối, xác thực một lần như máy Android, rồi tự nối lại như iPhone và mở BlueBandMap. Trong lúc đó vòng báo mất kết nối là bình thường.
4. Những lần sau thử **Mở app trên vòng** trước, cũng trong nút ba chấm. Chỉ kích hoạt lại khi vòng không mở, ví dụ sau khi cài RPK mới.
5. Trên vòng, màn “ĐANG CHỜ KẾT NỐI…” phải đổi thành “CHỜ LỆNH TỪ IPHONE…” trong khoảng 3 giây. Nếu không đổi, chụp ảnh màn hình vòng **và xuất log ngay, trước khi tắt app iPhone**; cách làm ở mục dưới.
6. Ở thẻ **Dẫn đường**, bấm **Bắt đầu dẫn đường** và kiểm tra bản đồ trên vòng. Nếu app trên vòng đã bị đóng, nút này mở lại nó trước.
7. Dòng nhỏ ở khung dưới bản đồ cho biết vòng đang hiện gì. Nếu dòng đó ghi **Vòng đang hiện chữ, không có bản đồ** thì bấm **Hiện bản đồ** ngay bên cạnh. Thẻ **Đồng hồ** có hình vẽ lại màn hình vòng.

Khi vòng vẫn chờ kết nối, dòng chữ trắng dưới số phiên bản cho biết vòng đã nhận được gì, ví dụ `mở 0 · hỏi không có · tin 0 · gửi ok`:

| Chữ | Nghĩa |
|---|---|
| `mở` | Số lần vòng báo iPhone đã kết nối |
| `hỏi` | Vòng trả lời gì khi app hỏi trạng thái kết nối: `…` là chưa trả lời, `không có` là vòng thiếu chức năng này, `2` là chưa kết nối, `lỗi` kèm mã là vòng báo lỗi khi được hỏi |
| `tin` | Số tin nhận được từ iPhone |
| `gửi` | Lần gửi gần nhất sang iPhone: `ok` hoặc mã lỗi (`1006` là chưa kết nối, `204` là hết giờ) |
| `đóng`, `lỗi` | Mã của lần mất kết nối hoặc lỗi gần nhất |

Dấu `?` nghĩa là vòng không cho biết mã hoặc trả lời khác tài liệu. Dòng `không mở được kênh` nghĩa là vòng không cho app mở kênh liên lạc với iPhone.

Nếu vòng không mở app hoặc vẫn chờ kết nối, xuất log ngay sau khi thử: **Cài đặt → Nhật ký và kiểm tra → Export debug log → Log tóm tắt (.txt)**. Phần `bandLog` ghi từng lần xác thực, danh sách app vòng trả về, lệnh mở đã gửi, lý do nếu bị từ chối và lúc mất kết nối. Log không chứa khóa nào, nhưng có tên các app cài thêm trên vòng, vị trí và tên đường của hai chuyến gần nhất.

Khi gửi log, hãy nén trước: trong ứng dụng **Tệp**, nhấn giữ file → **Nén**, rồi gửi file `.zip`. File `.txt` tải về từ Zalo Web từng chỉ còn 1.025 byte đầu, mất phần quan trọng.

Đừng tắt app iPhone trước khi lưu log, vì log mất khi app đóng. Nếu không lưu được file, mở **Debug log vòng** ở cùng trang đó và chụp màn hình. Trong log có dòng `rx 1/26` nghĩa là một app khác, thường là Mi Fitness, đang chen vào kết nối: đóng hẳn app đó rồi thử lại.

Ghi lại để chỉnh tiếp:

- Màn hình vòng có sáng suốt lúc dẫn đường không. Nếu tắt thì sau bao lâu, và lúc đó vòng hiện gì.
- Giờ ở trên cùng, biển giới hạn và ô tốc độ bên trái, chữ ở thanh dưới có bị góc bo tròn cắt không.
- Biển báo và ô tốc độ đã đủ to để liếc qua là đọc được chưa.
- Vòng có rung trước chỗ rẽ và khi vượt tốc độ không, rung có đủ mạnh không.
- Pin vòng giảm bao nhiêu phần trăm sau 30 phút dẫn đường.

## Bước 7: màn hình vòng, tốc độ và rung

Cần RPK v47. Mở thẻ **Đồng hồ → Giao diện** để chỉnh; giới hạn và báo rẽ cũng có trong thẻ **Cài đặt**. Thay đổi có tác dụng ngay, kể cả khi đang dẫn đường.

| Mục | Ý nghĩa | Mặc định |
|---|---|---|
| Bản đồ / Chữ | **Bản đồ**, hoặc **Chữ**: không có bản đồ, chữ to hơn và đỡ tốn pin | Bản đồ |
| Nền bản đồ | Tối, sáng, hoặc theo ngày đêm (sáng từ 6 đến 18 giờ). Bản đồ trên iPhone đổi theo | Sáng |
| Biển báo | Cỡ **To** hoặc **Vừa**, viền đỏ hoặc xám, ẩn hoặc hiện giới hạn và tốc độ | To, viền đỏ |
| Màn hình vòng luôn sáng | Màn hình vòng không tự tắt cho tới khi bạn bấm dừng hoặc đến nơi. Hao pin nhanh hơn | Bật |
| Tự mở lại app trên vòng | Vòng quay về mặt đồng hồ thì iPhone mở lại app sau khoảng 10 giây. Muốn thoát hẳn thì thoát lần nữa trong vòng một phút | Bật |
| Mức giới hạn tự đặt | App **chưa biết giới hạn của từng đường**, nên biển chỉ hiện số bạn đặt. Hãy luôn theo biển báo thật | 50 km/h |
| Ngưỡng cảnh báo | Vượt giới hạn bao nhiêu thì ô tốc độ chuyển đỏ. Vượt liên tục 3 giây thì vòng rung ba nhịp | 5 km/h |
| Hiệu chỉnh tốc độ GPS | Cộng hoặc trừ cho khớp đồng hồ xe | 0 |
| Rung trước chỗ rẽ | Vòng rung hai nhịp trước mỗi chỗ rẽ | 200 m |
| HUD khi không dẫn đường | Công tắc ở thẻ **Đồng hồ**. Vòng hiện bản đồ, tốc độ và giới hạn cả khi chưa có điểm đến; hao pin của vòng và iPhone hơn | Tắt |

Bật **HUD khi không dẫn đường** lúc app iPhone đang mở; sau đó khóa iPhone vẫn chạy tiếp. Đứng yên 10 phút thì màn hình vòng được phép tắt, đi tiếp thì sáng lại. Khi tắt công tắc, vòng hiện “ĐÃ DỪNG DẪN ĐƯỜNG”.

Thử trước khi đi đường:

1. Ở thẻ **Đồng hồ**, mở **Rung thử** và bấm cả hai nút. Không thấy rung thì xem vòng có đang bật Không làm phiền hoặc tắt rung không.
2. Trên vòng, tạm đặt thời gian sáng màn hình ngắn lại, ví dụ 10 giây; nếu để 30 phút thì không biết được app có tự giữ sáng hay không. Ra chỗ thoáng ngoài trời, bắt đầu dẫn đường rồi để yên 5 phút. Màn hình phải sáng suốt và ô tốc độ là 0. Trong nhà ô tốc độ có thể là `--`, hoặc vòng chỉ hiện “GPS YẾU, ĐANG CHỜ…”; khi đó chỉ xem màn hình có sáng suốt không.
3. Đặt giới hạn 5 km/h, ngưỡng 0, rồi đi bộ nhanh cho tới khi ô tốc độ hiện từ 5 trở lên. Ô tốc độ phải chuyển đỏ và vòng rung ba nhịp sau 3 giây. Nhớ đặt lại giới hạn sau khi thử.

Tắt chế độ tiết kiệm pin của vòng khi dẫn đường, vì chế độ này ngắt Bluetooth. Khi đang lái xe, đừng bấm iPhone hay vòng.

## Lưu ý

- Ghép lại hoặc đặt lại band sẽ đổi AuthKey, cần nhập lại.
- Khi BlueBandMap đang giữ kết nối, Mi Fitness không đồng bộ được; bấm **Ngắt** trong app rồi mở Mi Fitness.
- Sau khi cài RPK mới, nếu app báo “Fingerprint RPK đã thay đổi” thì bấm **Đặt lại vân tay app** ngay trong thông báo rồi kết nối lại.
- Nếu lần trước app bị đóng lúc đang mở bản đồ, thẻ **Dẫn đường** không tự mở bản đồ nữa mà hỏi trước. Tìm đường và dẫn đường trên vòng vẫn dùng được khi không mở bản đồ đó.

## Thay đổi so với bản gốc

- **Màn hình 192×490 (Band 9)** thay cho 212×520 (Band 10), ở cả RPK và app iPhone: kích thước khung hình, vị trí dấu định vị (96, 353), vùng an toàn `BandDisplaySafeMask.smartBand9Estimate`, lưới ô bản đồ 128 px (8 ô thay vì 10), phần đầu chỉ dẫn và dòng ghi nguồn bản đồ. Phiên bản: RPK 0.7.0 (mã nguồn 40, bản cài lên vòng 47), iOS 0.6.0 (51).
- **Tìm kiếm địa điểm**: `packages/BlueBandKit/Sources/BlueBandMapCore/VietmapPlaceSearch.swift` (Vietmap Autocomplete v4 và Place v4), `apps/ios/App/PlaceSearchView.swift`, cùng phần nối trong `AppModel.swift`.
- **Nhập AuthKey từ Mi Fitness**: `apps/ios/Adapters/MiFitness/MiFitnessKeyReader.swift` (phỏng theo Freeband, MIT; xem `THIRD_PARTY_NOTICES.md`), nút nhập trong `KeysView.swift`.
- Đổi nhãn “Band 10” thành “Band 9” trong app iPhone và màn hình chờ của RPK.
- **Tự mở app trên vòng** (lệnh 20/0 rồi 20/4, giống ứng dụng chính thức): `BandSession.launchApplication()`, nút “Mở app trên vòng”; xem `docs/adr/0024-phone-launches-band-app.md`.
- **Kích hoạt app trên vòng** (xác thực một lần như máy Android) và phần `bandLog` trong Debug log: `BandSession.visitAsAndroid()`, `BandLog.swift`; xem `docs/adr/0025-android-visit-before-launch.md`.
- **App trên vòng nhận ra iPhone bằng nhiều dấu hiệu** và tự hỏi iPhone mỗi 2 giây khi đang chờ; xem `docs/adr/0026-band-page-recognises-the-phone.md`.
- **Màn hình luôn sáng, tốc độ, giới hạn, rung cảnh báo và tự mở lại app**; xem `docs/adr/0027-band-display-and-lit-screen.md` và `docs/protocol/band-display-v1.md`.
- **App iPhone ba thẻ, bản đồ lớn và chọn tuyến**: `WatchTab.swift`, `NavigateTab.swift`, `SettingsTab.swift`, `VietmapMapView.swift`; xem `docs/adr/0029-interactive-map-and-route-choice.md`.
- **Bản đồ và tốc độ trên vòng khi không dẫn đường**; xem `docs/adr/0028-band-display-without-a-route.md`.
- **RPK cho vòng thật** dựng bằng aiot-toolkit 1.1.4: `apps/band/scripts/build-band9-rpk.sh`, kèm bước kiểm tra file đã đóng gói và một bản dự phòng.
- Thêm `.github/workflows/band9-ipa.yml`: dựng IPA chưa ký, không chạy bộ kiểm thử mô phỏng.
- Kiểm thử đi kèm đã được sửa theo kích thước mới và bổ sung cho các phần thêm vào.

## Việc tiếp theo (sau khi thử thiết bị thật)

1. Đo lại vùng an toàn hai đầu bo tròn trên Band 9 thật và chỉnh vị trí chữ nếu bị cắt.
2. Nhận điểm đến chia sẻ từ Google Maps.
3. Đo pin khi màn hình luôn sáng rồi tối ưu.
4. Giới hạn tốc độ theo từng đường: dữ liệu mở của OpenStreetMap ở Việt Nam còn thiếu nhiều, chỉ nên dùng thêm bên cạnh số tự đặt.
