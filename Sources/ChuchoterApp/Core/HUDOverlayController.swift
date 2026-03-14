import AppKit
import Foundation
import QuartzCore
import SwiftUI

@MainActor
final class HUDOverlayController: HUDPresenting {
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
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 90),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.toastHostingView = NSHostingView(rootView: ToastHUDView(message: ""))
        self.toastChromeView = HUDOverlayChromeView(
            frame: NSRect(origin: .zero, size: NSSize(width: 340, height: 90)),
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

    func show(message: String) {
        dismissToastTask?.cancel()
        refreshOverlayStyleIfNeeded()

        toastHostingView.rootView = ToastHUDView(message: message)
        position(panel: toastPanel, topOffset: 140)
        present(panel: toastPanel, chromeView: toastChromeView)

        dismissToastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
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
        NSColor.white.withAlphaComponent(borderOpacity)
    }

    func tintColor(for surfaceKind: HUDOverlaySurfaceKind) -> NSColor? {
        guard surfaceKind == .glass else {
            return nil
        }

        switch self {
        case .toast:
            return NSColor.windowBackgroundColor.withAlphaComponent(0.18)
        case .session:
            return NSColor.controlAccentColor.withAlphaComponent(0.08)
        }
    }

    func opaqueFillColor() -> NSColor {
        switch self {
        case .toast:
            return NSColor.windowBackgroundColor.blended(withFraction: 0.18, of: .black) ?? .windowBackgroundColor
        case .session:
            return NSColor.controlBackgroundColor.blended(withFraction: 0.08, of: .windowBackgroundColor) ?? .controlBackgroundColor
        }
    }
}

private struct HUDOverlaySurfaceConfiguration {
    let surfaceView: NSView
    let contentContainer: NSView
}

private final class HUDOverlayChromeView: NSView {
    private let role: HUDOverlayChromeRole
    private let hostedContentView: NSView
    private var style: HUDOverlayResolvedStyle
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
                let glassView = NSGlassEffectView(frame: bounds)
                glassView.style = .regular
                glassView.cornerRadius = style.cornerRadius
                glassView.tintColor = role.tintColor(for: style.surfaceKind)
                configureSurfaceLayer(for: glassView)

                let contentView = NSView(frame: bounds)
                contentView.translatesAutoresizingMaskIntoConstraints = false
                glassView.contentView = contentView

                return HUDOverlaySurfaceConfiguration(surfaceView: glassView, contentContainer: contentView)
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
            view.layer?.backgroundColor = role.opaqueFillColor().cgColor
            return HUDOverlaySurfaceConfiguration(surfaceView: view, contentContainer: view)
        }
    }

    private func configureSurfaceLayer(for view: NSView) {
        view.wantsLayer = true
        view.layer?.cornerRadius = style.cornerRadius
        view.layer?.masksToBounds = true
        view.layer?.borderWidth = 1
        view.layer?.borderColor = role.strokeColor(borderOpacity: style.borderOpacity).cgColor

        if #available(macOS 26.0, *), let glassView = view as? NSGlassEffectView {
            glassView.cornerRadius = style.cornerRadius
            glassView.tintColor = role.tintColor(for: style.surfaceKind)
        }
    }

    private func applyShadow() {
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = style.shadowOpacity
        layer?.shadowRadius = style.shadowRadius
        layer?.shadowOffset = CGSize(width: 0, height: -6)
    }
}
