import AppKit
import Foundation
import QuartzCore
import SwiftUI

@MainActor
final class HUDOverlayController: HUDPresenting {
    private static let toastMinimumWidth: CGFloat = 164
    private static let toastMaximumWidth: CGFloat = 300
    private static let toastHeight: CGFloat = 44

    private let workspace: NSWorkspace
    private let toastPanel: NSPanel
    private let toastHostingView: NSHostingView<ToastHUDView>
    private let toastChromeView: HUDOverlayChromeView
    private let sessionPanel: NSPanel
    private let sessionHostingView: NSHostingView<SessionHUDView>
    private let sessionChromeView: HUDOverlayChromeView
    private var overlayStyle: HUDOverlayResolvedStyle
    private var dismissToastTask: Task<Void, Never>?
    private var panelTransitionTokens: [ObjectIdentifier: Int] = [:]
    private var accessibilityObserver: NSObjectProtocol?

    init(workspace: NSWorkspace = .shared) {
        self.workspace = workspace
        self.overlayStyle = HUDOverlayStyleResolver.resolve(
            osMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
            reduceTransparency: workspace.accessibilityDisplayShouldReduceTransparency,
            reduceMotion: workspace.accessibilityDisplayShouldReduceMotion
        )
        self.toastPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: Self.toastHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.toastHostingView = NSHostingView(rootView: ToastHUDView(feedback: .copiedToClipboard))
        self.toastChromeView = HUDOverlayChromeView(
            frame: NSRect(origin: .zero, size: NSSize(width: 220, height: Self.toastHeight)),
            role: .toast,
            style: overlayStyle,
            hostedContentView: toastHostingView
        )
        self.sessionPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 84),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.sessionHostingView = NSHostingView(
            rootView: SessionHUDView(
                state: SessionHUDState(phase: .recording, elapsedSeconds: 0),
                icon: AppVisualCatalog.hudImage()
            )
        )
        self.sessionChromeView = HUDOverlayChromeView(
            frame: NSRect(origin: .zero, size: NSSize(width: 260, height: 84)),
            role: .session,
            style: overlayStyle,
            hostedContentView: sessionHostingView
        )

