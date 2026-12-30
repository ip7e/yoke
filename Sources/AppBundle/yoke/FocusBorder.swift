import AppKit

/// Draws the border around the focused window while Yoke is open.
/// The frame comes from the window server on every screen refresh, not from the layout, because apps apply (or refuse) new sizes late
@MainActor
final class FocusBorder: NSObject {
    static let shared = FocusBorder()

    private static let fadeDuration: TimeInterval = 0.12

    private let overlay = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    private let border = CALayer()
    private var trackedWindowId: CGWindowID?
    private var lastPlacement: BorderPlacement?
    private var stopTicking: (() -> Void)?

    override private init() {
        super.init()
        overlay.isOpaque = false
        overlay.backgroundColor = .clear
        overlay.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        overlay.ignoresMouseEvents = true
        overlay.hasShadow = false
        overlay.isReleasedWhenClosed = false
        overlay.animationBehavior = .none
        overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let cfg = activeSkin.borderConfig
        border.borderColor = cfg.color
        border.borderWidth = cfg.strokeWidth
        border.cornerRadius = cfg.cornerRadius
        border.shadowColor = cfg.glowColor
        border.shadowOpacity = 1
        border.shadowOffset = .zero
        border.shadowRadius = cfg.glowRadius
        border.opacity = 0
        let view = NSView()
        view.wantsLayer = true
        view.layer?.addSublayer(border)
        overlay.contentView = view
    }

    func show(_ windowId: CGWindowID?) {
        trackedWindowId = windowId
        followWindow()
        startTicking()
    }

    func hide() {
        stopTicking?()
        stopTicking = nil
        trackedWindowId = nil
        lastPlacement = nil
        fade(to: 0) { [self] in
            if stopTicking == nil { overlay.orderOut(nil) }
        }
    }

    @objc private func followWindow() {
        let placement = trackedWindowId.flatMap(windowServerFrame).flatMap { BorderPlacement(windowFrame: $0, screens: NSScreen.screens.map(\.frame)) }
        if placement == lastPlacement && overlay.isVisible { return }
        lastPlacement = placement
        guard let placement else { return fade(to: 0) }

        if overlay.frame != placement.screen { overlay.setFrame(placement.screen, display: false) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        border.frame = placement.border
        CATransaction.commit()
        if !overlay.isVisible { overlay.orderFrontRegardless() }
        fade(to: 1)
    }

    private func fade(to opacity: Float, then: @escaping @MainActor () -> Void = {}) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(Self.fadeDuration)
        CATransaction.setCompletionBlock { MainActor.assumeIsolated(then) }
        border.opacity = opacity
        CATransaction.commit()
    }

    private func startTicking() {
        guard stopTicking == nil, let view = overlay.contentView else { return }
        if #available(macOS 14.0, *) {
            let link = view.displayLink(target: self, selector: #selector(followWindow))
            link.add(to: .main, forMode: .common)
            stopTicking = { link.invalidate() }
        } else {
            let timer = Timer(timeInterval: 1.0 / 60, target: self, selector: #selector(followWindow), userInfo: nil, repeats: true)
            RunLoop.main.add(timer, forMode: .common)
            stopTicking = { timer.invalidate() }
        }
    }
}

struct BorderPlacement: Equatable {
    /// AppKit coordinates
    let screen: CGRect
    /// Relative to `screen`
    let border: CGRect

    /// - Parameters:
    ///   - windowFrame: window server coordinates (the origin is the top left corner of the primary screen)
    ///   - screens: AppKit coordinates, the primary screen goes first
    init?(windowFrame: CGRect, screens: [CGRect]) {
        guard let primary = screens.first else { return nil }
        let frame = CGRect(x: windowFrame.minX, y: primary.maxY - windowFrame.maxY, width: windowFrame.width, height: windowFrame.height)
        func visibleArea(_ screen: CGRect) -> CGFloat {
            let visible = screen.intersection(frame)
            return visible.width * visible.height
        }
        guard let screen = screens.max(by: { visibleArea($0) < visibleArea($1) }), visibleArea(screen) > 0 else { return nil }
        self.screen = screen
        self.border = frame.offsetBy(dx: -screen.minX, dy: -screen.minY)
    }
}

private func windowServerFrame(_ windowId: CGWindowID) -> CGRect? {
    var id = unsafe UnsafeRawPointer(bitPattern: UInt(windowId))
    guard let ids = unsafe CFArrayCreate(nil, &id, 1, nil),
          let info = (CGWindowListCreateDescriptionFromArray(ids) as? [[CFString: Any]])?.first,
          let bounds = info[kCGWindowBounds] as? NSDictionary
    else { return nil }
    return CGRect(dictionaryRepresentation: bounds)
}
