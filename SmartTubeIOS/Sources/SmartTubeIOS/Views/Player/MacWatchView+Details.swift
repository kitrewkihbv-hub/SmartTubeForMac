#if os(macOS)
import AppKit
import SmartTubeIOSCore
import SwiftUI

// MARK: - MacWatchView Action Pills, Description & Comments

extension MacWatchView {

    var likeDislikeSegmentedPill: some View {
        let likeLabel: String = {
            if let rydLikes = coordinator.returnDislikes?.likes, rydLikes > 0 {
                return formatCompactCount(rydLikes)
            }
            return coordinator.watchDetails?.likeCountText ?? "Like"
        }()
        let dislikeLabel: String? = {
            guard store.settings.showReturnDislikeEstimate,
                let dislikes = coordinator.returnDislikes?.dislikes, dislikes > 0
            else { return nil }
            return formatCompactCount(dislikes)
        }()

        return HStack(spacing: 0) {
            Button {
                if auth.isSignedIn {
                    coordinator.toggleLike()
                } else {
                    flashBanner("Sign in to like videos")
                }
            } label: {
                let isLiked = coordinator.likeStatus == .like
                HStack(spacing: 6) {
                    Image(systemName: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                        .foregroundStyle(isLiked ? store.settings.resolvedAccentColor : .primary)
                    Text(likeLabel)
                        .font(.caption.weight(.semibold))
                }
                .padding(.leading, 13)
                .padding(.trailing, 10)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Rectangle()
                .fill(Color.primary.opacity(0.14))
                .frame(width: 1, height: 18)

            Button {
                if auth.isSignedIn {
                    coordinator.toggleDislike()
                } else {
                    flashBanner("Sign in to dislike videos")
                }
            } label: {
                let isDisliked = coordinator.likeStatus == .dislike
                HStack(spacing: 5) {
                    Image(systemName: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                        .foregroundStyle(isDisliked ? store.settings.resolvedAccentColor : .primary)
                    if let dislikeLabel {
                        Text(dislikeLabel)
                            .font(.caption.weight(.semibold))
                    }
                }
                .padding(.leading, 10)
                .padding(.trailing, 13)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .background(Color.primary.opacity(0.08), in: Capsule())
    }

    var playerChangerPill: some View {
        Menu {
            Section("Built-In Player Engine") {
                Button {
                    store.settings.useTOSPlayerOnMac = true
                    coordinator.switchEngine(useTOS: true)
                    flashBanner("Switched to IFrame Player")
                } label: {
                    if coordinator.isUsingTOSPlayer {
                        Label("IFrame Player (TOS-compliant)", systemImage: "checkmark")
                    } else {
                        Label("IFrame Player (TOS-compliant)", systemImage: "globe")
                    }
                }

                Button {
                    store.settings.useTOSPlayerOnMac = false
                    coordinator.switchEngine(useTOS: false)
                    flashBanner("Switched to Direct Stream (Ad-Free)")
                } label: {
                    if !coordinator.isUsingTOSPlayer {
                        Label("Direct Stream (AVPlayer — Ad-Free)", systemImage: "checkmark")
                    } else {
                        Label("Direct Stream (AVPlayer — Ad-Free)", systemImage: "bolt.shield.fill")
                    }
                }
            }

            if !coordinator.isUsingTOSPlayer, let avVM = coordinator.avVM {
                Section("Direct Stream Options") {
                    if !avVM.availableFormats.isEmpty {
                        Menu("Resolution (\(avVM.selectedFormat?.qualityLabel ?? "Auto"))") {
                            Button {
                                avVM.selectFormat(nil)
                            } label: {
                                if avVM.selectedFormat == nil {
                                    Label("Auto", systemImage: "checkmark")
                                } else {
                                    Text("Auto")
                                }
                            }
                            ForEach(avVM.availableFormats) { fmt in
                                Button {
                                    avVM.selectFormat(fmt)
                                } label: {
                                    let desc = fmt.codecShortLabel.isEmpty
                                        ? fmt.qualityLabel
                                        : "\(fmt.qualityLabel) · \(fmt.codecShortLabel)"
                                    if avVM.selectedFormat?.id == fmt.id {
                                        Label(desc, systemImage: "checkmark")
                                    } else {
                                        Text(desc)
                                    }
                                }
                            }
                        }
                    }

                    if !avVM.availableAudioTracks.isEmpty {
                        Menu("Audio Track") {
                            ForEach(avVM.availableAudioTracks) { track in
                                Button {
                                    avVM.selectAudioTrack(track)
                                } label: {
                                    let label = track.isOriginal ? "\(track.name) (Original)" : track.name
                                    if avVM.selectedAudioTrack?.id == track.id {
                                        Label(label, systemImage: "checkmark")
                                    } else {
                                        Text(label)
                                    }
                                }
                            }
                        }
                    }

                    Menu("Video Fit") {
                        ForEach(AppSettings.VideoGravityMode.allCases, id: \.self) { mode in
                            Button {
                                store.settings.videoGravityMode = mode
                            } label: {
                                let title = mode == .fit ? "Fit (Letterbox)" : "Fill (Crop)"
                                if store.settings.videoGravityMode == mode {
                                    Label(title, systemImage: "checkmark")
                                } else {
                                    Text(title)
                                }
                            }
                        }
                    }
                }
            }

            Divider()

            Section("Open Current Video in External Player") {
                ForEach(
                    AppSettings.MacExternalPlayer.allCases.filter { $0 != .builtIn },
                    id: \.self
                ) { target in
                    Button {
                        if coordinator.handOffCurrentVideo(to: target) {
                            flashBanner("Opened in \(target.rawValue)")
                        }
                    } label: {
                        Label("Open in \(target.rawValue)", systemImage: "arrow.up.forward.app")
                    }
                }
            }

            Menu("Default Player When Clicking Videos") {
                ForEach(AppSettings.MacExternalPlayer.allCases, id: \.self) { target in
                    Button {
                        store.settings.macExternalPlayer = target
                        flashBanner("Default player: \(target.rawValue)")
                    } label: {
                        if store.settings.macExternalPlayer == target {
                            Label(target.rawValue, systemImage: "checkmark")
                        } else {
                            Text(target.rawValue)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: coordinator.isUsingTOSPlayer ? "play.tv" : "bolt.shield.fill")
                Text(coordinator.isUsingTOSPlayer ? "IFrame" : "Direct")
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.08), in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Switch Built-In Player Engine or Open in External Player (IINA, VLC, mpv, Browser)")
    }

    var speedSelectorPill: some View {
        Menu {
            ForEach(store.settings.effectiveAvailableSpeeds, id: \.self) { speed in
                Button {
                    store.settings.playbackSpeed = speed
                    coordinator.setPlaybackSpeed(speed)
                } label: {
                    let text = speed == 1.0 ? "Normal (1×)" : String(format: "%.2g×", speed)
                    if abs(store.settings.playbackSpeed - speed) < 0.01 {
                        Label(text, systemImage: "checkmark")
                    } else {
                        Text(text)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                Text(
                    store.settings.playbackSpeed == 1.0
                        ? "1×"
                        : String(format: "%.2g×", store.settings.playbackSpeed)
                )
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.08), in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    var transportPills: some View {
        HStack(spacing: 4) {
            Button {
                coordinator.playPrevious()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.hasPreviousVideo)
            .opacity(coordinator.hasPreviousVideo ? 1 : 0.4)
            .help("Previous Video")

            Button {
                coordinator.seekRelative(-Double(store.settings.seekBackSeconds))
            } label: {
                Text("-\(store.settings.seekBackSeconds)s")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.plain)

            Button {
                coordinator.seekRelative(Double(store.settings.seekForwardSeconds))
            } label: {
                Text("+\(store.settings.seekForwardSeconds)s")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.plain)

            Button {
                coordinator.playNext()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.hasNextVideo)
            .opacity(coordinator.hasNextVideo ? 1 : 0.4)
            .help("Next Video")
        }
        .background(Color.primary.opacity(0.08), in: Capsule())
    }

    var saveMenuPill: some View {
        Menu {
            if let video = coordinator.currentVideo {
                Button {
                    coordinator.addToQueue(video)
                    flashBanner("Added to Queue")
                } label: {
                    Label("Add to Queue", systemImage: "text.badge.plus")
                }
                if auth.isSignedIn {
                    Button {
                        Task {
                            let token = try? await api.addToWatchLater(videoId: video.id)
                            WatchLaterMembershipStore.shared.markSaved(video, setVideoId: token)
                            flashBanner("Saved to Watch Later")
                        }
                    } label: {
                        Label("Save to Watch Later", systemImage: "bookmark")
                    }
                    Button {
                        playlistPickerMode = .copy
                    } label: {
                        Label("Save to Playlist…", systemImage: "music.note.list")
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "bookmark")
                Text("Save")
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.08), in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    var shareMenuPill: some View {
        Menu {
            if let video = coordinator.currentVideo, let url = video.shareURL {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    flashBanner("Copied YouTube link")
                } label: {
                    Label("Copy Link", systemImage: "doc.on.doc")
                }
                Button {
                    let secs = Int(coordinator.currentPlaybackTime)
                    let timed = "\(url.absoluteString)&t=\(secs)s"
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(timed, forType: .string)
                    flashBanner("Copied link at \(formatDuration(Double(secs)))")
                } label: {
                    Label("Copy Link at Current Time", systemImage: "clock.arrow.circlepath")
                }
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Label("Open in Default Browser", systemImage: "safari")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.and.arrow.up")
                Text("Share")
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.08), in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    var moreOptionsMenuPill: some View {
        Menu {
            Button {
                store.settings.loopEnabled.toggle()
            } label: {
                let icon = store.settings.loopEnabled ? "checkmark" : "repeat"
                Label("Loop Video", systemImage: icon)
            }
            Button {
                store.settings.ambientModeEnabled.toggle()
            } label: {
                let icon = store.settings.ambientModeEnabled ? "checkmark" : "sparkles"
                Label("Ambient Cinema Glow", systemImage: icon)
            }
            Button {
                store.settings.zenModeEnabled.toggle()
            } label: {
                let icon = store.settings.zenModeEnabled ? "checkmark" : "eye.slash"
                Label("Zen Mode (Hide Distractions)", systemImage: icon)
            }
            Divider()
            Menu("Player Engine") {
                Button {
                    store.settings.useTOSPlayerOnMac = true
                    coordinator.switchEngine(useTOS: true)
                } label: {
                    if coordinator.isUsingTOSPlayer {
                        Label("YouTube Embed (Recommended)", systemImage: "checkmark")
                    } else {
                        Text("YouTube Embed (Recommended)")
                    }
                }
                Button {
                    store.settings.useTOSPlayerOnMac = false
                    coordinator.switchEngine(useTOS: false)
                } label: {
                    if !coordinator.isUsingTOSPlayer {
                        Label("Direct Stream (AVPlayer)", systemImage: "checkmark")
                    } else {
                        Text("Direct Stream (AVPlayer)")
                    }
                }
            }
            if let cid = coordinator.displayChannelId, !cid.isEmpty {
                let isExcluded = store.settings.sponsorBlockExcludedChannels[cid] != nil
                Button {
                    if isExcluded {
                        store.settings.sponsorBlockExcludedChannels.removeValue(forKey: cid)
                        flashBanner("SponsorBlock re-enabled for channel")
                    } else {
                        store.settings.sponsorBlockExcludedChannels[cid] = coordinator.displayChannelTitle
                        flashBanner("Channel excluded from SponsorBlock")
                    }
                } label: {
                    let title = isExcluded
                        ? "Re-enable SponsorBlock on Channel"
                        : "Whitelist Channel in SponsorBlock"
                    Label(title, systemImage: "shield.lefthalf.filled")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.caption.weight(.bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.primary.opacity(0.08), in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    func actionPillButton(
        title: String,
        icon: String,
        isActive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                isActive ? store.settings.resolvedAccentColor : Color.primary.opacity(0.08),
                in: Capsule()
            )
            .foregroundStyle(isActive ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Description & Chapters Card

    var descriptionAndChaptersCard: some View {
        let viewsText = coordinator.watchDetails?.viewCountText
            ?? coordinator.currentVideo?.formattedViewCount
            ?? ""
        let pubText = coordinator.watchDetails?.publishedDateText
            ?? coordinator.currentVideo?.publishedTimeText
            ?? ""
        let rawDesc = coordinator.watchDetails?.descriptionText
            ?? coordinator.currentVideo?.description
            ?? ""

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if !viewsText.isEmpty {
                    Text(viewsText)
                        .font(.subheadline.weight(.semibold))
                }
                if !pubText.isEmpty {
                    Text(pubText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                if !coordinator.sponsorSegments.isEmpty {
                    Label("\(coordinator.sponsorSegments.count) SponsorBlock", systemImage: "shield.checkered")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.12), in: Capsule())
                }
                Spacer()
                if !rawDesc.isEmpty {
                    Button(isDescriptionExpanded ? "Show less" : "Show more") {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            isDescriptionExpanded.toggle()
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(store.settings.resolvedAccentColor)
                }
            }

            if !coordinator.chapters.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(coordinator.chapters) { chapter in
                            Button {
                                coordinator.seek(to: chapter.startTime)
                            } label: {
                                HStack(spacing: 6) {
                                    Text(formatDuration(chapter.startTime))
                                        .font(.caption2.monospacedDigit().weight(.bold))
                                        .foregroundStyle(store.settings.resolvedAccentColor)
                                    Text(chapter.title)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.primary.opacity(0.07), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if coordinator.isLoadingDetails && rawDesc.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading description…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if !rawDesc.isEmpty {
                Text(linkedDescription(rawDesc))
                    .font(.callout)
                    .foregroundStyle(.primary.opacity(0.92))
                    .lineLimit(isDescriptionExpanded ? nil : 3)
                    .textSelection(.enabled)
                    .onTapGesture {
                        if !isDescriptionExpanded {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                isDescriptionExpanded = true
                            }
                        }
                    }
            } else {
                Text("No description provided for this video.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            store.settings.elevatedCardBackground(for: colorScheme),
            in: RoundedRectangle(cornerRadius: store.settings.resolvedCornerRadius)
        )
    }

    // MARK: - Comments Section

    var commentsCard: some View {
        let allComments = coordinator.commentsList
        let trimmedSearch = commentsSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filteredComments: [Comment] = allComments.filter { comment in
            if commentsTimedOnly && findTimestamps(in: comment.text).isEmpty {
                return false
            }
            if !trimmedSearch.isEmpty {
                return comment.text.localizedCaseInsensitiveContains(trimmedSearch)
                    || comment.author.localizedCaseInsensitiveContains(trimmedSearch)
            }
            return true
        }
        let timedChatMessages = coordinator.liveChat?.allTimedMessages(from: allComments) ?? []

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Label(
                    allComments.isEmpty ? "Comments" : "\(allComments.count) Comments",
                    systemImage: "text.bubble"
                )
                .font(.headline)

                Spacer()

                Button {
                    commentsTimedOnly.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "clock")
                        Text("Timed Only")
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        commentsTimedOnly
                            ? store.settings.resolvedAccentColor.opacity(0.18)
                            : Color.primary.opacity(0.07),
                        in: Capsule()
                    )
                    .foregroundStyle(commentsTimedOnly ? store.settings.resolvedAccentColor : .secondary)
                }
                .buttonStyle(.plain)

                Button {
                    coordinator.refreshComments()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .help("Reload Comments")
            }

            if !allComments.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(
                            trimmedSearch.isEmpty ? .secondary : store.settings.resolvedAccentColor
                        )
                    TextField("Search comments, @author, or timestamps…", text: $commentsSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                    if !trimmedSearch.isEmpty {
                        Text("\(filteredComments.count) matches")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(store.settings.resolvedAccentColor)
                        Button {
                            commentsSearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

                if !timedChatMessages.isEmpty || coordinator.currentDuration > 0 {
                    ChatTimelineScrubberView(
                        currentTime: coordinator.currentPlaybackTime,
                        duration: coordinator.currentDuration,
                        timedMessages: timedChatMessages,
                        chapters: coordinator.chapters,
                        accentColor: store.settings.resolvedAccentColor,
                        autoSync: .constant(false),
                        onSeekAndJump: { sec in coordinator.seek(to: sec) }
                    )
                }
            }

            if coordinator.isLoadingComments && allComments.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Loading comments…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 12)
            } else if allComments.isEmpty {
                Text("Comments are turned off or unavailable for this video.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else if filteredComments.isEmpty {
                Text("No comments matched your filter.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(filteredComments) { comment in
                        CommentRowView(comment: comment)
                        if comment.id != filteredComments.last?.id {
                            Divider().opacity(0.5)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            store.settings.elevatedCardBackground(for: colorScheme),
            in: RoundedRectangle(cornerRadius: store.settings.resolvedCornerRadius)
        )
    }

    // MARK: - Helpers

    func linkedDescription(_ text: String) -> AttributedString {
        var attributed = AttributedString(text)
        for (range, seconds) in findTimestamps(in: text) {
            guard let attrRange = Range(range, in: attributed) else { continue }
            attributed[attrRange].link = URL(string: "smarttube://seek/\(Int(seconds))")
            attributed[attrRange].foregroundColor = store.settings.resolvedAccentColor
        }
        return attributed
    }

    func toggleFollowChannel(id: String) {
        let title = coordinator.displayChannelTitle.isEmpty ? "Channel" : coordinator.displayChannelTitle
        let avatar = coordinator.watchDetails?.channelAvatarURL
        Task {
            if isChannelFollowed {
                await LocalSubscriptionStore.shared.unfollow(channelId: id)
                isChannelFollowed = false
                flashBanner("Unfollowed \(title)")
            } else {
                let channel = LocalChannel(id: id, title: title, thumbnailURL: avatar)
                await LocalSubscriptionStore.shared.follow(channel)
                isChannelFollowed = true
                flashBanner("Following \(title)")
            }
        }
    }

    func formatCompactCount(_ count: Int) -> String {
        switch count {
        case 0..<1_000: return "\(count)"
        case 1_000..<1_000_000: return String(format: "%.1fK", Double(count) / 1_000)
        default: return String(format: "%.1fM", Double(count) / 1_000_000)
        }
    }

    func flashBanner(_ text: String) {
        withAnimation(.easeOut(duration: 0.18)) {
            statusBannerText = text
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if statusBannerText == text {
                withAnimation(.easeIn(duration: 0.2)) {
                    statusBannerText = nil
                }
            }
        }
    }
}
#endif
