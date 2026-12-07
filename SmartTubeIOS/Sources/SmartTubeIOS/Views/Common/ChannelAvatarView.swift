import SmartTubeIOSCore
import SwiftUI

#if os(macOS)
import AppKit
private typealias AvatarPlatformImage = NSImage
#else
import UIKit
private typealias AvatarPlatformImage = UIImage
#endif

// MARK: - In-Memory Decoded Image Cache

@MainActor
private final class AvatarBitmapCache {
    static let shared = AvatarBitmapCache()
    private let cache = NSCache<NSURL, AvatarPlatformImage>()

    private init() {
        cache.countLimit = 400
    }

    func image(for url: URL) -> AvatarPlatformImage? {
        cache.object(forKey: url as NSURL)
    }

    func insert(_ image: AvatarPlatformImage, for url: URL) {
        cache.setObject(image, forKey: url as NSURL)
    }
}

// MARK: - ChannelAvatarView

/// Circular channel profile picture (PFP) with automatic InnerTube avatar lookup,
/// disk URL caching via `ChannelAvatarStore`, in-memory bitmap caching, and crisp
/// initial-letter fallback while loading.
public struct ChannelAvatarView: View {
    public let channelId: String?
    public let channelTitle: String
    public let avatarURL: URL?
    public var size: CGFloat = 28

    @Environment(\.innerTubeAPI) private var api
    @State private var loadedImage: Image?
    @State private var loadedURLString: String?

    public init(
        channelId: String?,
        channelTitle: String,
        avatarURL: URL? = nil,
        size: CGFloat = 28
    ) {
        self.channelId = channelId
        self.channelTitle = channelTitle
        self.avatarURL = avatarURL
        self.size = size
    }

    private var normalizedDirectURL: URL? {
        guard let avatarURL else { return nil }
        return ChannelAvatarStore.normalizeURL(avatarURL.absoluteString)
    }

    private var resolvedURL: URL? {
        normalizedDirectURL ?? ChannelAvatarStore.shared.url(for: channelId)
    }

    public var body: some View {
        let currentURL = resolvedURL
        ZStack {
            if let currentURL, loadedURLString == currentURL.absoluteString, let loadedImage {
                loadedImage
                    .resizable()
                    .scaledToFill()
            } else if let currentURL, let cached = AvatarBitmapCache.shared.image(for: currentURL) {
                platformSwiftUIImage(cached)
                    .resizable()
                    .scaledToFill()
            } else {
                fallbackBadge
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle()
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .task(id: "\(channelId ?? "")|\(normalizedDirectURL?.absoluteString ?? "")") {
            ChannelAvatarStore.shared.resolveIfNeeded(
                channelId: channelId,
                directURL: normalizedDirectURL,
                using: api
            )
        }
        .task(id: currentURL?.absoluteString) {
            guard let url = currentURL else { return }
            if loadedURLString == url.absoluteString, loadedImage != nil { return }
            if let cached = AvatarBitmapCache.shared.image(for: url) {
                loadedImage = platformSwiftUIImage(cached)
                loadedURLString = url.absoluteString
                return
            }
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                (response as? HTTPURLResponse)?.statusCode ?? 200 < 400,
                let platformImg = AvatarPlatformImage(data: data)
            else { return }
            AvatarBitmapCache.shared.insert(platformImg, for: url)
            loadedImage = platformSwiftUIImage(platformImg)
            loadedURLString = url.absoluteString
        }
    }

    private var fallbackBadge: some View {
        Circle()
            .fill(
                LinearGradient(
                    colors: [Color.secondary.opacity(0.26), Color.secondary.opacity(0.14)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay {
                let trimmed = channelTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if let first = trimmed.first {
                    Text(String(first).uppercased())
                        .font(.system(size: max(9, size * 0.42), weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                } else {
                    Image(systemName: "person.fill")
                        .font(.system(size: max(9, size * 0.44), weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
    }

    private func platformSwiftUIImage(_ image: AvatarPlatformImage) -> Image {
        #if os(macOS)
        Image(nsImage: image)
        #else
        Image(uiImage: image)
        #endif
    }
}
