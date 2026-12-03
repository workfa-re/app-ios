import ImageIO
import SwiftUI

struct ProfileAvatarImages {
    let url: URL
    let photo: CGImage
    let tabIcon: Image

    static func load(_ url: URL) async -> Self? {
        guard let photo = try? await thumbnail(url), !Task.isCancelled else { return nil }
        // A tab label needs a concrete Image. Render the circle at tab-icon scale once.
        let renderer = ImageRenderer(content: Image(decorative: photo, scale: 1)
            .resizable().scaledToFill().frame(width: 27, height: 27).clipShape(.circle))
        renderer.scale = 3
        guard let icon = renderer.cgImage else { return nil }
        return Self(url: url, photo: photo, tabIcon: Image(decorative: icon, scale: 3))
    }

    @concurrent nonisolated private static func thumbnail(_ url: URL) async throws -> CGImage? {
        let (file, response) = try await URLSession.shared.download(from: url)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              !Task.isCancelled, let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 256
        ] as CFDictionary)
    }
}
