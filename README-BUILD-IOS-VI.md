# Live Studio — bản iOS (Capacitor + HaishinKit)

Mã nguồn này dựng ra app iOS có cùng giao diện với bản Android: camera + micro → H.264/AAC → RTMP/RTMPS,
ghép banner / chữ chạy / bảng điểm / logo vào video phát đi.

## Đã sửa trong bản 1.1.0

| Lỗi bạn báo | Nguyên nhân | Cách xử lý |
|---|---|---|
| Bấm phát không lên mạng xã hội | Key/URL dán chung một ô bị tách sai; thiếu phản hồi ping/ack nên máy chủ ngắt phiên; lỗi bị nuốt mất | Tách URL + Key tự động (YouTube/Facebook/RTMP riêng), thêm phản hồi ping + ack, báo đúng mã lỗi máy chủ trả về |
| Bấm phát thì mất camera | Ứng dụng nhả camera cho pipeline native nhưng không mở lại | Xem trước được khôi phục sau khi dừng hoặc khi kết nối thất bại; đổi camera trước/sau ngay khi đang phát |
| Bật mic không được, không có tiếng | Máy không cho thu stereo (nhiều máy chỉ hỗ trợ mono) và lỗi micro làm hỏng cả phiên phát | Tự dò cấu hình micro phù hợp; micro lỗi thì vẫn phát hình; bật/tắt tiếng ngay khi đang live |
| Chèn logo không mở được thư viện | iOS dùng bộ chọn ảnh của hệ thống | Bộ chọn ảnh hoạt động sẵn trong WKWebView, đã thêm mô tả quyền thư viện ảnh |

## Yêu cầu

- macOS có **Xcode 15 trở lên**
- **Node.js 20+**, **CocoaPods** (`sudo gem install cocoapods`)
- Tài khoản Apple Developer (để cài lên iPhone thật)

## Build bằng Xcode trên Mac

```bash
cd LiveStudio-iOS
npm install
npx cap add ios
npx cap sync ios
```

Mở `ios/App/Podfile`, đảm bảo dòng đầu là:

```ruby
platform :ios, '15.0'
```

Rồi cài thư viện native:

```bash
cd ios/App
pod install
cd ../..
```

Thêm 3 quyền vào `ios/App/App/Info.plist` (nếu chưa có):

```xml
<key>NSCameraUsageDescription</key>
<string>Live Studio cần quyền Camera để phát trực tiếp.</string>
<key>NSMicrophoneUsageDescription</key>
<string>Live Studio cần quyền Micro để phát âm thanh trực tiếp.</string>
<key>NSPhotoLibraryUsageDescription</key>
<string>Live Studio cần truy cập thư viện ảnh để chèn logo vào video.</string>
```

Mở project và chạy:

```bash
npx cap open ios
```

Trong Xcode: chọn team ký (Signing & Capabilities) → chọn iPhone của bạn → bấm Run.

## Build tự động bằng Codemagic

1. Đưa thư mục này lên một repo Git (GitHub/GitLab/Bitbucket).
2. Trên Codemagic chọn repo đó — file `codemagic.yaml` đã có sẵn workflow `ios-unsigned`.
3. Build xong sẽ có `LiveStudio-unsigned.ipa` trong mục artifacts.

Lưu ý: IPA không ký chỉ dùng để kiểm tra build. Muốn cài lên máy thật, bật code signing
trong Codemagic (Apple Developer account) hoặc chạy trực tiếp từ Xcode.

## Cấu trúc

```
LiveStudio-iOS/
├── www/                          # giao diện (giống bản Android)
│   ├── index.html
│   ├── app-bridge.js             # cầu nối native dùng chung Android + iOS
│   └── ...
├── native/rtmp-publisher/
│   ├── ios/RtmpPublisherPlugin.swift   # plugin native: camera, micro, RTMP
│   ├── SucstudioliveRtmpPublisher.podspec
│   └── package.json
├── capacitor.config.ts
├── package.json
└── codemagic.yaml
```

## Giới hạn đã biết

- Trong lúc đang phát, iOS không đẩy khung hình xem trước về giao diện (HaishinKit giữ camera),
  nên khung xem trước đứng ở khung cuối và hiện nhãn “ĐANG PHÁT”. Video gửi lên máy chủ vẫn đủ hình + tiếng.
- Bản iOS chỉ dùng H.264 + AAC (không có H.265).
- Đồng hồ mức âm lượng micro trên iOS không nhảy theo âm thanh thật (HaishinKit không cung cấp mức tín hiệu).
