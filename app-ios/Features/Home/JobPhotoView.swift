import ImageIO
import SwiftUI
import Supabase

struct JobPhotoView: View {
    enum Layout { case card, detail }

    let job: MemberJob
    let layout: Layout
    var overrideURL: URL? = nil
    private var imageURL: URL? { overrideURL ?? job.photoURL }
    var onUnavailable: ((URL) -> Void)? = nil
    @State private var displayedURL: URL?
    @State private var photo: CGImage?
    @State private var showingPhoto = false

    var body: some View {
        VStack(spacing: 0) {
            if let url = imageURL, displayedURL == url, let photo {
                if layout == .card {
                    thumbnail(photo, ratio: 1)
                        .frame(width: 55, height: 55)
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.black.opacity(0.09), lineWidth: 0.5) }
                        .accessibilityHidden(true)
                } else {
                    Button { showingPhoto = true } label: {
                        let sourceRatio = CGFloat(photo.width) / CGFloat(photo.height)
                        thumbnail(photo, ratio: sourceRatio < 1.35 ? 1.55 : 1.9)
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.white).padding(9)
                                    .background(.black.opacity(0.55), in: .circle)
                                    .padding(9)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Ganzes Jobfoto ansehen")
                    .accessibilityIdentifier("job.detail.photo")
                    .sheet(isPresented: $showingPhoto) { fullPhoto(photo) }
                }
            }
        }
        .task(id: imageURL) {
            guard let url = imageURL else {
                displayedURL = nil
                photo = nil
                return
            }
            do {
                let image = try await JobPhotoStore.shared.image(at: url)
                try Task.checkCancellation()
                photo = image
                displayedURL = url
            } catch {
                guard !Task.isCancelled else { return }
                photo = nil
                displayedURL = nil
                onUnavailable?(url)
            }
        }
    }

    private func thumbnail(_ photo: CGImage, ratio: CGFloat) -> some View {
        let sourceRatio = CGFloat(photo.width) / CGFloat(photo.height)
        let narrowSource = sourceRatio < 1.35
        return Color.clear.aspectRatio(ratio, contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    let width = max(proxy.size.width, proxy.size.height * sourceRatio)
                    let height = width / sourceRatio
                    // Preserve more of the upper part of portrait compositions in a horizontal crop.
                    let verticalAnchor: CGFloat = narrowSource ? 0.20 : 0.5
                    Image(decorative: photo, scale: 1)
                        .resizable().frame(width: width, height: height)
                        .offset(x: (proxy.size.width - width) / 2,
                                y: (proxy.size.height - height) * verticalAnchor)
                }
            }
            .clipShape(.rect(cornerRadius: layout == .card ? 12 : 16))
            .contentShape(.rect)
    }

    private func fullPhoto(_ photo: CGImage) -> some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                Image(decorative: photo, scale: 1)
                    .resizable().scaledToFit()
                    .accessibilityHidden(false)
                    .accessibilityLabel("Foto zum Job „" + job.title + "“")
            }
            .navigationTitle("Jobfoto")
            #if os(iOS) || os(visionOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { showingPhoto = false }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private actor JobPhotoStore {
    static let shared = JobPhotoStore()
    private let cache = NSCache<NSURL, CGImage>()

    private init() { cache.totalCostLimit = 32 * 1024 * 1024 }

    func image(at url: URL) async throws -> CGImage {
        if JobBridgeWeb.isAppURL(url), url.path.hasPrefix("/api/jobs/photos/") {
            guard let id = UUID(uuidString: url.lastPathComponent), let owner = JobBridgeSupabaseClient.shared.auth.currentSession?.user.id
            else { throw URLError(.userAuthenticationRequired) }
            let encoded: String? = try await JobBridgeSupabaseClient.shared.rpc("read_job_photo", params: ["p_photo": id]).execute().value
            try Task.checkCancellation()
            guard let encoded, encoded.utf8.count <= 280_000, let bytes = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters),
                  JobBridgeSupabaseClient.shared.auth.currentSession?.user.id == owner,
                  let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { throw URLError(.noPermissionsToReadFile) }
            // Revalidate access on every open. This also covers drafts and jobs removed from the feed.
            return try thumbnail(source)
        }
        if let image = cache.object(forKey: url as NSURL) { return image }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.httpShouldHandleCookies = false
        let (file, response) = try await URLSession.shared.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              http.url?.scheme?.lowercased() == "https",
              let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { throw URLError(.cannotDecodeContentData) }
        let thumbnail = try thumbnail(source)
        cache.setObject(thumbnail, forKey: url as NSURL, cost: thumbnail.bytesPerRow * thumbnail.height)
        return thumbnail
    }

    private func thumbnail(_ source: CGImageSource) throws -> CGImage {
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1400
        ] as CFDictionary) else { throw URLError(.cannotDecodeContentData) }
        return image
    }
}
