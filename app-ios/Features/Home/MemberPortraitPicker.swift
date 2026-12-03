import CoreTransferable
import ImageIO
import PhotosUI
import Supabase
import SwiftUI
import UniformTypeIdentifiers

struct MemberEditorPortrait: View {
    let url: URL?
    let name: String
    var size: CGFloat = 44
    var draft: CGImage?

    var body: some View {
        Circle().fill(JobBridgeTheme.buttonBlue.opacity(0.10))
            .frame(width: size, height: size)
            .overlay {
                let initials = name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first)
                Text(verbatim: String(initials).uppercased())
                    .font(.system(size: size * 0.34, weight: .semibold)).foregroundStyle(JobBridgeTheme.accent)
            }
            .overlay {
                if let draft {
                    Image(decorative: draft, scale: 1).resizable().scaledToFill()
                } else if let url {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                    }
                }
            }
            .clipShape(.circle).accessibilityHidden(true)
    }
}

struct MemberPortraitPicker: View {
    let owner: UUID
    let name: String
    @EnvironmentObject private var session: JobBridgeSessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var expectedURL: String?
    @State private var selection: PhotosPickerItem?
    @State private var draft: PortraitFile?
    @State private var removing = false
    @State private var loading = false
    @State private var saving = false
    @State private var failure: String?

    init(owner: UUID, previousURL: String?, name: String) {
        self.owner = owner
        self.name = name
        _expectedURL = State(initialValue: previousURL)
    }

    private var hasChanges: Bool { draft != nil || removing }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    MemberEditorPortrait(url: removing ? nil : session.avatarURL, name: name, size: 132, draft: draft?.preview)
                    PhotosPicker(selection: $selection, matching: .images, preferredItemEncoding: .current) {
                        Label("Foto auswählen", systemImage: "photo")
                    }
                    .buttonStyle(.bordered).controlSize(.large).accessibilityIdentifier("profile.photo.choose")
                    if expectedURL != nil && !removing {
                        Button("Foto entfernen", role: .destructive) {
                            draft = nil
                            selection = nil
                            removing = true
                            failure = nil
                        }
                    }
                    if loading || saving { ProgressView() }
                    if let failure { Text(verbatim: failure).font(.footnote).foregroundStyle(.red) }
                }
                .padding().frame(maxWidth: .infinity)
                .disabled(saving || loading)
            }
            .navigationTitle("Profilbild")
            #if os(iOS) || os(visionOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Abbrechen").disabled(saving)
                        .accessibilityIdentifier("profile.photo.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Foto sichern") { Task { await save() } }
                        .disabled(saving || loading || !hasChanges)
                        .accessibilityIdentifier("profile.photo.save")
                }
            }
        }
        .interactiveDismissDisabled(saving || hasChanges)
        .task(id: selection) {
            guard let item = selection else { return }
            loading = true
            failure = nil
            defer { if !Task.isCancelled { loading = false; selection = nil } }
            do {
                guard let photo = try await item.loadTransferable(type: PortraitFile.self) else { throw CocoaError(.fileReadCorruptFile) }
                try Task.checkCancellation()
                draft = photo
                removing = false
            } catch {
                if !Task.isCancelled { failure = "Das Foto konnte nicht geöffnet werden. Wähle bitte ein anderes Bild." }
            }
        }
    }

    private func save() async {
        let client = JobBridgeSupabaseClient.shared
        guard !saving, !loading, hasChanges else { return }
        guard session.userID == owner, client.auth.currentSession?.user.id == owner else {
            failure = "Bitte melde dich erneut an."
            return
        }
        saving = true
        failure = nil
        defer { saving = false }
        do {
            try await client.rpc("set_member_portrait", params: [
                "p_owner": .string(owner.uuidString), "p_expected_url": expectedURL.map(AnyJSON.string) ?? .null,
                "p_jpeg": draft.map { AnyJSON.string($0.jpeg.base64EncodedString()) } ?? .null
            ]).execute()
            await session.loadProfile()
            if session.userID == owner { dismiss() }
        } catch {
            if let issue = error as? PostgrestError, issue.code == "40001" {
                await session.loadProfile()
                expectedURL = session.profile?.avatar
                draft = nil
                removing = false
                failure = "Dein Profilbild wurde inzwischen geändert. Wähle das gewünschte Foto erneut aus."
            } else { failure = "Das Foto konnte nicht gespeichert werden. Versuche es erneut." }
        }
    }
}

private nonisolated struct PortraitFile: Transferable {
    let jpeg: Data
    let preview: CGImage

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
            return PortraitFile(jpeg: data as Data, preview: resized)
        }
    }
}
