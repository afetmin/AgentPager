import AVFoundation
import SwiftUI
import UIKit

struct QRCodeScannerView: View {
    let onResult: (String) -> Void

    @State private var authorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var hasCameraDevice = AVCaptureDevice.default(for: .video) != nil

    var body: some View {
        ZStack {
            AgentGridColors.surface

            if !hasCameraDevice {
                cameraUnavailableView
            } else {
                switch authorizationStatus {
                case .authorized:
                    CameraQRPreviewRepresentable(onResult: onResult)
                        .overlay(ScannerReticleOverlay())
                case .notDetermined:
                    VStack(spacing: 12) {
                        Text("正在请求相机权限")
                            .font(.pixel(12))
                            .foregroundStyle(AgentGridColors.muted)
                        PixelButton("允许相机并扫描", color: AgentGridColors.cyan) {
                            requestPermission()
                        }
                    }
                case .denied, .restricted:
                    VStack(spacing: 12) {
                        Text("未开启相机权限")
                            .font(.pixel(12))
                            .foregroundStyle(AgentGridColors.muted)
                        PixelButton("前往设置开启相机", color: AgentGridColors.amber) {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                @unknown default:
                    cameraUnavailableView
                }
            }
        }
        .clipped()
        .onAppear {
            hasCameraDevice = AVCaptureDevice.default(for: .video) != nil
            authorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
            if hasCameraDevice && authorizationStatus == .notDetermined {
                requestPermission()
            }
        }
    }

    private var cameraUnavailableView: some View {
        VStack(spacing: 12) {
            ZStack {
                ScannerReticleOverlay(insetRatio: 0.92, cornerLength: 12)
                    .frame(width: 82, height: 82)
                PixelCoreView(
                    lifecycle: .idle,
                    compact: true,
                    accessibilityLabelText: "相机不可用"
                )
                .frame(width: 48, height: 48)
            }
            Text("当前设备无可用相机")
                .font(.pixel(12, weight: .bold))
                .foregroundStyle(AgentGridColors.text)
            Text("请在右侧粘贴电脑端配对文本")
                .font(.pixel(10))
                .foregroundStyle(AgentGridColors.muted)
        }
        .padding(16)
    }

    private func requestPermission() {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            Task { @MainActor in
                authorizationStatus = granted ? .authorized : .denied
            }
        }
    }
}

private struct ScannerReticleOverlay: View {
    var insetRatio: CGFloat = 0.56
    var cornerLength: CGFloat = 18

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height) * insetRatio
            let corner: CGFloat = cornerLength
            let stroke: CGFloat = 2
            let originX = (proxy.size.width - side) / 2
            let originY = (proxy.size.height - side) / 2

            Path { path in
                // 左上
                path.move(to: CGPoint(x: originX, y: originY + corner))
                path.addLine(to: CGPoint(x: originX, y: originY))
                path.addLine(to: CGPoint(x: originX + corner, y: originY))
                // 右上
                path.move(to: CGPoint(x: originX + side - corner, y: originY))
                path.addLine(to: CGPoint(x: originX + side, y: originY))
                path.addLine(to: CGPoint(x: originX + side, y: originY + corner))
                // 左下
                path.move(to: CGPoint(x: originX, y: originY + side - corner))
                path.addLine(to: CGPoint(x: originX, y: originY + side))
                path.addLine(to: CGPoint(x: originX + corner, y: originY + side))
                // 右下
                path.move(to: CGPoint(x: originX + side - corner, y: originY + side))
                path.addLine(to: CGPoint(x: originX + side, y: originY + side))
                path.addLine(to: CGPoint(x: originX + side, y: originY + side - corner))
            }
            .stroke(AgentGridColors.cyan.opacity(0.65), lineWidth: stroke)
        }
        .allowsHitTesting(false)
    }
}

private struct CameraQRPreviewRepresentable: UIViewRepresentable {
    let onResult: (String) -> Void

    func makeUIView(context: Context) -> ScannerPreviewUIView {
        let view = ScannerPreviewUIView()
        view.onCodeScanned = onResult
        view.startSession()
        return view
    }

    func updateUIView(_ uiView: ScannerPreviewUIView, context: Context) {
        uiView.onCodeScanned = onResult
        uiView.updateVideoOrientation()
    }

    static func dismantleUIView(_ uiView: ScannerPreviewUIView, coordinator: ()) {
        uiView.stopSession()
    }
}

private final class CameraSessionController: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.agentgrid.mobile.camera")
    private let lock = NSLock()
    private var configured = false
    private var lastScannedText: String?
    private var lastScanTime: Date = .distantPast
    private var onCodeScannedHandler: (@MainActor @Sendable (String) -> Void)?

    func setHandler(_ handler: @escaping @MainActor @Sendable (String) -> Void) {
        lock.withLock { onCodeScannedHandler = handler }
    }

    func start(onStarted: @escaping @MainActor @Sendable () -> Void) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.configured {
                self.configureSession()
                self.configured = true
            }
            if !self.session.isRunning {
                self.session.startRunning()
            }
            Task { @MainActor in
                onStarted()
            }
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    private func configureSession() {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            return
        }
        session.addInput(input)

        let metadataOutput = AVCaptureMetadataOutput()
        guard session.canAddOutput(metadataOutput) else { return }
        session.addOutput(metadataOutput)
        metadataOutput.setMetadataObjectsDelegate(self, queue: sessionQueue)
        if metadataOutput.availableMetadataObjectTypes.contains(.qr) {
            metadataOutput.metadataObjectTypes = [.qr]
        }
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              readable.type == .qr,
              let value = readable.stringValue,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        let now = Date()
        let handler: (@MainActor @Sendable (String) -> Void)? = lock.withLock {
            if value == lastScannedText && now.timeIntervalSince(lastScanTime) < 2.0 {
                return nil
            }
            lastScannedText = value
            lastScanTime = now
            return onCodeScannedHandler
        }
        guard let handler else { return }
        Task { @MainActor in
            handler(value)
        }
    }
}

private final class ScannerPreviewUIView: UIView {
    var onCodeScanned: ((String) -> Void)?

    private let controller = CameraSessionController()
    private let previewLayer = AVCaptureVideoPreviewLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 0.043, green: 0.063, blue: 0.094, alpha: 1)
        previewLayer.session = controller.session
        previewLayer.videoGravity = .resizeAspectFill
        layer.addSublayer(previewLayer)

        controller.setHandler { [weak self] value in
            self?.onCodeScanned?(value)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer.frame = bounds
        updateVideoOrientation()
    }

    func startSession() {
        controller.start { [weak self] in
            self?.updateVideoOrientation()
        }
    }

    func stopSession() {
        controller.stop()
    }

    func updateVideoOrientation() {
        guard let connection = previewLayer.connection else { return }
        let angle = currentRotationAngle()
        if connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
    }

    private func currentRotationAngle() -> CGFloat {
        let interfaceOrientation = window?.windowScene?.interfaceOrientation
        switch interfaceOrientation {
        case .landscapeLeft:
            return 180
        case .landscapeRight:
            return 0
        case .portraitUpsideDown:
            return 270
        case .portrait:
            return 90
        default:
            return 0
        }
    }
}
