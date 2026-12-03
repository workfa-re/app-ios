import CoreTransferable
import ImageIO
import PhotosUI
import Supabase
import SwiftUI
import UniformTypeIdentifiers

struct MemberPortraitPicker: View {
    let owner: UUID
    let previousURL: String?
    @EnvironmentObject private var session: JobBridgeSessionStore
    @State private var selection: PhotosPickerItem?
    @State private var saving = false
    @State private var failure: String?
    @State private var deleting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PhotosPicker(selection: $selection, matching: .images, preferredItemEncoding: .current) {
                Label(previousURL == nil ? "Profilbild hinzufügen" : "Profilbild ändern", systemImage: "photo")
            }
            if previousURL != nil {
                Button("Profilbild entfernen", role: .destructive) { deleting = true }.font(.subheadline)
            }
            if saving { ProgressView() }
            if let failure { Text(verbatim: failure).font(.footnote).foregroundStyle(.red) }
        }
        .disabled(saving)
        .onChange(of: selection) { _, item in
            guard let item else { return }
            Task { await save(item) }
        }
        .confirmationDialog("Profilbild entfernen?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Profilbild entfernen", role: .destructive) { Task { await save(nil) } }
            Button("Abbrechen", role: .cancel) {}
        }
    }

    private func save(_ item: PhotosPickerItem?) async {
        let client = JobBridgeSupabaseClient.shared
        guard !saving, session.userID == owner, client.auth.currentSession?.user.id == owner else { return }
        saving = true
        failure = nil
        defer { saving = false; selection = nil }
        do {
            var jpeg: AnyJSON = .null
            if let item {
                guard let photo = try await item.loadTransferable(type: PortraitFile.self) else { throw CocoaError(.fileReadCorruptFile) }
                jpeg = .string(photo.jpeg.base64EncodedString())
            }
            guard !Task.isCancelled, session.userID == owner else { return }
            try await client.rpc("set_member_portrait", params: [
                "p_owner": .string(owner.uuidString), "p_expected_url": previousURL.map(AnyJSON.string) ?? .null, "p_jpeg": jpeg
            ]).execute()
            await session.loadProfile()
        } catch {
            if let issue = error as? PostgrestError, issue.code == "40001" {
                await session.loadProfile()
                failure = "Das Profilbild wurde inzwischen geändert. Wähle dein Foto erneut aus."
            } else { failure = "Das Foto konnte nicht gespeichert werden. Versuche es mit einem anderen Bild erneut." }
        }
    }
}

private nonisolated struct PortraitFile: Transferable {
    let jpeg: Data
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { input in
            let url = input.file
            guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0, size <= 32 * 1024 * 1024,
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1024
                  ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
            let side = min(image.width, image.height)
            guard let square = image.cropping(to: CGRect(x: (image.width-side)/2, y: (image.height-side)/2, width: side, height: side)),
                  let context = CGContext(data: nil, width: 448, height: 448, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { throw CocoaError(.fileReadCorruptFile) }
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 448, height: 448))
            context.interpolationQuality = .high
            context.draw(square, in: CGRect(x: 0, y: 0, width: 448, height: 448))
            let data = NSMutableData()
            guard let resized = context.makeImage(),
                  let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(destination, resized, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
            guard CGImageDestinationFinalize(destination), data.length <= 196608 else { throw CocoaError(.fileWriteUnknown) }
            return PortraitFile(jpeg: data as Data)
        }
    }
}
