import CoreText
import SwiftUI

enum AgentGridColors {
    static let background = Color(pixelHex: 0x05070B)
    static let surface = Color(pixelHex: 0x0B1018)
    static let surfaceRaised = Color(pixelHex: 0x101824)
    static let divider = Color(pixelHex: 0x18212E)
    static let text = Color(pixelHex: 0xE8EDF5)
    static let muted = Color(pixelHex: 0x7F8A9A)
    static let dimmed = Color(pixelHex: 0x4F5968)
    static let blue = Color(pixelHex: 0x60A5FA)
    static let cyan = Color(pixelHex: 0x5EEAD4)
    static let violet = Color(pixelHex: 0xA78BFA)
    static let indigo = Color(pixelHex: 0x818CF8)
    static let orange = Color(pixelHex: 0xFB923C)
    static let amber = Color(pixelHex: 0xFDBA4A)
    static let yellow = Color(pixelHex: 0xFACC15)
    static let green = Color(pixelHex: 0x4ADE80)
    static let red = Color(pixelHex: 0xFB7185)
    static let usageBar = Color(pixelHex: 0x326B73)
    static let usageBarDimmed = Color(pixelHex: 0x1C3940)
}

enum PixelFontRegistry {
    static let postScriptName = "Fusion-Pixel-12px-Prop-zh_hans-Regular"

    static func registerIfNeeded() {
        guard let url = Bundle.main.url(
            forResource: "fusion_pixel_12px_zh_hans",
            withExtension: "ttf"
        ) else {
            return
        }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}

extension Font {
    static func pixel(_ size: CGFloat, weight: Weight = .regular) -> Font {
        .custom(PixelFontRegistry.postScriptName, fixedSize: size).weight(weight)
    }
}

extension Color {
    init(pixelHex: UInt32) {
        self.init(
            red: Double((pixelHex >> 16) & 0xFF) / 255.0,
            green: Double((pixelHex >> 8) & 0xFF) / 255.0,
            blue: Double(pixelHex & 0xFF) / 255.0
        )
    }
}

struct PixelButton: View {
    let label: String
    let color: Color
    let action: () -> Void

    init(_ label: String, color: Color, action: @escaping () -> Void) {
        self.label = label
        self.color = color
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.pixel(10))
                .foregroundStyle(color)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.clear)
                .overlay(
                    Rectangle()
                        .stroke(color.opacity(0.6), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }
}

struct PixelProgressBar: View {
    let progress: Double
    let color: Color
    let trackColor: Color
    let height: CGFloat

    init(
        progress: Double,
        color: Color,
        trackColor: Color = AgentGridColors.divider,
        height: CGFloat = 3
    ) {
        self.progress = min(1, max(0, progress))
        self.color = color
        self.trackColor = trackColor
        self.height = height
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(trackColor)
                Rectangle()
                    .fill(color)
                    .frame(width: proxy.size.width * progress)
            }
        }
        .frame(height: height)
    }
}