        configurePanel(toastPanel, contentView: toastChromeView)
        configurePanel(sessionPanel, contentView: sessionChromeView)
        observeAccessibilityDisplayOptions()
    }

    func show(feedback: HUDFeedback) {
        dismissToastTask?.cancel()
        refreshOverlayStyleIfNeeded()

        toastHostingView.rootView = ToastHUDView(feedback: feedback)
        toastChromeView.apply(feedbackTone: feedback.tone)
        resizeToastPanel(for: feedback)
        position(panel: toastPanel, topOffset: 140)
        present(panel: toastPanel, chromeView: toastChromeView)

        dismissToastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: feedback.dismissDuration)
            guard let self else {
                return
            }

            self.hide(panel: self.toastPanel)
        }
    }

    func showSessionHUD(state: SessionHUDState) {
        refreshOverlayStyleIfNeeded()

        sessionHostingView.rootView = SessionHUDView(state: state, icon: AppVisualCatalog.hudImage())
        position(panel: sessionPanel, topOffset: 96)
        present(panel: sessionPanel, chromeView: sessionChromeView)
    }

    func hideSessionHUD() {
        hide(panel: sessionPanel)
    }

    private func configurePanel(_ panel: NSPanel, contentView: NSView) {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.alphaValue = 1
        panel.contentView = contentView
    }

    private func observeAccessibilityDisplayOptions() {
        accessibilityObserver = workspace.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: workspace,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshOverlayStyleIfNeeded()
            }
        }
    }

    private func resizeToastPanel(for feedback: HUDFeedback) {
        toastHostingView.layoutSubtreeIfNeeded()

        let fittingSize = toastHostingView.fittingSize
        let titleWidth = toastTextWidth(for: feedback.title)
        let width = min(
            max(max(fittingSize.width, titleWidth), Self.toastMinimumWidth),
            Self.toastMaximumWidth
        )

        toastPanel.setContentSize(NSSize(width: width, height: Self.toastHeight))
    }

    private func toastTextWidth(for title: String) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
        ]
        let measuredWidth = NSString(string: title).size(withAttributes: attributes).width
        return ceil(measuredWidth + 58)
    }

    private func refreshOverlayStyleIfNeeded() {
        let resolvedStyle = HUDOverlayStyleResolver.resolve(
            osMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
            reduceTransparency: workspace.accessibilityDisplayShouldReduceTransparency,
            reduceMotion: workspace.accessibilityDisplayShouldReduceMotion
        )

        guard resolvedStyle != overlayStyle else {
            return
        }

        overlayStyle = resolvedStyle
        toastChromeView.apply(style: resolvedStyle)
        sessionChromeView.apply(style: resolvedStyle)
    }

    private func present(panel: NSPanel, chromeView: HUDOverlayChromeView) {
        let shouldAnimate = !panel.isVisible
        invalidateTransitions(for: panel)

        panel.alphaValue = shouldAnimate ? 0 : 1
        panel.orderFrontRegardless()

        guard shouldAnimate else {
            return
        }

        chromeView.animateAppearanceIfNeeded()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    private func hide(panel: NSPanel) {
        guard panel.isVisible else {
            return
        }

        let token = invalidateTransitions(for: panel)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self, weak panel] in
            Task { @MainActor [weak self, weak panel] in
                guard
                    let self,
                    let panel,
                    self.currentTransitionToken(for: panel) == token
                else {
                    return
                }

                panel.orderOut(nil)
                panel.alphaValue = 1
            }
        }
    }

    private func position(panel: NSPanel, topOffset: CGFloat) {
        guard let screenFrame = NSScreen.main?.visibleFrame else {
            return
        }

        let origin = CGPoint(
            x: screenFrame.midX - (panel.frame.width / 2),
            y: screenFrame.maxY - topOffset
        )
        panel.setFrameOrigin(origin)
    }

    @discardableResult
    private func invalidateTransitions(for panel: NSPanel) -> Int {
        let panelIdentifier = ObjectIdentifier(panel)
        let nextToken = (panelTransitionTokens[panelIdentifier] ?? 0) + 1
        panelTransitionTokens[panelIdentifier] = nextToken
        return nextToken
    }

    private func currentTransitionToken(for panel: NSPanel) -> Int {
        panelTransitionTokens[ObjectIdentifier(panel)] ?? 0
    }
}

enum HUDOverlaySurfaceKind: Equatable {
    case glass
    case material
    case opaque
}

struct HUDOverlayResolvedStyle: Equatable {
    let surfaceKind: HUDOverlaySurfaceKind
    let animateScale: Bool
    let cornerRadius: CGFloat
    let borderOpacity: CGFloat
    let shadowOpacity: Float
    let shadowRadius: CGFloat
}

enum HUDOverlayStyleResolver {
    static func resolve(
        osMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
        reduceTransparency: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
        reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    ) -> HUDOverlayResolvedStyle {
        let surfaceKind: HUDOverlaySurfaceKind
        if reduceTransparency {
            surfaceKind = .opaque
        } else if osMajorVersion >= 26 {
            surfaceKind = .glass
        } else {
            surfaceKind = .material
        }

        return HUDOverlayResolvedStyle(
            surfaceKind: surfaceKind,
            animateScale: !reduceMotion,
            cornerRadius: 20,
            borderOpacity: surfaceKind == .opaque ? 0.12 : 0.18,
            shadowOpacity: surfaceKind == .glass ? 0.22 : 0.18,
            shadowRadius: surfaceKind == .glass ? 18 : 14
        )
    }
}

private enum HUDOverlayChromeRole {
    case toast
    case session

    func strokeColor(borderOpacity: CGFloat) -> NSColor {
        NSColor.white.withAlphaComponent(resolvedBorderOpacity(baseOpacity: borderOpacity))
    }

    func tintColor(for surfaceKind: HUDOverlaySurfaceKind, feedbackTone: HUDFeedbackTone?) -> NSColor? {
        guard surfaceKind == .glass else {
            return nil
        }

        switch self {
        case .toast:
            switch feedbackTone {
            case .success:
                return NSColor.systemGreen.withAlphaComponent(0.07)
            case .warning:
                return NSColor.systemOrange.withAlphaComponent(0.08)
            case .neutral, .none:
                return NSColor.windowBackgroundColor.withAlphaComponent(0.14)
            }
        case .session:
            return NSColor.controlAccentColor.withAlphaComponent(0.08)
        }
    }

