#if os(macOS)
import AppKit
import AVFoundation
import SmartTubeIOSCore
import SwiftUI

// MARK: - MacGooglePlayerView

/// Native hardware-accelerated macOS Google Chrome HTML5 player view.
///
/// Renders `AVPlayer` via `PlayerNSLayerView` (Metal / IOSurface hardware decoding) with
/// a pixel-accurate Google Chromium `<video>` control bar (`▶ 0:00 / 12:34`, inline volume
/// slider, fullscreen, `⋮` white floating menu with Download / Playback speed / Quality /
/// Picture in picture / Open in Google Chrome, and edge-to-edge white timeline scrubber).
struct MacGooglePlayerView: View {
    @Bindable var vm: MacGooglePlayerViewModel
    var videoGravity: AVLayerVideoGravity = .resizeAspect
    var isFullscreen: Bool = false
    var onLayerReady: ((AVPlayerLayer) -> Void)? = nil

    private enum PopupPage {
        case none
        case main
        case speed
        case quality
        case subtitles
        case subtitleStyle
    }

    @State private var showControls: Bool = true
    @State private var popupPage: PopupPage = .none
    @State private var isHoveringVolume: Bool = false
    @State private var isHoveringScrubber: Bool = false
    @State private var isDraggingScrubber: Bool = false
    @State private var dragScrubSeconds: Double = 0
    @State private var hideControlsTask: Task<Void, Never>?
    @State private var keyMonitor: Any?
    @State private var showTranscript: Bool = false
    @State private var transcriptSearch: String = ""

    private static let speedChoices: [(Double, String)] = [
        (0.25, "0.25x"),
        (0.5, "0.5x"),
        (0.75, "0.75x"),
        (1.0, "Normal"),
        (1.25, "1.25x"),
        (1.5, "1.5x"),
        (1.75, "1.75x"),
        (2.0, "2x"),
    ]

    private var controlsVisible: Bool {
        showControls || !vm.isPlaying || vm.isLoading || isDraggingScrubber || popupPage != .none
    }

    private var displayedTime: Double {
        isDraggingScrubber ? dragScrubSeconds : vm.currentTime
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black

            // 1. Hardware AVPlayerLayer Video Surface
            PlayerNSLayerView(
                player: vm.player,
                videoGravity: videoGravity,
                onLayerReady: onLayerReady
            )

            // 2. Stage Click / Double-Click Hit Surface
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    TapGesture(count: 2).onEnded {
                        popupPage = .none
                        vm.onToggleFullscreen?()
                        bumpControlsVisibility()
                    }
                )
                .simultaneousGesture(
                    TapGesture(count: 1).onEnded {
                        if popupPage != .none {
                            withAnimation(.easeOut(duration: 0.12)) {
                                popupPage = .none
                            }
                        } else {
                            vm.togglePlayPause()
                        }
                        bumpControlsVisibility()
                    }
                )

            // 3. Loading Spinner / Transient Status Message
            if vm.isLoading {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                    .padding(18)
                    .background(.black.opacity(0.45), in: Circle())
                    .allowsHitTesting(false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let err = vm.errorMessage {
                Text(err)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 10))
                    .allowsHitTesting(false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // 3b. Subtitles / Closed Captions Overlay (YouTube-style word-by-word reveal)
            googleSubtitleOverlay

            // 3c. Searchable Transcript Panel
            if showTranscript {
                HStack {
                    Spacer()
                    googleTranscriptPanel
                        .padding(.trailing, 14)
                        .padding(.vertical, 14)
                        .padding(.bottom, controlsVisible ? 58 : 0)
                }
                .zIndex(28)
            }

            // 4. Floating Google Chrome White `⋮` Popup Card
            if popupPage != .none {
                HStack {
                    Spacer()
                    googleOverflowMenuCard
                        .padding(.trailing, 16)
                        .padding(.bottom, 68)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomTrailing)))
                .zIndex(30)
            }

