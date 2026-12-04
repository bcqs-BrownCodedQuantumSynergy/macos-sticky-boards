import SwiftUI
import AppKit
import StickyCore

struct CompactFilter<Option: Identifiable & RawRepresentable & Equatable>: View where Option.RawValue == String {
    let title: String
    let options: [Option]
    @Binding var selection: Option

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                Button { selection = option } label: {
                    Text(option.rawValue).subtleDepth().font(StickyFont.bold(10)).lineLimit(1).fixedSize()
                        .padding(.horizontal, 5).frame(height: 24)
                        .foregroundStyle(selection == option ? .white : Ink.main)
                        .background(selection == option ? Ink.accent : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.rawValue)
                .accessibilityAddTraits(selection == option ? .isSelected : [])
            }
        }
        .background(FrostedSurface(raised: false))
        .fixedSize()
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}

struct FilterChipLabel: View {
    let title: String
    var active = false

    var body: some View {
        HStack(spacing: 4) {
            Text(title).subtleDepth()
            Image(systemName: "chevron.down").font(.system(size: 7, weight: .semibold))
                .accessibilityHidden(true)
        }
        .font(StickyFont.bold(10)).foregroundStyle(Ink.accent)
        .padding(.horizontal, 6).frame(height: 24)
        .background(FrostedSurface(raised: false))
        .overlay(RoundedRectangle(cornerRadius: 6)
            .strokeBorder(Ink.accent.opacity(active ? 0.35 : 0.08), lineWidth: 0.5)
            .allowsHitTesting(false))
        .fixedSize()
        .contentShape(Rectangle())
    }
}

enum TodoCategoryPalette {
    // Forest-green analogue arc, with amber/coral/berry used only as category accents.
    private static let builtins: [String: UInt32] = [
        "Payments": 0x986A0F,
        "Connections": 0x08817B,
        "Meals": 0xC0502A,
        "餐会": 0xC0502A,
        "Meetings": 0x147BA7,
        "Tasks": 0x4B801C
    ]
    private static let customColors: [UInt32] = [
        0x108450, 0xC54375, 0x167B8F, 0x6B791D,
        0xB55733, 0x278347, 0xA94D88, 0x2475AA
    ]

    /// Colour coat: completed tasks have a visibly lighter coat in the same hue.
    static func tones(for color: Color, completed: Bool = false) -> [(location: Double, color: Color)] {
        let base = NSColor(color).usingColorSpace(.sRGB) ?? .gray
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        base.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let recipe: [(Double, Double, Double)] = completed
            ? [(0, 0, 1.24), (0.26, 0, 1.30), (0.62, 0, 1.20), (1, 0, 1.25)]
            : [(0, -2, 0.93), (0.22, 2, 1.04), (0.55, 0, 0.96), (0.82, -2, 0.90), (1, 1, 1.00)]
        return recipe.map { position, offset, scale in
            let shiftedHue = (Double(hue) + offset / 360 + 1).truncatingRemainder(dividingBy: 1)
            return (position, Color(hue: shiftedHue,
                                    saturation: Double(saturation) * (completed ? 0.86 : 1),
                                    brightness: min(1, Double(brightness) * scale)))
        }
    }

    static func gradient(for color: Color, completed: Bool = false) -> LinearGradient {
        LinearGradient(stops: tones(for: color, completed: completed).map {
            Gradient.Stop(color: $0.color, location: $0.location)
        }, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Use the shared catalog, so filters, renames and device-local stale slots cannot change the color.
    static func accent(for key: String, catalog: [TodoCategory]) -> Color {
        let hex: UInt32
        if let value = builtins[key] {
            hex = value
        } else {
            let custom = catalog.filter { builtins[$0.colorKey] == nil }
            let slot = custom.firstIndex(where: { $0.colorKey == key }) ?? custom.count
            if slot < customColors.count {
                hex = customColors[slot]
            } else {
                let hue = 0.38 + 0.21 * (Double(slot - customColors.count) * 0.61803398875).truncatingRemainder(dividingBy: 1)
                return Color(hue: hue, saturation: 0.78, brightness: 0.505)
            }
        }
        return Color(red: Double((hex >> 16) & 255) / 255,
                     green: Double((hex >> 8) & 255) / 255,
                     blue: Double(hex & 255) / 255)
    }
}

/// Static clear-coat reflections and pearlescent specks, clipped to the badge's proportional radius.
struct CategoryPaintSurface: View {
    let color: Color
    var completed = false
    var onDarkSurface = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6 * 22 / 28, style: .continuous)
        GeometryReader { geometry in
            ZStack {
                TodoCategoryPalette.gradient(for: color, completed: completed)
                // A broad, curved studio-light reflection under a transparent clear coat.
                Ellipse()
                    .fill(LinearGradient(colors: [.white.opacity(completed ? 0.36 : 0.46),
                                                  .white.opacity(0.06), .clear],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: geometry.size.width * 1.65, height: geometry.size.height * 0.90)
                    .rotationEffect(.degrees(-16))
                    .offset(x: -geometry.size.width * 0.24, y: -geometry.size.height * 0.48)
                // Low, coloured bounce light follows the lower curvature rather than a diagonal stripe.
                RadialGradient(colors: [color.opacity(0.0), .white.opacity(completed ? 0.13 : 0.20), .clear],
                               center: .bottomTrailing, startRadius: 0,
                               endRadius: geometry.size.width * 0.90)
                Canvas { context, size in
                    for index in 0..<13 {
                        let x = (CGFloat((index * 37 + 11) % 97) / 97) * size.width
                        let y = (CGFloat((index * 29 + 7) % 89) / 89) * size.height
                        let dot = CGRect(x: x, y: y, width: 0.32, height: 0.32)
                        context.fill(Path(ellipseIn: dot), with: .color(.white.opacity(completed ? 0.14 : 0.23)))
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipShape(shape)
            .overlay(shape.strokeBorder(onDarkSurface ? Color.white.opacity(0.70) : Color.white.opacity(0.38), lineWidth: 0.6))
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