    func opaqueFillColor(feedbackTone: HUDFeedbackTone?) -> NSColor {
        switch self {
        case .toast:
            let base = NSColor.windowBackgroundColor.blended(withFraction: 0.18, of: .black) ?? .windowBackgroundColor
            switch feedbackTone {
            case .success:
                return base.blended(withFraction: 0.1, of: .systemGreen) ?? base
            case .warning:
                return base.blended(withFraction: 0.12, of: .systemOrange) ?? base
            case .neutral, .none:
                return base
            }
        case .session:
            return NSColor.controlBackgroundColor.blended(withFraction: 0.08, of: .windowBackgroundColor) ?? .controlBackgroundColor
        }
    }

    func cornerRadius(baseRadius: CGFloat) -> CGFloat {
        switch self {
        case .toast:
            return baseRadius - 4
        case .session:
            return baseRadius
        }
    }

    func shadowOpacity(baseOpacity: Float) -> Float {
        switch self {
        case .toast:
            return baseOpacity * 0.68
        case .session:
            return baseOpacity
        }
    }

    func shadowRadius(baseRadius: CGFloat) -> CGFloat {
        switch self {
        case .toast:
            return baseRadius * 0.82
        case .session:
            return baseRadius
        }
    }

    private func resolvedBorderOpacity(baseOpacity: CGFloat) -> CGFloat {
        switch self {
        case .toast:
            return baseOpacity * 0.82
        case .session:
            return baseOpacity
        }
    }
}

private struct HUDOverlaySurfaceConfiguration {
    let surfaceView: NSView
    let contentContainer: NSView
}

private final class HUDOverlayStrokeView: NSView {
    private let cornerRadius: CGFloat
    private let strokeColor: NSColor
    private let strokeWidth: CGFloat

    init(frame: NSRect, cornerRadius: CGFloat, strokeColor: NSColor, strokeWidth: CGFloat = 1) {
        self.cornerRadius = cornerRadius
        self.strokeColor = strokeColor
        self.strokeWidth = strokeWidth
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override var isOpaque: Bool {
        false
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let inset = strokeWidth / 2
        let strokeBounds = bounds.insetBy(dx: inset, dy: inset)
        let strokeRadius = max(0, cornerRadius - inset)
        let path = NSBezierPath(
            roundedRect: strokeBounds,
            xRadius: strokeRadius,
            yRadius: strokeRadius
        )
        path.lineWidth = strokeWidth
        strokeColor.setStroke()
        path.stroke()
    }
}

private final class HUDOverlayChromeView: NSView {
    private let role: HUDOverlayChromeRole
    private let hostedContentView: NSView
    private var style: HUDOverlayResolvedStyle
    private var feedbackTone: HUDFeedbackTone?
    private var surfaceView: NSView?

    init(frame: NSRect, role: HUDOverlayChromeRole, style: HUDOverlayResolvedStyle, hostedContentView: NSView) {
        self.role = role
        self.style = style
        self.hostedContentView = hostedContentView
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = false
        rebuildSurfaceView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func apply(style: HUDOverlayResolvedStyle) {
        guard self.style != style else {
            return
        }

        self.style = style
        rebuildSurfaceView()
    }

    func apply(feedbackTone: HUDFeedbackTone?) {
        guard self.feedbackTone != feedbackTone else {
            return
        }

        self.feedbackTone = feedbackTone
        rebuildSurfaceView()
    }

    func animateAppearanceIfNeeded() {
        guard style.animateScale, let layer else {
            return
        }

        layer.removeAnimation(forKey: "overlayAppear")

        let animation = CABasicAnimation(keyPath: "transform")
        animation.fromValue = CATransform3DMakeScale(0.97, 0.97, 1)
        animation.toValue = CATransform3DIdentity
        animation.duration = 0.18
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "overlayAppear")
    }

    override func layout() {
        super.layout()
        updateShadowPath()
    }

