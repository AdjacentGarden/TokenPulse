import AppKit
import SwiftUI
import TokenPulseCore

/// Loads authentic official brand PNG icons bundled in `Resources/BrandIcons/`
/// (from LobeHub official AI brand icons + extracted Antigravity.app icon), adapting cleanly to macOS Light & Dark mode.
@MainActor
enum BrandIconLoader {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(for source: ProviderSource, isDark: Bool) -> NSImage? {
        let variantKey = "\(source.rawValue)_\(isDark ? "dark" : "light")" as NSString
        if let cached = cache.object(forKey: variantKey) {
            return cached
        }

        let candidates = [
            "\(source.rawValue)_\(isDark ? "dark" : "light")",
            source.rawValue
        ]

        for name in candidates {
            if let url = locateIconURL(named: name),
               let img = NSImage(contentsOf: url) {
                cache.setObject(img, forKey: variantKey)
                return img
            }
        }
        return nil
    }

    private static func locateIconURL(named name: String) -> URL? {
        // 1. TokenPulse.app/Contents/Resources/BrandIcons/<name>.png
        if let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "BrandIcons") {
            return url
        }
        // 2. SwiftPM Bundle.module (Resources/BrandIcons/<name>.png)
        if let url = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Resources/BrandIcons") {
            return url
        }
        if let url = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "BrandIcons") {
            return url
        }
        return nil
    }
}

struct ProviderIconView: View {
    @Environment(\.colorScheme) private var colorScheme
    let source: ProviderSource
    var size: CGFloat = 20

    var body: some View {
        if let img = BrandIconLoader.image(for: source, isDark: colorScheme == .dark) {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(Color(hex: source.defaultAccentHex).opacity(0.18))
                Image(systemName: source.symbolName)
                    .font(.system(size: size * 0.56, weight: .semibold))
                    .foregroundStyle(Color(hex: source.defaultAccentHex))
            }
            .frame(width: size, height: size)
        }
    }
}
