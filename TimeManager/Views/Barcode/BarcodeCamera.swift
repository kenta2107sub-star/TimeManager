import AVFoundation
import SwiftUI
import UIKit

/// カメラでバーコードを読む（FR-30・詳細設計15-4）。写真は保存せず、送らない。読んだ値はログに書かない
final class BarcodeReader: NSObject, ObservableObject, AVCaptureMetadataOutputObjectsDelegate {
    enum State { case preparing, running, denied, unavailable }
    struct Code: Hashable { let kind: String, value: String }

    static let types: [AVMetadataObject.ObjectType] = [.ean8, .ean13, .upce, .code39, .code93, .code128, .itf14, .qr]

    @Published private(set) var state = State.preparing
    let session = AVCaptureSession()
    /// 写っているコードすべて。同じ物を写している間は、続けて呼ばれる
    var onRead: ([Code]) -> Void = { _ in }

    /// `session`の準備・開始・停止は、画面を止めないようにここで順に行う
    private let queue = DispatchQueue(label: "barcode.camera")
    private var isConfigured = false
    private var isWanted = false

    func start() {
        isWanted = true
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            run()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { [weak self] in
                    if granted { self?.run() } else { self?.state = .denied }
                }
            }
        default:
            state = .denied
        }
    }

    func stop() {
        isWanted = false
        queue.async { [session] in if session.isRunning { session.stopRunning() } }
    }

    private func run() {
        guard isWanted else { return }
        queue.async { [weak self] in
            guard let self else { return }
            let isReady = self.configure()
            if isReady, !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async { self.state = isReady ? .running : .unavailable }
        }
    }

    /// カメラのない端末（シミュレータ）や、ほかの理由で使えないときは`false`
    private func configure() -> Bool {
        if isConfigured { return true }
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device) else { return false }
        let output = AVCaptureMetadataOutput()
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input), session.canAddOutput(output) else { return false }
        session.addInput(input)
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = Self.types.filter(output.availableMetadataObjectTypes.contains)
        isConfigured = true
        return true
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        let codes = objects.compactMap { object -> Code? in
            guard let code = object as? AVMetadataMachineReadableCodeObject, let value = code.stringValue, !value.isEmpty else { return nil }
            return Code(kind: code.type.rawValue, value: value)
        }
        guard isWanted, !codes.isEmpty else { return }
        onRead(codes)
    }
}

/// カメラの映像と、写す場所の枠
struct BarcodeCameraView: View {
    @ObservedObject var reader: BarcodeReader

    var body: some View {
        ZStack {
            Color.black
            if reader.state == .running {
                CameraPreview(session: reader.session)
            } else {
                ProgressView().tint(.white)
            }
            RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white, lineWidth: 3)
                .frame(maxWidth: 260, maxHeight: 150).padding(24)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 260)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusCard, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("カメラの映像。枠の中にバーコードを写します")
    }
}

private struct CameraPreview: UIViewRepresentable {
    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
    }

    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.preview?.session = session
        view.preview?.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}
}

enum CameraSettings {
    static func open() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
