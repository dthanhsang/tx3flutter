# Commal Tools (Flutter - Unified Android & iOS)

Dự án **Commal Tools** viết bằng Flutter với giao diện đồng bộ phong cách **iOS** trên cả Android lẫn iOS, dùng **1 repo duy nhất** để push 1 lần và build song song **APK + IPA** trên Codemagic.

## Cấu trúc thư mục
- `codemagic.yaml`: 2 workflow tự động (`android-debug` và `ios-unsigned`). Khi repo chưa có thư mục `android/` hoặc `ios/`, Codemagic tự gọi `flutter create`, chép cấu hình Firebase + keystore và build.
- `lib/`: Toàn bộ mã nguồn Flutter/Dart (theme iOS, Auth, Kết nối, Lệnh, Tiện ích, Lắp đặt / Danh sách / Kho / Nhóm, Sao lưu, Giới thiệu).
- `native_config/`: Chứa sẵn `google-services.json`, `GoogleService-Info.plist` và `dts-debug.keystore`.
- `native_bridge/`: Giữ nguyên toàn bộ lõi ADB / AirDroid / NetworkScanner / LocationService Kotlin & Swift từ bản native cũ để nối qua `MethodChannel('com.dts.commal_tools/adb')`.

## Đưa lên GitHub & Build Codemagic
1. Giải nén toàn bộ file này vào **1 repo GitHub mới** (ví dụ `commal-tools-flutter`).
2. Kết nối repo với Codemagic → chọn `codemagic.yaml`.
3. Chạy `Commal Tools - Android Debug APK` và `Commal Tools - iOS Unsigned IPA` song song.

## Bản quyền
Giữ nguyên bản quyền: `© 2026 DTS@2026`.
