import SwiftUI
import Foundation

nonisolated enum ChatSharedLink: String, Identifiable {
    case photo, call
    var id: Self { self }
    var prefix: String { self == .photo ? "Foto: " : "FaceTime: " }
    var label: String { self == .photo ? "Geteiltes Foto" : "FaceTime-Anruf" }
    var icon: String { self == .photo ? "photo" : "phone" }

    func url(from input: String) -> URL? {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix(prefix) { value.removeFirst(prefix.count) }
        guard !value.contains(where: \.isWhitespace), value.utf8.count <= 1150,
              let url = URL(string: value), url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), url.user == nil, url.password == nil, url.port == nil
        else { return nil }
        switch self {
        case .photo:
            guard ["icloud.com", "www.icloud.com", "share.icloud.com"].contains(host),
                  (url.path.hasPrefix("/photos/") && url.path.count > 8)
                    || (url.path.hasPrefix("/sharedalbum/") && !(url.fragment ?? "").isEmpty) else { return nil }
        case .call:
            guard host == "facetime.apple.com", url.path == "/join",
                  !(url.fragment ?? url.query ?? "").isEmpty else { return nil }
        }
        return url
    }

    static func parse(_ text: String) -> (Self, URL)? {
        for kind in [Self.photo, .call] {
            if let url = kind.url(from: text) { return (kind, url) }
        }
        return nil
    }
    static func preview(_ text: String) -> String { parse(text)?.0.label ?? text }
}

import PhotosUI
import ImageIO
import UniformTypeIdentifiers

nonisolated struct ChatPhotoAttachment: Transferable, Identifiable {
    let id = UUID()
    let jpeg: Data
    let thumbnail: CGImage?
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { incoming in
            guard let source = CGImageSourceCreateWithURL(incoming.file as CFURL, nil) else { throw CocoaError(.fileReadCorruptFile) }
            for side in [1600, 1200, 900] {
                guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: side
                ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
                for quality in [0.78, 0.6, 0.45] {
                    let bytes = NSMutableData()
                    guard let dest = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil) else { continue }
                    CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                    if CGImageDestinationFinalize(dest), bytes.length <= 393_216 { return Self(jpeg: bytes as Data,thumbnail: CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:128] as CFDictionary)) }
                }
            }
            throw CocoaError(.fileReadTooLarge)
        }
    }
    static func image(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceThumbnailMaxPixelSize:1600,kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary)
    }
}

struct ChatInlinePhoto: View {
    let message: MemberMessage
    let direct: Bool
    let own: Bool
    @State private var picture: CGImage?
    @State private var failed = false
    @State private var retry = 0
    @State private var expanded = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var caption: String? {
        message.content.hasPrefix("📷 ") ? String(message.content.dropFirst(2)) : nil
    }

    var body: some View {
        Group {
            if let picture {
                let w = CGFloat(picture.width), h = CGFloat(picture.height)
                let scale = min(236 / w, 270 / h)
                let width = w * scale, height = h * scale
                let stampInside = width >= 90 && height >= 55 && caption == nil && !typeSize.isAccessibilitySize
                VStack(alignment: own ? .trailing : .leading, spacing: 4) {
                    Button { expanded = true } label: {
                        Image(decorative: picture, scale: 1).resizable()
                            .frame(width: width, height: height)
                            .overlay(alignment: .bottomTrailing) {
                                if stampInside {
                                    LinearGradient(colors: [.clear,.black.opacity(0.56)], startPoint: .top,endPoint: .bottom)
                                        .frame(height: 37)
                                        .overlay(alignment: .bottomTrailing) {
                                            ChatReceipt(message: message, own: own, overlaysPhoto: true)
                                                .padding(.trailing, 8).padding(.bottom, 5)
                                        }.allowsHitTesting(false)
                                }
                            }.clipShape(.rect(cornerRadius: 14))
                    }.buttonStyle(.plain).accessibilityLabel("Foto vergrößern")
                    if let caption {
                        Text(verbatim: caption).font(.body)
                            .frame(maxWidth: max(width, 120), alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    }
                    if !stampInside { ChatReceipt(message: message, own: own) }
                }
            } else if failed {
                Button("Foto erneut laden", systemImage: "arrow.clockwise") { retry += 1 }
                    .font(.subheadline).frame(minHeight: 44)
            } else { ProgressView("Foto laden").font(.footnote).padding(.vertical, 8) }
        }
        .task(id: retry) {
            do {
                failed = false
                let bytes = try await ChatActivityService.photo(message.id, direct: direct)
                let decoded = await Task.detached { ChatPhotoAttachment.image(bytes) }.value
                guard !Task.isCancelled else { return }
                picture = decoded; failed = decoded == nil
            } catch { if !Task.isCancelled { failed = true } }
        }
        .sheet(isPresented: $expanded) {
            NavigationStack {
                if let picture {
                    Image(decorative: picture, scale: 1).resizable().scaledToFit()
                        .navigationTitle("Foto")
                        .toolbar { ToolbarItem(placement: .confirmationAction) {
                            Button("Schließen", systemImage: "xmark") { expanded = false }
                        } }
                }
            }
        }
    }
}
