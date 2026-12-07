#if os(macOS)
import AppKit
import SmartTubeIOSCore
import SwiftUI
import WebKit

// MARK: - MacWatchRightPanelView

/// Right-hand column of the YouTube-style Watch Page on macOS:
/// hosts the Live/Timed Chat Viewer, Up Next recommendations, Queue, and Chapters.
struct MacWatchRightPanelView: View {
    @Bindable var coordinator: MacPlayerCoordinator
    @Binding var selectedTab: AppSettings.WatchRightPanelTab
    @Environment(SettingsStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme

    enum RelatedFilter: String, CaseIterable {
        case all = "All"
        case sameChannel = "From Channel"
        case unwatched = "Unwatched"
    }

    @State private var relatedFilter: RelatedFilter = .all

    private var availableTabs: [AppSettings.WatchRightPanelTab] {
        var tabs: [AppSettings.WatchRightPanelTab] = []
        if store.settings.showRelatedVideosPanel {
            tabs.append(.upNext)
        }
        if store.settings.showLiveChatPanel {
            tabs.append(.chat)
        }
        tabs.append(.queue)
        if !coordinator.chapters.isEmpty {
            tabs.append(.chapters)
        }
        return tabs
    }

    var body: some View {
        VStack(spacing: 0) {
            panelTabBar
            Divider()
            Group {
                switch selectedTab {
                case .chat:
                    chatViewerContent
                case .upNext:
                    upNextContent
                case .queue:
                    queueContent
                case .chapters:
                    chaptersContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(
            store.settings.elevatedCardBackground(for: colorScheme),
            in: RoundedRectangle(
                cornerRadius: store.settings.resolvedCornerRadius == 0
                    ? 0 : store.settings.resolvedCornerRadius + 2,
                style: .continuous
            )
        )
        .overlay(
            RoundedRectangle(
                cornerRadius: store.settings.resolvedCornerRadius == 0
                    ? 0 : store.settings.resolvedCornerRadius + 2,
                style: .continuous
            )
            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .onChange(of: coordinator.watchDetails?.isLive) { _, isLive in
            if isLive == true && store.settings.showLiveChatPanel {
                selectedTab = .chat
            }
        }
    }

    // MARK: - Tab Bar

    private var panelTabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(availableTabs, id: \.self) { tab in
                    let isSelected = selectedTab == tab
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            selectedTab = tab
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: iconName(for: tab))
                                .font(.caption.weight(.semibold))
                            Text(label(for: tab))
                                .font(.subheadline.weight(.semibold))
                            let showLiveDot = coordinator.watchDetails?.isLive == true
                                || coordinator.liveChat?.hasNativeLiveChat == true
                            if tab == .chat && showLiveDot {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 7, height: 7)
                            } else if tab == .queue && !coordinator.queueVideos.isEmpty {
                                Text("\(coordinator.queueVideos.count)")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.primary.opacity(0.15), in: Capsule())
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            isSelected
                                ? store.settings.resolvedAccentColor
                                : Color.primary.opacity(0.06),
                            in: Capsule()
                        )
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    private func iconName(for tab: AppSettings.WatchRightPanelTab) -> String {
        switch tab {
        case .upNext: return "play.square.stack"
        case .chat: return "bubble.left.and.text.bubble.right.fill"
        case .queue: return "list.number"
        case .chapters: return "list.bullet.rectangle"
        }
    }

    private func label(for tab: AppSettings.WatchRightPanelTab) -> String {
        switch tab {
        case .upNext: return "Up Next"
        case .chat:
            return (coordinator.watchDetails?.isLive == true) ? "Live Chat" : "Chat"
        case .queue: return "Queue"
        case .chapters: return "Chapters"
        }
    }

    // MARK: - Chat Viewer

    @ViewBuilder
    private var chatViewerContent: some View {
        if let chat = coordinator.liveChat {
            @Bindable var bindableChat = chat
            let isLiveOrNative = chat.hasNativeLiveChat || coordinator.watchDetails?.isLive == true
            let timedMessages = chat.allTimedMessages(from: coordinator.commentsList)
            let messages: [LiveChatMessage] = chat.hasNativeLiveChat
                ? chat.displayedLiveMessages
                : chat.synthesizedMessages(
                    from: coordinator.commentsList,
                    currentPlaybackTime: coordinator.currentPlaybackTime
                )

            VStack(spacing: 0) {
                // Chat toolbar: Header + Always-Visible Search Bar + Interactive Timeline
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(isLiveOrNative ? Color.red : store.settings.resolvedAccentColor)
                                .frame(width: 8, height: 8)
                            let fallbackLabel = coordinator.watchDetails?.isLive == true
                                ? "Live Stream Chat"
                                : "Chat & Timed Moments"
                            Text(
                                chat.hasNativeLiveChat
                                    ? (chat.isReplayChat ? "Live Chat Replay" : "Live Chat")
                                    : fallbackLabel
                            )
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if isLiveOrNative {
                            Picker("Mode", selection: $bindableChat.sourceMode) {
                                ForEach(LiveChatController.ChatSourceMode.allCases, id: \.self) { mode in
                                    Text(mode == .nativeStream ? "Stream" : "Embed").tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                        } else {
                            Picker("Filter", selection: $bindableChat.vodFilter) {
                                ForEach(LiveChatController.VODFilter.allCases, id: \.self) { mode in
                                    Text(mode.rawValue).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                        }
                    }

                    // Prominent Chat Search Bar
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(
                                chat.filterQuery.isEmpty ? .secondary : store.settings.resolvedAccentColor
                            )
                        TextField(
                            "Search chat, @username, or keyword…",
                            text: Binding(
                                get: { chat.filterQuery },
                                set: { newValue in
                                    chat.filterQuery = newValue
                                    if !newValue.isEmpty && chat.sourceMode == .webEmbed {
                                        chat.sourceMode = .nativeStream
                                    }
                                }
                            )
                        )
                        .textFieldStyle(.plain)
                        .font(.caption)

                        if !chat.filterQuery.isEmpty {
                            Text("\(messages.count)")
                                .font(.caption2.monospacedDigit().weight(.bold))
                                .foregroundStyle(store.settings.resolvedAccentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    store.settings.resolvedAccentColor.opacity(0.14),
                                    in: Capsule()
                                )

                            Button {
                                chat.filterQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }

                        if chat.hasNativeLiveChat {
                            Button {
                                chat.isPausedByUser.toggle()
                            } label: {
                                Image(systemName: chat.isPausedByUser ? "play.circle.fill" : "pause.circle")
                                    .font(.caption)
                                    .foregroundStyle(
                                        chat.isPausedByUser ? store.settings.resolvedAccentColor : .secondary
                                    )
                            }
                            .buttonStyle(.plain)
                            .help(chat.isPausedByUser ? "Resume Live Chat" : "Pause Live Chat")
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

                    // Interactive Chat Timeline Heatmap + Playhead Scrubber
                    if coordinator.watchDetails?.isLive != true
                        && (coordinator.currentDuration > 0 || !timedMessages.isEmpty)
                    {
                        ChatTimelineScrubberView(
                            currentTime: coordinator.currentPlaybackTime,
                            duration: coordinator.currentDuration,
                            timedMessages: timedMessages,
                            chapters: coordinator.chapters,
                            accentColor: store.settings.resolvedAccentColor,
                            autoSync: $bindableChat.autoSyncTimeline,
                            onSeekAndJump: { targetSeconds in
                                coordinator.seek(to: targetSeconds)
                            }
                        )
                    }
                }
                .padding(10)

                Divider()

                if isLiveOrNative && chat.sourceMode == .webEmbed, let videoId = coordinator.currentVideo?.id {
                    YouTubeLiveChatEmbedView(videoId: videoId)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    if messages.isEmpty {
                        VStack(spacing: 10) {
                            if chat.isPolling || coordinator.isLoadingComments {
                                ProgressView()
                                Text("Loading chat stream…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Image(systemName: "bubble.left.and.bubble.right")
                                    .font(.title2)
                                    .foregroundStyle(.secondary)
                                Text(
                                    chat.filterQuery.isEmpty
                                        ? "No chat messages yet"
                                        : "No chat messages matching \"\(chat.filterQuery)\""
                                )
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                                if !chat.filterQuery.isEmpty {
                                    Button("Clear Search") {
                                        chat.filterQuery = ""
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                } else if coordinator.watchDetails?.isLive == true {
                                    Button("Switch to YouTube Live Embed") {
                                        chat.sourceMode = .webEmbed
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                } else {
                                    Button("Reload Comments Stream") {
                                        coordinator.refreshComments()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding()
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 8) {
                                    ForEach(messages) { msg in
                                        ChatBubbleRow(
                                            message: msg,
                                            accentColor: store.settings.resolvedAccentColor,
                                            onSeek: { sec in coordinator.seek(to: sec) }
                                        )
                                        .id(msg.id)
                                    }
                                }
                                .padding(10)
                            }
                            .onChange(of: messages.last?.id) { _, lastId in
                                guard chat.hasNativeLiveChat, !chat.isPausedByUser, let lastId else { return }
                                withAnimation(.easeOut(duration: 0.2)) {
                                    proxy.scrollTo(lastId, anchor: .bottom)
                                }
                            }
                            .onChange(of: Int(coordinator.currentPlaybackTime / 3.0)) { _, _ in
                                guard chat.autoSyncTimeline, !chat.isPausedByUser else { return }
                                let now = coordinator.currentPlaybackTime
                                if let closest = messages.last(where: {
                                    guard let off = $0.videoOffsetSeconds else { return false }
                                    return off <= now + 2
                                }) {
                                    withAnimation(.easeOut(duration: 0.22)) {
                                        proxy.scrollTo(closest.id, anchor: .center)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Up Next

    private var upNextContent: some View {
        @Bindable var store = store
        let filteredVideos: [Video] = {
            var list = coordinator.relatedVideos
            if store.settings.hideShorts {
                list = list.filter { !$0.isShort }
            }
            switch relatedFilter {
            case .all:
                break
            case .sameChannel:
                let targetChannel = coordinator.displayChannelTitle.lowercased()
                if !targetChannel.isEmpty {
                    list = list.filter { $0.channelTitle.lowercased() == targetChannel }
                }
            case .unwatched:
                list = list.filter { ($0.watchProgress ?? 0) < store.settings.hideWatchedThreshold }
            }
            return list
        }()

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(RelatedFilter.allCases, id: \.self) { f in
                            Button {
                                relatedFilter = f
                            } label: {
                                Text(f.rawValue)
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        relatedFilter == f ? Color.primary : Color.primary.opacity(0.07),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(
                                        relatedFilter == f
                                            ? (colorScheme == .dark ? Color.black : Color.white)
                                            : Color.primary
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Spacer(minLength: 4)
                Toggle("Autoplay", isOn: $store.settings.autoplayEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.caption)
                    .fixedSize()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if filteredVideos.isEmpty {
                VStack(spacing: 10) {
                    if coordinator.isLoadingDetails {
                        ProgressView()
                    } else {
                        Image(systemName: "film.stack")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text("No related videos found")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredVideos) { item in
                            WatchCompactVideoRow(
                                video: item,
                                cornerRadius: store.settings.resolvedCornerRadius == 0
                                    ? 0 : max(6, store.settings.resolvedCornerRadius - 2),
                                onSelect: { onSelectRelated(item) },
                                onQueue: { coordinator.addToQueue(item) }
                            )
                        }
                    }
                    .padding(10)
                }
            }
        }
    }

    @Environment(\.innerTubeAPI) private var api
    @Environment(AuthService.self) private var auth

    private func onSelectRelated(_ video: Video) {
        coordinator.open(
            video: video,
            api: api,
            settings: store.settings,
            authToken: auth.accessToken,
            sapisid: auth.sapisid
        )
    }

    // MARK: - Queue

    private var queueContent: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(coordinator.queueVideos.count) queued")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !coordinator.queueVideos.isEmpty {
                    Button("Clear") {
                        Task {
                            await CurrentQueueStore.shared.clear()
                            coordinator.refreshQueueSnapshot()
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if coordinator.queueVideos.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "list.number")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("Queue is empty")
                        .font(.subheadline.weight(.medium))
                    Text("Click + on any video to play it next.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(coordinator.queueVideos) { queued in
                            HStack(spacing: 8) {
                                WatchCompactVideoRow(
                                    video: queued,
                                    cornerRadius: store.settings.resolvedCornerRadius == 0
                                        ? 0 : max(6, store.settings.resolvedCornerRadius - 2),
                                    onSelect: { onSelectRelated(queued) },
                                    onQueue: nil
                                )
                                Button {
                                    coordinator.removeFromQueue(videoId: queued.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .padding(6)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(10)
                }
            }
        }
    }

    // MARK: - Chapters

    private var chaptersContent: some View {
        let currentSec = coordinator.currentPlaybackTime
        let chaps = coordinator.chapters
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(Array(chaps.enumerated()), id: \.element.id) { idx, chap in
                    let nextStart = idx + 1 < chaps.count ? chaps[idx + 1].startTime : Double.greatestFiniteMagnitude
                    let isActive = currentSec >= chap.startTime && currentSec < nextStart
                    Button {
                        coordinator.seek(to: chap.startTime)
                    } label: {
                        HStack(spacing: 10) {
                            Text(formatDuration(chap.startTime))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(isActive ? .white : store.settings.resolvedAccentColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    isActive
                                        ? store.settings.resolvedAccentColor
                                        : store.settings.resolvedAccentColor.opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 6)
                                )
                            Text(chap.title)
                                .font(.subheadline.weight(isActive ? .semibold : .regular))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            Spacer()
                        }
                        .padding(8)
                        .background(
                            isActive ? store.settings.resolvedAccentColor.opacity(0.10) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
        }
    }
}
#endif