            // 5. Google Chromium Bottom Gradient Control Bar
            googleBottomControlBar
                .opacity(controlsVisible ? 1 : 0)
                .allowsHitTesting(controlsVisible)
                .animation(.easeInOut(duration: 0.18), value: controlsVisible)
                .zIndex(20)
        }
        .onContinuousHover { phase in
            switch phase {
            case .active:
                bumpControlsVisibility()
            case .ended:
                if vm.isPlaying && popupPage == .none && !isDraggingScrubber {
                    scheduleAutoHide(after: 0.9)
                }
            }
        }
        .onChange(of: vm.isPlaying) { _, playing in
            if playing {
                scheduleAutoHide(after: 2.5)
            } else {
                hideControlsTask?.cancel()
                showControls = true
            }
        }
        .onAppear {
            scheduleAutoHide(after: 2.8)
            installKeyboardShortcuts()
        }
        .onDisappear {
            hideControlsTask?.cancel()
            removeKeyboardShortcuts()
        }
    }

    // MARK: - Bottom Control Bar (Google Chromium Layout)

    private var googleBottomControlBar: some View {
        VStack(spacing: 8) {
            // Top controls row: Play + Timestamp on left | Volume + Fullscreen + ⋮ on right
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    if let onPrevious = vm.onPreviousVideo {
                        GoogleCircleIconButton(
                            systemName: "backward.end.fill",
                            helpText: "Previous video"
                        ) {
                            popupPage = .none
                            onPrevious()
                            bumpControlsVisibility()
                        }
                    }

                    GoogleCircleIconButton(
                        systemName: vm.isPlaying ? "pause.fill" : "play.fill",
                        helpText: vm.isPlaying ? "Pause (k)" : "Play (k)"
                    ) {
                        popupPage = .none
                        vm.togglePlayPause()
                        bumpControlsVisibility()
                    }

                    if let onNext = vm.onNextVideo {
                        GoogleCircleIconButton(
                            systemName: "forward.end.fill",
                            helpText: "Next video"
                        ) {
                            popupPage = .none
                            onNext()
                            bumpControlsVisibility()
                        }
                    }

                    Text("\(Self.formatTimestamp(displayedTime)) / \(Self.formatTimestamp(vm.duration))")
                        .font(.system(size: 13.5, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.55), radius: 2, y: 1)
                        .padding(.leading, 2)
                }

                Spacer(minLength: 12)

                HStack(spacing: 4) {
                    volumeControlGroup

                    GoogleCircleIconButton(
                        systemName: isFullscreen
                            ? "arrow.down.right.and.arrow.up.left"
                            : "arrow.up.left.and.arrow.down.right",
                        helpText: isFullscreen ? "Exit full screen (f)" : "Full screen (f)"
                    ) {
                        popupPage = .none
                        vm.onToggleFullscreen?()
                        bumpControlsVisibility()
                    }

                    GoogleCircleIconButton(
                        systemName: "ellipsis",
                        rotate90: true,
                        helpText: "More options"
                    ) {
                        withAnimation(.easeOut(duration: 0.14)) {
                            popupPage = (popupPage == .none) ? .main : .none
                        }
                        bumpControlsVisibility()
                    }
                }
            }

            // Bottom timeline scrubber row (Google Chromium edge-to-edge white progress bar)
            googleTimelineScrubber
        }
        .padding(.top, 34)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .background(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .black.opacity(0.48), location: 0.48),
                    .init(color: .black.opacity(0.86), location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)
        )
    }

    // MARK: - Inline Expanding Volume Control

    private var volumeControlGroup: some View {
        HStack(spacing: isHoveringVolume ? 6 : 0) {
            if isHoveringVolume {
                Slider(
                    value: Binding(
                        get: { Double(vm.isMuted ? 0 : vm.volume) },
                        set: { newVal in
                            vm.volume = Float(newVal)
                            if newVal > 0 && vm.isMuted {
                                vm.isMuted = false
                            }
                            bumpControlsVisibility()
                        }
                    ),
                    in: 0...1
                )
                .tint(.white)
                .frame(width: 72)
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }

            GoogleCircleIconButton(
                systemName: volumeIconName,
                helpText: vm.isMuted ? "Unmute (m)" : "Mute (m)"
            ) {
                vm.isMuted.toggle()
                bumpControlsVisibility()
            }
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.16)) {
                isHoveringVolume = hovering
            }
        }
    }

    private var volumeIconName: String {
        if vm.isMuted || vm.volume <= 0.01 {
            return "speaker.slash.fill"
        } else if vm.volume < 0.5 {
            return "speaker.wave.1.fill"
        } else {
            return "speaker.wave.2.fill"
        }
    }

    // MARK: - Timeline Scrubber

    private var googleTimelineScrubber: some View {
        GeometryReader { geo in
            let totalWidth = max(1, geo.size.width)
            let dur = max(vm.duration, 0.001)
            let playedFraction = vm.duration > 0 ? min(max(displayedTime / dur, 0), 1) : 0
            let bufferedFraction = vm.duration > 0 ? min(max(vm.bufferedTime / dur, 0), 1) : 0
            let barHeight: CGFloat = (isHoveringScrubber || isDraggingScrubber) ? 6 : 4

            ZStack(alignment: .leading) {
                // Unplayed track
                Capsule(style: .continuous)
                    .fill(.white.opacity(0.28))
                    .frame(height: barHeight)

                // Buffered track
                Capsule(style: .continuous)
                    .fill(.white.opacity(0.50))
                    .frame(width: totalWidth * bufferedFraction, height: barHeight)

                // SponsorBlock markers
                if vm.duration > 0 {
                    ForEach(vm.sponsorSegments, id: \.id) { seg in
                        let startFrac = min(max(seg.start / dur, 0), 1)
                        let endFrac = min(max(seg.end / dur, startFrac), 1)
                        let segWidth = max(2, totalWidth * (endFrac - startFrac))
                        Rectangle()
                            .fill(Color.green.opacity(0.85))
                            .frame(width: segWidth, height: barHeight)
                            .offset(x: totalWidth * startFrac)
                    }
                }

                // Played white bar
                Capsule(style: .continuous)
                    .fill(Color.white)
                    .frame(width: totalWidth * playedFraction, height: barHeight)

                // Scrubber thumb
                if isHoveringScrubber || isDraggingScrubber {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 13, height: 13)
                        .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                        .offset(x: min(max(0, totalWidth * playedFraction - 6.5), max(0, totalWidth - 13)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.12)) {
                    isHoveringScrubber = hovering
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard vm.duration > 0 else { return }
                        let frac = min(max(value.location.x / totalWidth, 0), 1)
                        isDraggingScrubber = true
                        dragScrubSeconds = frac * vm.duration
                        bumpControlsVisibility()
                    }
                    .onEnded { value in
                        guard vm.duration > 0 else {
                            isDraggingScrubber = false
                            return
                        }
                        let frac = min(max(value.location.x / totalWidth, 0), 1)
                        let target = frac * vm.duration
                        isDraggingScrubber = false
                        vm.seek(to: target)
                        bumpControlsVisibility()
                    }
            )
        }
        .frame(height: 16)
    }

    private func revealedSubtitleText(for cue: CaptionCue) -> String {
        let currentText: String
        let hasPerWordOffsets = cue.segments.contains { $0.offset > 0 }
        if hasPerWordOffsets {
            let elapsed = max(0, vm.currentTime - cue.startTime)
            let visible = cue.segments.filter { $0.offset <= elapsed }.map(\.text).joined()
            let trimmed = visible.trimmingCharacters(in: .whitespacesAndNewlines)
            currentText = trimmed.isEmpty ? (cue.segments.first?.text ?? cue.text) : trimmed
        } else {
            let words = cue.text.split(separator: " ", omittingEmptySubsequences: true)
            let duration = max(cue.endTime - cue.startTime, 0.25)
            let elapsed = max(0, vm.currentTime - cue.startTime)
            let progress = min(1.0, elapsed / (duration * 0.85))
            let visibleCount = max(1, Int(ceil(Double(words.count) * progress)))
            currentText = words.prefix(visibleCount).joined(separator: " ")
        }

        // Include previous recent cue so line 1 stays visible while line 2 streams in
        let cues = vm.captionsManager.captionCues
        var combined = currentText
        if let idx = cues.lastIndex(where: { $0.startTime == cue.startTime }), idx > 0 {
            let prev = cues[idx - 1]
            if cue.startTime - prev.endTime < 4.0 {
                combined = prev.text + " " + currentText
            }
        }

        // Wrap into lines and keep only the last 2 lines (YouTube roll-up)
        let maxLineChars = isFullscreen ? 54 : 42
        let words = combined.replacingOccurrences(of: "\n", with: " ")
            .split(separator: " ", omittingEmptySubsequences: true)
        var lines: [String] = []
        var currentLine = ""
        for word in words {
            if currentLine.isEmpty {
                currentLine = String(word)
            } else if currentLine.count + 1 + word.count <= maxLineChars {
                currentLine += " " + word
            } else {
                lines.append(currentLine)
                currentLine = String(word)
            }
        }
        if !currentLine.isEmpty {
            lines.append(currentLine)
        }
        return lines.suffix(2).joined(separator: "\n")
    }

    private var subtitleFontSize: CGFloat {
        switch vm.settings.subtitleFontSize {
        case "Small": return isFullscreen ? 16 : 13
        case "Large": return isFullscreen ? 26 : 19
        case "XL": return isFullscreen ? 32 : 23
        default: return isFullscreen ? 21 : 15
        }
    }

    private var subtitleColor: Color {
        switch vm.settings.subtitleTextColor {
        case "Yellow": return .yellow
        case "Cyan": return .cyan
        default: return .white
        }
    }

    private var subtitleBgOpacity: Double {
        switch vm.settings.subtitleBackgroundStyle {
        case "None": return 0.0
        case "Translucent": return 0.45
        default: return 0.78
        }
    }

    @ViewBuilder
    private var googleSubtitleOverlay: some View {
        if let cue = vm.captionsManager.currentCaptionCue, !cue.text.isEmpty {
            VStack {
                Spacer()
                Text(cue.text)
                    .font(.system(size: subtitleFontSize, weight: .medium))
                    .foregroundStyle(subtitleColor)
                    .shadow(color: .black.opacity(0.95), radius: 1.5, x: 0, y: 1)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Color.black.opacity(subtitleBgOpacity),
                        in: RoundedRectangle(cornerRadius: 4)
                    )
                    .padding(.horizontal, 32)
                    .padding(.bottom, controlsVisible ? 74 : 24)
            }
            .allowsHitTesting(false)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .zIndex(25)
        }
    }

    private var googleTranscriptPanel: some View {
        let cues = vm.captionsManager.captionCues
        let query = transcriptSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = query.isEmpty ? cues : cues.filter { $0.text.lowercased().contains(query) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Transcript")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    showTranscript = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
            }
            TextField("Search subtitles...", text: $transcriptSearch)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
            if filtered.isEmpty {
                Text(cues.isEmpty ? "Select a subtitle track first." : "No matching lines.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.65))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(filtered, id: \.startTime) { cue in
                            transcriptRow(for: cue)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 280)
        .frame(maxHeight: 340)
        .background(.black.opacity(0.84), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(.white.opacity(0.15), lineWidth: 1)
        )
    }

    private func transcriptRow(for cue: CaptionCue) -> some View {
        let isCurrent = vm.captionsManager.currentCaptionCue?.startTime == cue.startTime
        return Button {
            vm.seek(to: cue.startTime)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Text(Self.formatTimestamp(cue.startTime))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
                Text(cue.text)
                    .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? .yellow : .white)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(
                isCurrent ? Color.white.opacity(0.14) : Color.clear,
                in: RoundedRectangle(cornerRadius: 5)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Google Chrome White Floating `⋮` Overflow Menu

    private var googleOverflowMenuCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch popupPage {
            case .none:
                EmptyView()

            case .main:
                if !vm.video.isOfflineLocal {
                    GoogleMenuRowButton(
                        icon: "arrow.down.to.line",
                        title: "Download",
                        trailingText: nil,
                        showChevron: false
                    ) {
                        popupPage = .none
                        vm.onRequestDownload?()
                    }
                }

                GoogleMenuRowButton(
                    icon: "gauge.with.needle",
                    title: "Playback speed",
                    trailingText: speedDisplayLabel(vm.playbackSpeed),
                    showChevron: true
                ) {
                    popupPage = .speed
                }

                if !vm.qualityOptions.isEmpty {
                    GoogleMenuRowButton(
                        icon: "slider.horizontal.3",
                        title: "Quality",
                        trailingText: vm.qualityLabel,
                        showChevron: true
                    ) {
                        popupPage = .quality
                    }
                }

                GoogleMenuRowButton(
                    icon: "captions.bubble",
                    title: "Subtitles",
                    trailingText: vm.captionsManager.selectedCaption?.name
                        ?? (vm.captionsManager.availableCaptions.isEmpty ? "None" : "Off"),
                    showChevron: !vm.captionsManager.availableCaptions.isEmpty
                ) {
                    if !vm.captionsManager.availableCaptions.isEmpty {
                        popupPage = .subtitles
                    }
                }

                GoogleMenuRowButton(
                    icon: "pip.enter",
                    title: "Picture in picture",
                    trailingText: nil,
                    showChevron: false
                ) {
                    popupPage = .none
                    vm.onTogglePiP?()
                }

                let browserTitle = MacGooglePlayerViewModel.installedGoogleChromeAppURL() != nil
                    ? "Open in Google Chrome"
                    : "Open in Browser"
                GoogleMenuRowButton(
                    icon: "globe",
                    title: browserTitle,
                    trailingText: nil,
                    showChevron: false
                ) {
                    popupPage = .none
                    if let onOpenInChrome = vm.onOpenInChrome {
                        onOpenInChrome()
                    } else {
                        _ = vm.openCurrentStreamInGoogleChrome()
                    }
                }

            case .speed:
                GoogleMenuBackHeader(title: "Playback speed") {
                    popupPage = .main
                }
                Divider().background(Color.black.opacity(0.08))
                ForEach(Self.speedChoices, id: \.0) { speed, label in
                    GoogleMenuCheckRow(
                        title: label,
                        isSelected: abs(vm.playbackSpeed - speed) < 0.02
                    ) {
                        vm.setPlaybackSpeed(speed)
                        popupPage = .none
                    }
                }

            case .subtitles:
                GoogleMenuBackHeader(title: "Subtitles") {
                    popupPage = .main
                }
                Divider().background(Color.black.opacity(0.08))
                GoogleMenuRowButton(
                    icon: "textformat.size",
                    title: "Customize Style",
                    trailingText: vm.settings.subtitleFontSize,
                    showChevron: true
                ) {
                    popupPage = .subtitleStyle
                }
                GoogleMenuRowButton(
                    icon: "text.magnifyingglass",
                    title: "Transcript & Search",
                    trailingText: showTranscript ? "On" : "Off",
                    showChevron: false
                ) {
                    showTranscript.toggle()
                    popupPage = .none
                }
                Divider().background(Color.black.opacity(0.08))
                GoogleMenuCheckRow(
                    title: "Off",
                    isSelected: vm.captionsManager.selectedCaption == nil
                ) {
                    vm.captionsManager.selectCaption(nil, currentTime: vm.currentTime)
                    popupPage = .none
                }
                ForEach(vm.captionsManager.availableCaptions) { track in
                    GoogleMenuCheckRow(
                        title: track.name,
                        isSelected: vm.captionsManager.selectedCaption?.id == track.id
                    ) {
                        vm.captionsManager.selectCaption(track, currentTime: vm.currentTime)
                        popupPage = .none
                    }
                }

            case .subtitleStyle:
                GoogleMenuBackHeader(title: "Subtitle Style") {
                    popupPage = .subtitles
                }
                Divider().background(Color.black.opacity(0.08))
                ForEach(["Small", "Medium", "Large", "XL"], id: \.self) { size in
                    GoogleMenuCheckRow(
                        title: "Size: \(size)",
                        isSelected: vm.settings.subtitleFontSize == size
                    ) {
                        vm.settings.subtitleFontSize = size
                    }
                }
                Divider().background(Color.black.opacity(0.08))
                ForEach(["Dark", "Translucent", "None"], id: \.self) { bg in
                    GoogleMenuCheckRow(
                        title: "Background: \(bg)",
                        isSelected: vm.settings.subtitleBackgroundStyle == bg
                    ) {
                        vm.settings.subtitleBackgroundStyle = bg
                    }
                }
                Divider().background(Color.black.opacity(0.08))
                ForEach(["White", "Yellow", "Cyan"], id: \.self) { color in
                    GoogleMenuCheckRow(
                        title: "Color: \(color)",
                        isSelected: vm.settings.subtitleTextColor == color
                    ) {
                        vm.settings.subtitleTextColor = color
                    }
                }

            case .quality:
                GoogleMenuBackHeader(title: "Quality") {
                    popupPage = .main
                }
                Divider().background(Color.black.opacity(0.08))
                ForEach(vm.qualityOptions) { opt in
                    GoogleMenuCheckRow(
                        title: opt.label,
                        isSelected: vm.selectedQuality?.id == opt.id
                    ) {
                        vm.selectQuality(opt)
                        popupPage = .none
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .frame(width: 296)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white)
                .shadow(color: .black.opacity(0.42), radius: 18, y: 6)
        )
    }

    // MARK: - Helpers

    private func bumpControlsVisibility() {
        showControls = true
        scheduleAutoHide(after: 2.6)
    }

    private func scheduleAutoHide(after seconds: Double) {
        hideControlsTask?.cancel()
        guard vm.isPlaying, popupPage == .none, !isDraggingScrubber else { return }
        hideControlsTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            if vm.isPlaying && popupPage == .none && !isDraggingScrubber && !isHoveringVolume {
                showControls = false
            }
        }
    }

    private func speedDisplayLabel(_ speed: Double) -> String {
        if abs(speed - 1.0) < 0.02 { return "Normal" }
        return String(format: "%gx", speed)
    }

    private static func formatTimestamp(_ rawSeconds: Double) -> String {
        guard rawSeconds.isFinite && rawSeconds > 0 else { return "0:00" }
        let total = Int(rawSeconds.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    private func installKeyboardShortcuts() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Ignore shortcuts when typing inside any text field / search bar / comment field
            if let responder = NSApp.keyWindow?.firstResponder,
                responder is NSTextView || responder is NSTextField
            {
                return event
            }
            // Ignore cmd/ctrl/opt modified shortcuts
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags.contains(.command) || flags.contains(.control) || flags.contains(.option) {
                return event
            }

            switch event.keyCode {
            case 49: // Space
                vm.togglePlayPause()
                bumpControlsVisibility()
                return nil
            case 123: // Left arrow
                vm.seekRelative(-5)
                bumpControlsVisibility()
                return nil
            case 124: // Right arrow
                vm.seekRelative(5)
                bumpControlsVisibility()
                return nil
            default:
                break
            }

            guard let chars = event.charactersIgnoringModifiers?.lowercased() else {
                return event
            }
            switch chars {
            case "k":
                vm.togglePlayPause()
                bumpControlsVisibility()
                return nil
            case "j":
                vm.seekRelative(-10)
                bumpControlsVisibility()
                return nil
            case "l":
                vm.seekRelative(10)
                bumpControlsVisibility()
                return nil
            case "m":
                vm.isMuted.toggle()
                bumpControlsVisibility()
                return nil
            case "f":
                vm.onToggleFullscreen?()
                bumpControlsVisibility()
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyboardShortcuts() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}

// MARK: - Subviews & Styling Helpers

private extension Video {
    var isOfflineLocal: Bool {
        localFileURL != nil
    }
}

private struct GoogleCircleIconButton: View {
    let systemName: String
    var rotate90: Bool = false
    let helpText: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14.5, weight: .semibold))
                .rotationEffect(rotate90 ? .degrees(90) : .zero)
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(
                    Circle()
                        .fill(hovering ? Color.white.opacity(0.16) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .help(helpText)
        .onHover { hovering = $0 }
    }
}

private struct GoogleMenuRowButton: View {
    let icon: String
    let title: String
    let trailingText: String?
    let showChevron: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Color(red: 0.13, green: 0.13, blue: 0.14))
                    .frame(width: 18)

                Text(title)
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(Color(red: 0.13, green: 0.13, blue: 0.14))

                Spacer(minLength: 6)

                if let trailingText {
                    Text(trailingText)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color(red: 0.37, green: 0.39, blue: 0.41))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                if showChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(red: 0.37, green: 0.39, blue: 0.41))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovering ? Color.black.opacity(0.06) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct GoogleMenuBackHeader: View {
    let title: String
    let onBack: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: onBack) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(red: 0.13, green: 0.13, blue: 0.14))
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Color(red: 0.13, green: 0.13, blue: 0.14))
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(hovering ? Color.black.opacity(0.06) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct GoogleMenuCheckRow: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color(red: 0.13, green: 0.13, blue: 0.14))
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 16)

                Text(title)
                    .font(.system(size: 13.5, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(Color(red: 0.13, green: 0.13, blue: 0.14))

                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(hovering ? Color.black.opacity(0.06) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
#endif
