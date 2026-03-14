import AppKit
import Foundation

enum AppVisualAssetName {
    static let statusIcon = "AppStatusIcon"
    static let hudIcon = "AppHUDIcon"
}

enum StatusItemTintRole: Equatable {
    case idle
    case recording
    case transcribing
    case downloading

    var color: NSColor {
        switch self {
        case .idle:
            return .labelColor
        case .recording:
            return .systemRed
        case .transcribing, .downloading:
            return .controlAccentColor
        }
    }
}

struct StatusItemAppearance: Equatable {
    let assetName: String
    let tintRole: StatusItemTintRole
}

enum StatusItemAppearanceResolver {
    static func resolve(
        recordingState: TranscriptionCoordinator.RecordingState,
        isDownloading: Bool
    ) -> StatusItemAppearance {
        if isDownloading {
            return StatusItemAppearance(
                assetName: AppVisualAssetName.statusIcon,
                tintRole: .downloading
            )
        }

        switch recordingState {
        case .idle:
            return StatusItemAppearance(
                assetName: AppVisualAssetName.statusIcon,
                tintRole: .idle
            )
        case .recording:
            return StatusItemAppearance(
                assetName: AppVisualAssetName.statusIcon,
                tintRole: .recording
            )
        case .transcribing:
            return StatusItemAppearance(
                assetName: AppVisualAssetName.statusIcon,
                tintRole: .transcribing
            )
        }
    }
}

enum AppResourceBundle {
    static var current: Bundle {
        #if SWIFT_PACKAGE
        Bundle.module
        #else
        Bundle.main
        #endif
    }
}

enum AppVisualCatalog {
    static func hudImage() -> NSImage {
        if let image = image(named: AppVisualAssetName.hudIcon) {
            return image
        }

        guard let fallback = NSImage(
            systemSymbolName: "waveform.badge.mic",
            accessibilityDescription: "Chuchoter"
        ) else {
            return NSImage()
        }

        return fallback
    }

    static func statusBarImage() -> NSImage {
        let image = image(named: AppVisualAssetName.statusIcon) ?? hudImage()
        let resolvedImage = (image.copy() as? NSImage) ?? image
        resolvedImage.isTemplate = true
        return resolvedImage
    }

    private static func image(named name: String) -> NSImage? {
        AppResourceBundle.current.image(forResource: NSImage.Name(name))
    }
}