    private func rebuildSurfaceView() {
        surfaceView?.removeFromSuperview()

        let configuration = makeSurfaceConfiguration()
        let nextSurfaceView = configuration.surfaceView
        let contentContainer = configuration.contentContainer

        nextSurfaceView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nextSurfaceView)
        NSLayoutConstraint.activate([
            nextSurfaceView.leadingAnchor.constraint(equalTo: leadingAnchor),
            nextSurfaceView.trailingAnchor.constraint(equalTo: trailingAnchor),
            nextSurfaceView.topAnchor.constraint(equalTo: topAnchor),
            nextSurfaceView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        hostedContentView.removeFromSuperview()
        hostedContentView.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(hostedContentView)
        NSLayoutConstraint.activate([
            hostedContentView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            hostedContentView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            hostedContentView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            hostedContentView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
        ])

        surfaceView = nextSurfaceView
        applyShadow()
    }

    private func makeSurfaceConfiguration() -> HUDOverlaySurfaceConfiguration {
        switch style.surfaceKind {
        case .glass:
            if #available(macOS 26.0, *) {
                let cornerRadius = role.cornerRadius(baseRadius: style.cornerRadius)
                let containerView = NSView(frame: bounds)
                containerView.wantsLayer = true
                containerView.layer?.backgroundColor = NSColor.clear.cgColor
                containerView.layer?.masksToBounds = false

                let glassView = NSGlassEffectView(frame: bounds)
                glassView.style = .regular
                glassView.cornerRadius = cornerRadius
                glassView.tintColor = role.tintColor(for: style.surfaceKind, feedbackTone: feedbackTone)
                glassView.translatesAutoresizingMaskIntoConstraints = false

                let contentView = NSView(frame: bounds)
                contentView.translatesAutoresizingMaskIntoConstraints = false
                glassView.contentView = contentView

                let strokeView = HUDOverlayStrokeView(
                    frame: bounds,
                    cornerRadius: cornerRadius,
                    strokeColor: role.strokeColor(borderOpacity: style.borderOpacity)
                )

                containerView.addSubview(glassView)
                containerView.addSubview(strokeView)
                NSLayoutConstraint.activate([
                    glassView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
                    glassView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
                    glassView.topAnchor.constraint(equalTo: containerView.topAnchor),
                    glassView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
                    strokeView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
                    strokeView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
                    strokeView.topAnchor.constraint(equalTo: containerView.topAnchor),
                    strokeView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
                ])

                return HUDOverlaySurfaceConfiguration(surfaceView: containerView, contentContainer: contentView)
            }

            fallthrough
        case .material:
            let visualEffectView = NSVisualEffectView(frame: bounds)
            visualEffectView.material = .hudWindow
            visualEffectView.blendingMode = .behindWindow
            visualEffectView.state = .active
            configureSurfaceLayer(for: visualEffectView)
            return HUDOverlaySurfaceConfiguration(surfaceView: visualEffectView, contentContainer: visualEffectView)
        case .opaque:
            let view = NSView(frame: bounds)
            configureSurfaceLayer(for: view)
            view.layer?.backgroundColor = role.opaqueFillColor(feedbackTone: feedbackTone).cgColor
            return HUDOverlaySurfaceConfiguration(surfaceView: view, contentContainer: view)
        }
    }

    private func configureSurfaceLayer(for view: NSView) {
        view.wantsLayer = true
        view.layer?.cornerRadius = role.cornerRadius(baseRadius: style.cornerRadius)
        view.layer?.masksToBounds = true
        view.layer?.borderWidth = 1
        view.layer?.borderColor = role.strokeColor(borderOpacity: style.borderOpacity).cgColor

        if #available(macOS 26.0, *), let glassView = view as? NSGlassEffectView {
            glassView.cornerRadius = role.cornerRadius(baseRadius: style.cornerRadius)
            glassView.tintColor = role.tintColor(for: style.surfaceKind, feedbackTone: feedbackTone)
        }
    }

    private func applyShadow() {
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = role.shadowOpacity(baseOpacity: style.shadowOpacity)
        layer?.shadowRadius = role.shadowRadius(baseRadius: style.shadowRadius)
        layer?.shadowOffset = CGSize(width: 0, height: -6)
        updateShadowPath()
    }

    private func updateShadowPath() {
        layer?.shadowPath = CGPath(
            roundedRect: bounds,
            cornerWidth: role.cornerRadius(baseRadius: style.cornerRadius),
            cornerHeight: role.cornerRadius(baseRadius: style.cornerRadius),
            transform: nil
        )
    }
}
