import AppKit
import SwiftUI

/// Fine film grain for the sidebar panel. The noise is drawn once into a small tile
/// (from a fixed seed, so it never shimmers) and repeated; nothing is computed per frame.
enum Grain {
    static let tile: NSImage = makeTile(pixels: 128)

    /// Premultiplied RGBA noise: each pixel light or dark with a random strength.
    private static func makeTile(pixels: Int) -> NSImage {
        var seed: UInt32 = 0x5553_554E  // "USUN"
        var bytes = [UInt8](repeating: 0, count: pixels * pixels * 4)
        for pixel in 0..<(pixels * pixels) {
            // xorshift32: cheap and stable across launches.
            seed ^= seed << 13
            seed ^= seed >> 17
            seed ^= seed << 5
            let alpha = UInt8(truncatingIfNeeded: (seed >> 8) % 160)
            let level = (seed & 1) == 0 ? alpha : 0
            bytes[pixel * 4] = level
            bytes[pixel * 4 + 1] = level
            bytes[pixel * 4 + 2] = level
            bytes[pixel * 4 + 3] = alpha
        }
        let image = CGDataProvider(data: Data(bytes) as CFData).flatMap { provider in
            CGImage(
                width: pixels, height: pixels, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: pixels * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
            )
        }
        // Half the pixel size in points: one grain per Retina pixel.
        let size = NSSize(width: pixels / 2, height: pixels / 2)
        guard let image else { return NSImage(size: size) }
        return NSImage(cgImage: image, size: size)
    }
}

/// The grain over a surface, at a low opacity. It takes no clicks.
struct GrainOverlay: View {
    var opacity: Double = 0.07

    var body: some View {
        Image(nsImage: Grain.tile)
            .resizable(resizingMode: .tile)
            .opacity(opacity)
            .allowsHitTesting(false)
    }
}
