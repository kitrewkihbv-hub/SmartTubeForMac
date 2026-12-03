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
            Section("Default Built-In Player") {
                Button {
                    store.settings.useTOSPlayerOnMac = false
                    coordinator.switchEngine(useTOS: false)
                    flashBanner("Default player: Google Player")
                } label: {
                    if !coordinator.isUsingTOSPlayer {
                        Label("Google Player (Ad-Free Direct)", systemImage: "checkmark")
                    } else {
                        Label("Google Player (Ad-Free Direct)", systemImage: "play.rectangle.fill")
                    }
                }

                Button {
                    store.settings.useTOSPlayerOnMac = true
                    coordinator.switchEngine(useTOS: true)
                    flashBanner("Default player: YouTube Player")
                } label: {
                    if coordinator.isUsingTOSPlayer {
                        Label("YouTube Player (Embed)", systemImage: "checkmark")
                    } else {
                        Label("YouTube Player (Embed)", systemImage: "play.tv")
                    }
                }
            }

            if !coordinator.isUsingTOSPlayer, let googleVM = coordinator.googleVM {
                Section("Google Player Options") {
                    if !googleVM.qualityOptions.isEmpty {
                        Menu("Quality (\(googleVM.activeQualityDisplayLabel))") {
                            ForEach(googleVM.qualityOptions) { opt in
                                Button {
                                    googleVM.selectQuality(opt)
                                    flashBanner("Quality: \(opt.label)")
                                } label: {
                                    if googleVM.selectedQuality?.id == opt.id {
                                        Label(opt.label, systemImage: "checkmark")
                                    } else {
                                        Text(opt.label)
                                    }
                                }
                            }
                        }
                    }

                    if !googleVM.captions.availableCaptions.isEmpty {
                        Menu("Subtitles / CC (\(googleVM.captions.selectedCaption?.name ?? "Off"))") {
                            Button {
                                googleVM.selectCaption(nil)
                                flashBanner("Subtitles: Off")
                            } label: {
                                if googleVM.captions.selectedCaption == nil {
                                    Label("Off", systemImage: "checkmark")
                                } else {
                                    Text("Off")
                                }
                            }
                            ForEach(googleVM.captions.availableCaptions) { track in
                                let label = track.isAutoGenerated ? "\(track.name) (auto)" : track.name
                                Button {
                                    googleVM.selectCaption(track)
                                    flashBanner("Subtitles: \(track.name)")
                                } label: {
                                    if googleVM.captions.selectedCaption?.id == track.id {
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
                Button {
                    if coordinator.openDirectStreamInGoogleChrome() {
                        flashBanner("Opened direct stream in Google Chrome / Browser")
                    }
                } label: {
                    Label("Open Direct Stream in Google Chrome", systemImage: "play.square")
                }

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
                Image(systemName: coordinator.isUsingTOSPlayer ? "play.tv" : "play.rectangle.fill")
                Text(coordinator.isUsingTOSPlayer ? "YouTube" : "Google")
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.08), in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Switch default player between Google Player and YouTube Player, or open in an external player")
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

    #if ENABLE_DOWNLOADS
    @ViewBuilder
    var downloadActionPill: some View {
        let currentVid = coordinator.currentVideo
        let vidID = currentVid?.id ?? ""
        let existing = DownloadStore.shared.existingEntry(for: vidID)
        let isThisDownloading = downloadService.state.isActive && downloadService.activeVideoId == vidID

        if let existing {
            Menu {
                Button {
                    coordinator.open(
                        video: existing.video,
                        api: api,
                        settings: store.settings,
                        authToken: auth.accessToken,
                        sapisid: auth.sapisid,
                        forceBuiltIn: true
                    )
                    flashBanner("Playing offline MP4 in Google Player")
                } label: {
                    Label("Play Offline Copy", systemImage: "play.circle.fill")
                }

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([existing.fileURL])
                } label: {
                    Label("Show in Finder", systemImage: "folder")
                }

                Button {
                    exportDownloadedVideoCopy(existing)
                } label: {
                    Label("Save MP4 Copy As…", systemImage: "square.and.arrow.down")
                }

                Divider()

                Button(role: .destructive) {
                    DownloadStore.shared.remove(videoId: existing.videoId)
                    flashBanner("Removed offline download")
                } label: {
                    Label("Delete Offline Download", systemImage: "trash")
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(store.settings.resolvedAccentColor)
                    Text("Downloaded")
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(store.settings.resolvedAccentColor.opacity(0.14), in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Saved for offline playback in Downloads")
        } else if isThisDownloading {
            Button {
                downloadService.reset()
                flashBanner("Download cancelled")
            } label: {
                let pctText: String = {
                    switch downloadService.state {
                    case .fetching: return "Fetching…"
                    case .downloading(let p): return "Downloading \(Int((p * 100).rounded()))%"
                    case .saving: return "Saving MP4…"
                    default: return "Downloading…"
                    }
                }()
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(pctText)
                        .monospacedDigit()
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(store.settings.resolvedAccentColor.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .help("Click to cancel download")
        } else {
            Button {
                guard var v = currentVid else { return }
                if v.title.isEmpty { v.title = coordinator.displayTitle }
                if v.channelTitle.isEmpty { v.channelTitle = coordinator.displayChannelTitle }
                if (v.duration ?? 0) <= 0, coordinator.currentDuration > 0 {
                    v.duration = coordinator.currentDuration
                }
                downloadService.download(video: v)
                flashBanner("Downloading video to Downloads…")
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.down.circle")
                    Text("Download")
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(downloadService.state.isActive)
            .opacity(downloadService.state.isActive ? 0.5 : 1)
            .help("Download MP4 to watch offline in the Downloads tab")
        }
    }

    private func exportDownloadedVideoCopy(_ entry: DownloadedVideo) {
        let panel = NSSavePanel()
        let cleanTitle = entry.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: " -")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        panel.nameFieldStringValue = "\(cleanTitle.isEmpty ? entry.videoId : cleanTitle).mp4"
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let dest = panel.url {
            try? FileManager.default.removeItem(at: dest)
            try? FileManager.default.copyItem(at: entry.fileURL, to: dest)
            flashBanner("Saved MP4 to \(dest.lastPathComponent)")
        }
    }
    #endif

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
                        Label("YouTube IFrame Player", systemImage: "checkmark")
                    } else {
                        Text("YouTube IFrame Player")
                    }
                }
                Button {
                    store.settings.useTOSPlayerOnMac = false
                    coordinator.switchEngine(useTOS: false)
                } label: {
                    if !coordinator.isUsingTOSPlayer {
                        Label("Google Player (Direct — Ad-Free)", systemImage: "checkmark")
                    } else {
                        Text("Google Player (Direct — Ad-Free)")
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
