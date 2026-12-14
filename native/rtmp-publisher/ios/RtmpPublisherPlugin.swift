import Foundation
import AVFoundation
import UIKit
import VideoToolbox
import Capacitor
import HaishinKit

/**
 * Native RTMP publisher for Live Studio (iOS).
 *
 * v1.1 fixes carried over from the Android build:
 *  - accepts both "url + key" and one combined publish URL,
 *  - a microphone failure no longer aborts the broadcast (video keeps publishing),
 *  - microphone mute/unmute and front/back camera switching work while live,
 *  - reports the real RTMP status code when a server refuses the stream,
 *  - a stopped session cleans up completely so the WebView preview can reopen the camera.
 */
@objc(RtmpPublisherPlugin)
public class RtmpPublisherPlugin: CAPPlugin, CAPBridgedPlugin {

    public let identifier = "RtmpPublisherPlugin"
    public let jsName = "RtmpPublisher"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "start", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "stop", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "updateOverlay", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "getCapabilities", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "isAudioReady", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "setMicMuted", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "switchCamera", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "getMicLevel", returnType: CAPPluginReturnPromise)
    ]

    private var connection: RTMPConnection?
    private var stream: RTMPStream?
    private var pendingCall: CAPPluginCall?
    private var streamKey: String?
    private var overlayObject: ImageScreenObject?
    private var isStarting = false
    private var micMuted = false
    private var audioAttached = false
    private var currentPosition: AVCaptureDevice.Position = .front
    private var outputSize = CGSize(width: 1080, height: 1920)

    // MARK: - Public API

    @objc func start(_ call: CAPPluginCall) {
        let parsed = RtmpTarget.parse(url: call.getString("url") ?? "", key: call.getString("key") ?? "")
        guard let url = parsed.url, parsed.isValid else {
            call.reject("Địa chỉ RTMP chưa hợp lệ. Ví dụ: rtmp://a.rtmp.youtube.com/live2", "INVALID_RTMP_URL")
            return
        }
        guard let key = parsed.key, !key.isEmpty else {
            call.reject("Thiếu Stream Key.", "MISSING_STREAM_KEY")
            return
        }
        guard !isStarting, connection == nil else {
            call.reject("Đang có phiên phát hoặc đang khởi động.", "PUBLISHER_BUSY")
            return
        }

        let video = call.getObject("video") ?? [:]
        let width = (video["width"] as? Int) ?? 1080
        let height = (video["height"] as? Int) ?? 1920
        let fps = (video["fps"] as? Int) ?? 30
        let bitrate = (video["bitrate"] as? Int) ?? 4_000_000

        pendingCall = call
        streamKey = key
        isStarting = true
        micMuted = false
        audioAttached = false
        outputSize = CGSize(width: width, height: height)
        currentPosition = (call.getString("cameraFacing") ?? "user") == "environment" ? .back : .front

        AVCaptureDevice.requestAccess(for: .video) { [weak self] videoAllowed in
            guard let self else { return }
            guard videoAllowed else {
                DispatchQueue.main.async {
                    self.fail("Bạn cần cấp quyền Camera để phát trực tiếp.", code: "PERMISSION_DENIED")
                }
                return
            }
            AVCaptureDevice.requestAccess(for: .audio) { audioAllowed in
                DispatchQueue.main.async {
                    self.startEngine(url: url, key: key, width: width, height: height,
                                     fps: fps, bitrate: bitrate, audioAllowed: audioAllowed,
                                     overlay: call.getObject("overlay"))
                }
            }
        }
    }

    @objc func stop(_ call: CAPPluginCall) {
        cleanup(rejectPending: false)
        call.resolve(["state": "stopped", "message": "Đã kết thúc phiên phát."])
    }

    @objc func updateOverlay(_ call: CAPPluginCall) {
        guard let stream else {
            call.reject("Chưa có phiên phát để cập nhật overlay.", "NOT_LIVE")
            return
        }
        applyOverlay(call.getObject("overlay"), to: stream,
                     width: Int(outputSize.width), height: Int(outputSize.height))
        call.resolve()
    }

    @objc func getCapabilities(_ call: CAPPluginCall) {
        call.resolve([
            "h264": true,
            "hevc": false,
            "rtmp": true,
            "rtmps": true,
            "overlay": true,
            "native": true,
            "preview": false,
            "platform": "ios",
            "version": "1.1.0"
        ])
    }

    @objc func isAudioReady(_ call: CAPPluginCall) {
        call.resolve(["ready": audioAttached, "muted": micMuted])
    }

    @objc func getMicLevel(_ call: CAPPluginCall) {
        call.resolve(["level": 0.0])
    }

    @objc func setMicMuted(_ call: CAPPluginCall) {
        guard let stream else {
            call.reject("Chưa bắt đầu phát.", "NOT_LIVE")
            return
        }
        let muted = call.getBool("muted") ?? false
        if muted {
            stream.attachAudio(nil)
            micMuted = true
            call.resolve(["message": "Đã tắt tiếng micro trên luồng phát.", "audioReady": false, "muted": true])
            return
        }
        guard let mic = AVCaptureDevice.default(for: .audio) else {
            call.reject("Không tìm thấy micro trên thiết bị.", "MICROPHONE_NOT_FOUND")
            return
        }
        stream.attachAudio(mic) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    self.audioAttached = false
                    call.reject("Không mở được micro: \(error.localizedDescription)", "MICROPHONE_ATTACH_FAILED")
                } else {
                    self.audioAttached = true
                    self.micMuted = false
                    call.resolve(["message": "Đã bật tiếng micro trên luồng phát.", "audioReady": true, "muted": false])
                }
            }
        }
    }

    @objc func switchCamera(_ call: CAPPluginCall) {
        guard let stream else {
            call.reject("Chưa bắt đầu phát.", "NOT_LIVE")
            return
        }
        let target: AVCaptureDevice.Position = currentPosition == .front ? .back : .front
        guard let device = Self.cameraDevice(for: target) else {
            call.reject("Không tìm thấy camera để chuyển.", "CAMERA_NOT_FOUND")
            return
        }
        currentPosition = target
        stream.attachCamera(device) { _, error in
            DispatchQueue.main.async {
                if let error {
                    call.reject("Không đổi được camera: \(error.localizedDescription)", "CAMERA_SWITCH_FAILED")
                } else {
                    call.resolve(["message": target == .front ? "Đã chuyển sang camera trước." : "Đã chuyển sang camera sau."])
                }
            }
        }
    }

    // MARK: - Engine

    private func startEngine(url: String, key: String, width: Int, height: Int,
                             fps: Int, bitrate: Int, audioAllowed: Bool, overlay: JSObject?) {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .videoRecording,
                                    options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
        } catch {
            NSLog("LiveStudio: audio session error \(error.localizedDescription)")
        }

        guard let camera = Self.cameraDevice(for: currentPosition) else {
            fail("Không tìm thấy camera phù hợp trên thiết bị.", code: "CAMERA_NOT_FOUND")
            return
        }

        let conn = RTMPConnection()
        let rtmp = RTMPStream(connection: conn)

        rtmp.videoOrientation = height > width ? .portrait : .landscapeRight
        rtmp.frameRate = Float64(fps)
        rtmp.videoSettings = VideoCodecSettings(
            videoSize: CGSize(width: width, height: height),
            bitRate: bitrate,
            profileLevel: kVTProfileLevel_H264_Baseline_3_1 as String,
            scalingMode: .trim,
            bitRateMode: .average,
            maxKeyFrameIntervalDuration: 2,
            allowFrameReordering: false,
            isHardwareEncoderEnabled: true
        )
        var audioSettings = AudioCodecSettings.default
        audioSettings.bitRate = 96_000
        rtmp.audioSettings = audioSettings
        rtmp.videoMixerSettings.mode = .offscreen
        rtmp.screen.size = CGSize(width: width, height: height)
        rtmp.screen.startRunning()

        connection = conn
        stream = rtmp
        overlayObject = nil
        applyOverlay(overlay, to: rtmp, width: width, height: height)

        conn.addEventListener(.rtmpStatus, selector: #selector(rtmpStatusHandler), observer: self)
        rtmp.addEventListener(.rtmpStatus, selector: #selector(rtmpStatusHandler), observer: self)

        rtmp.attachCamera(camera) { [weak self] _, error in
            guard let self else { return }
            DispatchQueue.main.async {
                if let error {
                    self.fail("Không mở được camera: \(error.localizedDescription)", code: "CAMERA_ATTACH_FAILED")
                    return
                }
                if audioAllowed {
                    self.attachAudio()
                }
                conn.connect(url)
            }
        }
    }

    private func attachAudio() {
        guard let stream else { return }
        guard let mic = AVCaptureDevice.default(for: .audio) else {
            audioAttached = false
            return
        }
        stream.attachAudio(mic) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.audioAttached = (error == nil)
                if let error {
                    NSLog("LiveStudio: microphone error \(error.localizedDescription)")
                }
            }
        }
    }

    @objc private func rtmpStatusHandler(_ notification: Notification) {
        let event = Event.from(notification)
        guard let info = event.data as? ASObject, let code = info["code"] as? String else { return }
        DispatchQueue.main.async { [weak self] in
            self?.handleStatus(code, info: info)
        }
    }

    private func handleStatus(_ code: String, info: ASObject) {
        switch code {
        case "NetConnection.Connect.Success":
            guard let key = streamKey else {
                fail("Mất Stream Key trong phiên khởi động.", code: "MISSING_STREAM_KEY")
                return
            }
            stream?.publish(key)

        case "NetStream.Publish.Start":
            guard let call = pendingCall else { return }
            pendingCall = nil
            isStarting = false
            let message = audioAttached
                ? "Máy chủ RTMP đã chấp nhận phiên phát (H.264 + AAC)."
                : "Đang phát hình ảnh, nhưng CHƯA có tiếng: micro chưa mở được. Nhấn nút Mic để thử lại."
            call.resolve(["state": "live", "codec": "h264", "message": message])

        case "NetConnection.Connect.Closed", "NetConnection.Connect.Failed",
             "NetConnection.Connect.Rejected", "NetConnection.Connect.AppShutdown":
            if pendingCall != nil {
                fail("Máy chủ RTMP từ chối hoặc đóng kết nối: \(code)", code: code)
            } else {
                notifyDisconnected("Kết nối RTMP đã bị đóng (\(code)).")
            }

        case "NetStream.Publish.BadName":
            if pendingCall != nil {
                fail("Stream Key bị từ chối (BadName). Kiểm tra lại địa chỉ RTMP và Stream Key.", code: code)
            } else {
                notifyDisconnected("Stream Key bị từ chối (BadName).")
            }

        case "NetStream.Publish.Failed", "NetStream.Publish.Denied":
            if pendingCall != nil {
                fail("Máy chủ RTMP từ chối phát (\(code)).", code: code)
            } else {
                notifyDisconnected("Máy chủ đã dừng phiên phát (\(code)).")
            }

        case "NetStream.Publish.Stop", "NetStream.Unpublish.Success":
            notifyDisconnected("Máy chủ đã kết thúc phiên phát.")

        default:
            NSLog("LiveStudio: rtmp status \(code)")
        }
    }

    private func notifyDisconnected(_ message: String) {
        notifyListeners("rtmpStatus", data: ["state": "disconnected", "message": message])
        cleanup(rejectPending: false)
    }

    // MARK: - Overlay rendering

    private func applyOverlay(_ data: JSObject?, to stream: RTMPStream, width: Int, height: Int) {
        guard let data, let cgImage = renderOverlay(data, width: width, height: height) else { return }
        if let existing = overlayObject {
            existing.cgImage = cgImage
            return
        }
        let image = ImageScreenObject()
        image.cgImage = cgImage
        image.size = CGSize(width: width, height: height)
        do {
            try stream.screen.addChild(image)
            overlayObject = image
        } catch {
            NSLog("LiveStudio: overlay error \(error.localizedDescription)")
        }
    }

    private func renderOverlay(_ data: JSObject, width: Int, height: Int) -> CGImage? {
        let size = CGSize(width: width, height: height)
        let portrait = height > width
        let logicalWidth: CGFloat = portrait ? 1080 : 1920
        let logicalHeight: CGFloat = portrait ? 1920 : 1080
        let sx = CGFloat(width) / logicalWidth
        let sy = CGFloat(height) / logicalHeight
        let scale = min(sx, sy)

        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            let cg = context.cgContext
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
                CGRect(x: x * sx, y: y * sy, width: w * sx, height: h * sy)
            }
            func drawText(_ value: String, _ x: CGFloat, _ y: CGFloat, _ fontSize: CGFloat, _ color: UIColor = .white) {
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.boldSystemFont(ofSize: fontSize * scale),
                    .foregroundColor: color
                ]
                (value as NSString).draw(at: CGPoint(x: x * sx, y: y * sy), withAttributes: attributes)
            }

            if let banner = data["banner"] as? JSObject, (banner["enabled"] as? Bool) == true {
                let color = UIColor(hexString: banner["backgroundColor"] as? String ?? "#2563eb")
                cg.setFillColor(color.cgColor)
                cg.fill(rect(60, 60, logicalWidth - 120, 150))
                drawText(banner["title"] as? String ?? "LIVESTREAM TRỰC TIẾP", 90, 80, 48)
                drawText(banner["subtitle"] as? String ?? "", 90, 145, 30, UIColor(white: 0.92, alpha: 1))
            }

            if let score = data["scoreboard"] as? JSObject, (score["enabled"] as? Bool) == true {
                cg.setFillColor(UIColor.black.withAlphaComponent(0.82).cgColor)
                cg.fill(rect(logicalWidth * 0.18, 230, logicalWidth * 0.64, 110))
                let left = "\(score["teamA"] as? String ?? "ĐỘI A")  \(score["scoreA"] as? Int ?? 0)"
                let right = "\(score["scoreB"] as? Int ?? 0)  \(score["teamB"] as? String ?? "ĐỘI B")"
                drawText(left, logicalWidth * 0.22, 265, 32)
                drawText(right, logicalWidth * 0.52, 265, 32)
            }

            if let ticker = data["ticker"] as? JSObject, (ticker["enabled"] as? Bool) == true {
                cg.setFillColor(UIColor.black.withAlphaComponent(0.85).cgColor)
                cg.fill(rect(0, logicalHeight - 110, logicalWidth, 110))
                drawText(ticker["text"] as? String ?? "", 40, logicalHeight - 85, 36, UIColor(red: 0.98, green: 0.75, blue: 0.14, alpha: 1))
            }

            if let logo = data["logo"] as? JSObject,
               let dataURI = logo["dataUrl"] as? String,
               let comma = dataURI.firstIndex(of: ","),
               let bytes = Data(base64Encoded: String(dataURI[dataURI.index(after: comma)...])),
               let logoImage = UIImage(data: bytes) {
                let maxSide: CGFloat = 200 * scale
                let ratio = min(maxSide / max(logoImage.size.width, 1), maxSide / max(logoImage.size.height, 1), 1)
                let logoWidth = logoImage.size.width * ratio
                let logoHeight = logoImage.size.height * ratio
                let position = logo["position"] as? String ?? "top-right"
                let x: CGFloat = position.contains("left") ? 40 * sx : CGFloat(width) - logoWidth - 40 * sx
                let y: CGFloat = position.contains("bottom") ? CGFloat(height) - logoHeight - 130 * sy : 240 * sy
                logoImage.draw(in: CGRect(x: x, y: y, width: logoWidth, height: logoHeight))
            }
        }
        return image.cgImage
    }

    // MARK: - Cleanup

    private func cleanup(rejectPending: Bool = true) {
        connection?.removeEventListener(.rtmpStatus, selector: #selector(rtmpStatusHandler), observer: self)
        stream?.removeEventListener(.rtmpStatus, selector: #selector(rtmpStatusHandler), observer: self)
        stream?.close()
        connection?.close()
        stream = nil
        connection = nil
        overlayObject = nil
        streamKey = nil
        isStarting = false
        audioAttached = false
        micMuted = false
        if rejectPending {
            pendingCall?.reject("Phiên phát đã bị dừng.", "PUBLISH_CANCELLED")
        }
        pendingCall = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func fail(_ message: String, code: String) {
        let failedCall = pendingCall
        cleanup(rejectPending: false)
        failedCall?.reject(message, code)
    }

    private static func cameraDevice(for position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) {
            return device
        }
        return AVCaptureDevice.default(for: .video)
    }

    deinit {
        stream?.close()
        connection?.close()
    }
}

// MARK: - Publish URL parsing

struct RtmpTarget {
    var url: String?
    var key: String?
    var isValid: Bool {
        guard let url, let key, !key.isEmpty else { return false }
        let lower = url.lowercased()
        return lower.hasPrefix("rtmp://") || lower.hasPrefix("rtmps://")
    }

    /// Accepts "rtmp://host/app" + "key", or "rtmp://host/app/key" in either field.
    static func parse(url rawURL: String, key rawKey: String) -> RtmpTarget {
        var url = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        var key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)

        if key.lowercased().hasPrefix("rtmp") {
            if url.isEmpty {
                url = key
                key = ""
            } else if url == key {
                key = ""
            }
        }
        guard !url.isEmpty else { return RtmpTarget(url: nil, key: key) }

        guard var components = URLComponents(string: url) else {
            return RtmpTarget(url: nil, key: key)
        }
        let scheme = (components.scheme ?? "").lowercased()
        guard scheme == "rtmp" || scheme == "rtmps" else {
            return RtmpTarget(url: nil, key: key)
        }
        var path = components.path
        while path.hasPrefix("/") { path.removeFirst() }
        while path.hasSuffix("/") { path.removeLast() }

        var segments = path.split(separator: "/").map(String.init)
        if segments.isEmpty { segments = ["live"] }

        var app = segments[0]
        let last = segments.count > 1 ? segments[segments.count - 1] : ""
        if segments.count > 1 {
            app = segments.dropLast().joined(separator: "/")
        }
        if !last.isEmpty {
            if key.isEmpty {
                key = last
            } else if key == last {
                app = segments.count > 2 ? segments.dropLast().joined(separator: "/") : segments[0]
            }
        }

        let port = components.port.map { ":\($0)" } ?? ""
        let host = components.host ?? ""
        guard !host.isEmpty else { return RtmpTarget(url: nil, key: key) }

        let publishURL = "\(scheme)://\(host)\(port)/\(app)"
        components.path = "/\(app)"
        components.query = nil
        return RtmpTarget(url: publishURL, key: key)
    }
}

private extension UIColor {
    convenience init(hexString: String) {
        var value = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        if value.count == 6 { value = "FF" + value }
        if value.count != 8 { value = "FF2563EB" }
        var number: UInt64 = 0
        Scanner(string: value).scanHexInt64(&number)
        self.init(
            red: CGFloat((number >> 16) & 0xff) / 255,
            green: CGFloat((number >> 8) & 0xff) / 255,
            blue: CGFloat(number & 0xff) / 255,
            alpha: CGFloat((number >> 24) & 0xff) / 255
        )
    }
}
