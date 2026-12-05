import Foundation
import Observation

// MARK: - ChannelAvatarStore

/// Persistent + in-memory cache of YouTube channel profile picture URLs keyed by `channelId`.
/// Populated directly when InnerTube video renderers include inline channel avatars, and
/// lazily resolved on demand via `fetchChannelThumbnailURL` for TVHTML5 / tile-only feeds.
@MainActor
@Observable
public final class ChannelAvatarStore {
    public static let shared = ChannelAvatarStore()

    private var entries: [String: String] = [:]
    @ObservationIgnored private var inFlightIds: Set<String> = []
    @ObservationIgnored private var failedIds: Set<String> = []
    @ObservationIgnored private var activeFetchCount: Int = 0
    @ObservationIgnored private var pendingQueue: [(channelId: String, api: any InnerTubeAPIProtocol)] = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    private static let maxConcurrentFetches = 4

    private init() {
        loadFromDisk()
    }

    public nonisolated static func normalizeURL(_ raw: String?) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        if raw.hasPrefix("//") {
            return URL(string: "https:\(raw)")
        }
        return URL(string: raw)
    }

    public func url(for channelId: String?) -> URL? {
        guard let channelId, !channelId.isEmpty, let str = entries[channelId] else { return nil }
        return URL(string: str)
    }

    public func record(channelId: String?, avatarURL: URL?) {
        guard let channelId, !channelId.isEmpty, let avatarURL else { return }
        let str = avatarURL.absoluteString
        guard entries[channelId] != str else { return }
        entries[channelId] = str
        schedulePersist()
    }

    public func resolveIfNeeded(channelId: String?, directURL: URL? = nil, using api: any InnerTubeAPIProtocol) {
        if let directURL {
            record(channelId: channelId, avatarURL: directURL)
            return
        }
        guard let channelId, !channelId.isEmpty else { return }
        guard entries[channelId] == nil,
            !inFlightIds.contains(channelId),
            !failedIds.contains(channelId)
        else { return }

        if activeFetchCount < Self.maxConcurrentFetches {
            startFetch(channelId: channelId, using: api)
        } else if !pendingQueue.contains(where: { $0.channelId == channelId }) {
            pendingQueue.append((channelId: channelId, api: api))
        }
    }

    private func startFetch(channelId: String, using api: any InnerTubeAPIProtocol) {
        inFlightIds.insert(channelId)
        activeFetchCount += 1
        Task { @MainActor [weak self] in
            let fetched = try? await api.fetchChannelThumbnailURL(channelId: channelId)
            guard let self else { return }
            self.inFlightIds.remove(channelId)
            self.activeFetchCount = max(0, self.activeFetchCount - 1)
            if let fetched {
                self.record(channelId: channelId, avatarURL: fetched)
            } else {
                self.failedIds.insert(channelId)
            }
            self.drainQueueIfPossible()
        }
    }

    private func drainQueueIfPossible() {
        while activeFetchCount < Self.maxConcurrentFetches, !pendingQueue.isEmpty {
            let next = pendingQueue.removeFirst()
            if entries[next.channelId] == nil && !inFlightIds.contains(next.channelId) {
                startFetch(channelId: next.channelId, using: next.api)
            }
        }
    }

    // MARK: - Persistence

    private static var cacheFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("SmartTube", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("channel_avatars_v1.json")
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: Self.cacheFileURL),
            let decoded = try? JSONDecoder().decode([String: String].self, from: data)
        else { return }
        entries = decoded
    }

    private func schedulePersist() {
        saveTask?.cancel()
        let snapshot = entries
        saveTask = Task.detached(priority: .utility) {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled,
                let data = try? JSONEncoder().encode(snapshot)
            else { return }
            let url = await MainActor.run { Self.cacheFileURL }
            try? data.write(to: url, options: .atomic)
        }
    }
}
