import SwiftUI

#if canImport(UIKit)
import UIKit

typealias PlatformImage = UIImage
typealias PlatformColor = UIColor
#else
import AppKit

typealias PlatformImage = NSImage
typealias PlatformColor = NSColor
#endif

extension Color {
    /// What every screen sits on.
    static var page: Color {
        #if canImport(UIKit)
        Color(.systemGroupedBackground)
        #else
        Color(light: 0xF4F4F6, dark: 0x161618)
        #endif
    }

    /// Paper: the surface cards, pills and bubbles are cut from.
    static var card: Color {
        #if canImport(UIKit)
        Color(.secondarySystemGroupedBackground)
        #else
        Color(light: 0xFFFFFF, dark: 0x232326)
        #endif
    }

    /// A quiet chip sitting on paper.
    static var chip: Color {
        #if canImport(UIKit)
        Color(.tertiarySystemGroupedBackground)
        #else
        Color.primary.opacity(0.06)
        #endif
    }

    /// Text and symbols on top of the accent color.
    static var onAccent: Color {
        #if canImport(UIKit)
        Color(.systemBackground)
        #else
        Color(light: 0xFFFFFF, dark: 0x161618)
        #endif
    }

    init(light: UInt32, dark: UInt32) {
        #if canImport(UIKit)
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
        #else
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        })
        #endif
    }
}

extension PlatformColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1
        )
    }
}

extension Image {
    init(platformImage: PlatformImage) {
        #if canImport(UIKit)
        self.init(uiImage: platformImage)
        #else
        self.init(nsImage: platformImage)
        #endif
    }
}

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
nonisolated extension NSImage {
    convenience init(cgImage: CGImage) { self.init(cgImage: cgImage, size: .zero) }

    func jpegData(compressionQuality: CGFloat) -> Data? {
        guard let image = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: compressionQuality])
    }
}
#endif
