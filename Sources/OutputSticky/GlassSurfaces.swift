import SwiftUI
import AppKit
import ImageIO

struct ArtworkBackdrop: View {
    private static let painting: NSImage? = {
        guard let url = Bundle.main.url(forResource: "MonetCliffWalk", withExtension: "jpg") else { return nil }
        // Decode a bounded texture, rather than retaining the full-resolution painting.
        // The background is deliberately blurred and covered by the white glass layer.
        guard let source = CGImageSourceCreateWithURL(url as CFURL,
                [kCGImageSourceShouldCache: false] as CFDictionary),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1280,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: thumbnail, size: NSSize(width: thumbnail.width, height: thumbnail.height))
    }()

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.white
                if let painting = Self.painting {
                    Image(nsImage: painting).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .blur(radius: 9, opaque: true)
                        .clipped().saturation(0.60).brightness(0.10)
                    LinearGradient(colors: [.white.opacity(0.88), .white.opacity(0.82), .white.opacity(0.86)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension Text {
    func subtleDepth() -> some View {
        shadow(color: .black.opacity(0.12), radius: 0.6, x: 0, y: 0.4)
    }
}

struct FrostedSurface: View {
    var tint: Color = .clear
    var cornerRadius: CGFloat = 6
    var raised = true

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape.fill(.ultraThinMaterial)
            .overlay(shape.fill(Color.white.opacity(0.68)))
            .overlay(shape.fill(tint.opacity(0.18)))
            .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.18), .clear],
                                               startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(shape.strokeBorder(Color.white.opacity(0.78), lineWidth: 1))
            .overlay(shape.strokeBorder(Color.black.opacity(0.03), lineWidth: 0.5))
            .shadow(color: Color.black.opacity(raised ? 0.02 : 0), radius: 4, x: 0, y: 1)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}


/// Solid deadline emphasis keeps white text clear while preserving category badges.
struct TaskRowSurface: View {
    let highlighted: Bool
    let accent: Color
    var frosted = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Group {
            if highlighted {
                shape.fill(accent)
            } else if frosted {
                FrostedSurface()
            } else {
                shape.fill(Color.white.opacity(0.94))
            }
        }
        .overlay(shape.strokeBorder(highlighted ? Color.white.opacity(0.18) : Ink.line,
                                    lineWidth: highlighted ? 0.8 : 0.5))
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

enum DeadlineAccent {
    static let research = Color(red: 0.14, green: 0.51, blue: 0.35)
    static let daily = Color(red: 0.14, green: 0.51, blue: 0.35)
}
