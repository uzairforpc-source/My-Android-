import SwiftUI
import UIKit
import QuartzCore

final class DroidPodMetalSurfaceView: UIView {
    override class var layerClass: AnyClass {
        CAMetalLayer.self
    }

    var metalLayer: CAMetalLayer {
        layer as! CAMetalLayer
    }

    private var bridgeCtx: OpaquePointer?
    private var displayLink: CADisplayLink?
    private var targetHz: Int = 60
    private var lastFpsSampleTime: CFTimeInterval = 0
    private var framesSinceSample: Int = 0
    private var onTelemetry: ((Double, String, String, Bool) -> Void)?
    private var onTouch: ((Int32, CGFloat, CGFloat) -> Void)?

    func configure(
        targetHz: Int,
        onTelemetry: @escaping (Double, String, String, Bool) -> Void,
        onTouch: @escaping (Int32, CGFloat, CGFloat) -> Void
    ) {
        self.targetHz = targetHz == 120 ? 120 : 60
        self.onTelemetry = onTelemetry
        self.onTouch = onTouch
        isMultipleTouchEnabled = true
        backgroundColor = UIColor(red: 0.043, green: 0.059, blue: 0.09, alpha: 1.0)
        metalLayer.contentsScale = UIScreen.main.scale
        ensureBridge()
        startDisplayLink()
    }

    func updateTargetHz(_ hz: Int) {
        let clamped = hz == 120 ? 120 : 60
        guard clamped != targetHz else { return }
        targetHz = clamped
        if let ctx = bridgeCtx {
            dp_vulkan_set_target_hz(ctx, UInt32(clamped))
        }
        applyPreferredFrameRate()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = UIScreen.main.scale
        let pxW = max(UInt32(bounds.width * scale), 1)
        let pxH = max(UInt32(bounds.height * scale), 1)
        metalLayer.drawableSize = CGSize(width: CGFloat(pxW), height: CGFloat(pxH))
        ensureBridge()
        if let ctx = bridgeCtx {
            dp_vulkan_resize(ctx, pxW, pxH)
        }
    }

    private func ensureBridge() {
        guard bridgeCtx == nil, bounds.width > 0, bounds.height > 0 else { return }
        let scale = UIScreen.main.scale
        let pxW = max(UInt32(bounds.width * scale), 1)
        let pxH = max(UInt32(bounds.height * scale), 1)
        let rawLayer = Unmanaged.passUnretained(metalLayer).toOpaque()
        bridgeCtx = dp_vulkan_create(rawLayer, pxW, pxH, UInt32(targetHz))
        reportTelemetry(fps: 0)
    }

    private func startDisplayLink() {
        guard displayLink == nil else {
            applyPreferredFrameRate()
            return
        }
        let link = CADisplayLink(target: self, selector: #selector(onTick(_:)))
        displayLink = link
        applyPreferredFrameRate()
        link.add(to: .main, forMode: .common)
    }

    private func applyPreferredFrameRate() {
        guard let link = displayLink else { return }
        if #available(iOS 15.0, *) {
            let maxHz = Float(max(UIScreen.main.maximumFramesPerSecond, 60))
            let desired = min(Float(targetHz), maxHz)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: desired, preferred: desired)
        } else {
            link.preferredFramesPerSecond = targetHz
        }
    }

    @objc private func onTick(_ link: CADisplayLink) {
        ensureBridge()
        guard let ctx = bridgeCtx else { return }
        _ = dp_vulkan_present_frame(ctx, 0.043, 0.059, 0.090)
        framesSinceSample += 1
        let now = link.timestamp
        if lastFpsSampleTime == 0 {
            lastFpsSampleTime = now
        } else if now - lastFpsSampleTime >= 0.5 {
            let measured = Double(framesSinceSample) / (now - lastFpsSampleTime)
            framesSinceSample = 0
            lastFpsSampleTime = now
            reportTelemetry(fps: measured)
        }
    }

    private func reportTelemetry(fps: Double) {
        guard let ctx = bridgeCtx else { return }
        var st = dp_gfx_status_t()
        dp_vulkan_get_status(ctx, &st)
        let deviceName = withUnsafeBytes(of: &st.device_name) { ptr in
            String(bytes: ptr.prefix { $0 != 0 }, encoding: .utf8) ?? "Apple Metal"
        }
        let apiVersion = withUnsafeBytes(of: &st.api_version) { ptr in
            String(bytes: ptr.prefix { $0 != 0 }, encoding: .utf8) ?? "Metal"
        }
        onTelemetry?(fps, deviceName, apiVersion, st.supports_120hz)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        forward(touches, phase: 0)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        forward(touches, phase: 1)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        forward(touches, phase: 2)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        forward(touches, phase: 3)
    }

    private func forward(_ touches: Set<UITouch>, phase: Int32) {
        guard let touch = touches.first, bounds.width > 0, bounds.height > 0 else { return }
        let pt = touch.location(in: self)
        let nx = max(0, min(1, pt.x / bounds.width))
        let ny = max(0, min(1, pt.y / bounds.height))
        onTouch?(phase, nx, ny)
    }

    deinit {
        displayLink?.invalidate()
        if let ctx = bridgeCtx {
            dp_vulkan_destroy(ctx)
        }
    }
}

struct VulkanMetalViewport: UIViewRepresentable {
    let targetHz: Int
    let onTelemetry: (Double, String, String, Bool) -> Void
    let onTouch: (Int32, CGFloat, CGFloat) -> Void

    func makeUIView(context: Context) -> DroidPodMetalSurfaceView {
        let view = DroidPodMetalSurfaceView()
        view.configure(targetHz: targetHz, onTelemetry: onTelemetry, onTouch: onTouch)
        return view
    }

    func updateUIView(_ uiView: DroidPodMetalSurfaceView, context: Context) {
        uiView.updateTargetHz(targetHz)
    }
}
