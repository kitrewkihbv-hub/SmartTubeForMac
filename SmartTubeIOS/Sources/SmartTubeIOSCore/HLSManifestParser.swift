import Foundation

// MARK: - HLS Master Manifest Parser
//
// Parses an HLS master playlist (M3U8) and returns a map of stream height → variant URL.
// Extracted from PlaybackQualityManager.fetchHLSVariantURLs (task #133, SRP-1).
//
// On iOS/macOS the parser prefers the H.264 (avc1) variant when both HEVC and H.264
// are present at the same resolution. On tvOS the first-seen variant is kept as-is
// (tvOS hardware decoders handle HEVC efficiently with lower power consumption).

/// Parses `manifestText` as an HLS master playlist and returns a map of
/// stream height (e.g. 1080) → absolute variant playlist URL.
///
/// - Parameters:
///   - manifestText: The raw text content of the `.m3u8` master playlist.
///   - baseURL: Base URL used to resolve relative URIs in the manifest.
/// - Returns: Dictionary mapping height in pixels to the best variant URL for that height.
public func parseHLSMasterManifest(_ manifestText: String, baseURL: URL) -> [Int: URL] {
    var variants: [Int: URL] = [:]
    var variantIsH264: [Int: Bool] = [:]
    let lines = manifestText.components(separatedBy: .newlines)
    var pendingHeight: Int? = nil
    var pendingIsH264: Bool = false

    for line in lines {
        let trimmed = line.trimmingCharacters(in: .whitespaces)

        if trimmed.hasPrefix("#EXT-X-STREAM-INF") {
            pendingHeight = nil
            pendingIsH264 = false

            if let range = trimmed.range(of: #"RESOLUTION=\d+x(\d+)"#, options: .regularExpression) {
                let match = String(trimmed[range])
                if let xIdx = match.firstIndex(of: "x"),
                    let height = Int(match[match.index(after: xIdx)...])
                {
                    pendingHeight = height
                }
            }
            if let codecsRange = trimmed.range(of: #"CODECS="[^"]*""#, options: .regularExpression) {
                pendingIsH264 = trimmed[codecsRange].contains("avc1")
            }

        } else if !trimmed.hasPrefix("#"), !trimmed.isEmpty, let height = pendingHeight {
            let variantURL: URL?
            if trimmed.hasPrefix("http") {
                variantURL = URL(string: trimmed)
            } else {
                variantURL = URL(string: trimmed, relativeTo: baseURL).map { $0.absoluteURL }
            }

            if let resolvedURL = variantURL {
                if variants[height] == nil {
                    variants[height] = resolvedURL
                    variantIsH264[height] = pendingIsH264
                } else {
                    #if !os(tvOS)
                    // iOS/macOS: upgrade HEVC variant to H.264 if one arrives later.
                    if !(variantIsH264[height] ?? false) && pendingIsH264 {
                        variants[height] = resolvedURL
                        variantIsH264[height] = true
                    }
                    #endif
                }
            }
            pendingHeight = nil
            pendingIsH264 = false

        } else if trimmed.hasPrefix("#") {
            // Any tag other than #EXT-X-STREAM-INF resets pending state so
            // we don't accidentally attach a URI from a different entry.
            if pendingHeight != nil, !trimmed.hasPrefix("#EXT-X-STREAM-INF") {
                pendingHeight = nil
                pendingIsH264 = false
            }
        }
    }

    return variants
}

/// Parses a map of stream height → variant URL from the HLS master manifest for a
/// specific dubbed-audio content ID. Used by switchHLSLanguage to update hlsVariantURLs.
/// If `contentID` is nil, returns original-audio variant URLs (no YT-EXT-AUDIO-CONTENT-ID).
public func parseHLSVariantURLsForLanguage(
    _ contentID: String?,
    from manifest: String,
    baseURL: URL
) -> [Int: URL] {
    let lines = manifest.components(separatedBy: "\n")
    var result: [Int: URL] = [:]
    var i = 0
    while i < lines.count {
        let line = lines[i].trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("#EXT-X-STREAM-INF:") {
            let hasContentID = line.contains("YT-EXT-AUDIO-CONTENT-ID=")
            let matches: Bool
            if let lang = contentID {
                matches =
                    line.contains("YT-EXT-AUDIO-CONTENT-ID=\"\(lang)\"")
                    || line.contains("YT-EXT-AUDIO-CONTENT-ID=\(lang)")
            } else {
                matches = !hasContentID
            }
            guard matches else {
                i += 2
                continue
            }

            var height = 0
            if let resRange = line.range(of: #"RESOLUTION=\d+x(\d+)"#, options: .regularExpression) {
                let resPart = String(line[resRange])
                if let h = resPart.components(separatedBy: "x").last.flatMap(Int.init) {
                    height = h
                }
            }
            i += 1
            while i < lines.count {
                let candidate = lines[i].trimmingCharacters(in: .whitespaces)
                if !candidate.isEmpty && !candidate.hasPrefix("#") { break }
                i += 1
            }
            if i < lines.count, height > 0 {
                let uriLine = lines[i].trimmingCharacters(in: .whitespaces)
                let resolved: URL?
                if uriLine.hasPrefix("http://") || uriLine.hasPrefix("https://") {
                    resolved = URL(string: uriLine)
                } else {
                    let baseDir = baseURL.deletingLastPathComponent()
                    resolved = URL(string: uriLine, relativeTo: baseDir).map { $0.absoluteURL }
                }
                if let url = resolved { result[height] = url }
            }
        }
        i += 1
    }
    return result
}

/// Parses an HLS master M3U8 manifest and returns a map of stream height → variant URL
/// for all streams present. Handles both absolute and relative URIs.
/// Returns one URL per quality level — the first variant seen per height (original audio when
/// available, first dubbed entry as fallback when the manifest omits no-CONTENT-ID variants).
public func parseHLSAllVariants(from manifest: String, baseURL: URL) -> [Int: URL] {
    let lines = manifest.components(separatedBy: "\n")
    var result: [Int: URL] = [:]
    var i = 0
    while i < lines.count {
        let line = lines[i].trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("#EXT-X-STREAM-INF:") {
            var height = 0
            if let resRange = line.range(of: #"RESOLUTION=\d+x(\d+)"#, options: .regularExpression) {
                let resPart = String(line[resRange])
                if let h = resPart.components(separatedBy: "x").last.flatMap(Int.init) {
                    height = h
                }
            }
            i += 1
            while i < lines.count {
                let candidate = lines[i].trimmingCharacters(in: .whitespaces)
                if !candidate.isEmpty && !candidate.hasPrefix("#") { break }
                i += 1
            }
            if i < lines.count, height > 0 {
                let uriLine = lines[i].trimmingCharacters(in: .whitespaces)
                let resolved: URL?
                if uriLine.hasPrefix("http://") || uriLine.hasPrefix("https://") {
                    resolved = URL(string: uriLine)
                } else {
                    let baseDir = baseURL.deletingLastPathComponent()
                    resolved = URL(string: uriLine, relativeTo: baseDir).map { $0.absoluteURL }
                }
                if let url = resolved, result[height] == nil {
                    // First entry per height wins — for YouTube's manifest order
                    // (original first, then dubbed per quality), this naturally
                    // selects the original audio variant.
                    result[height] = url
                }
            }
        }
        i += 1
    }
    return result
}

/// Parses an HLS master M3U8 manifest and returns the URL of the best stream at ≥ `minHeight`.
/// Handles both absolute URIs and relative paths (resolved against `baseURL`).
public func parseHLSBestVariant(from manifest: String, baseURL: URL, minHeight: Int) -> URL? {
    let lines = manifest.components(separatedBy: "\n")
    var bestHeight = 0
    var bestURL: URL?
    var i = 0
    while i < lines.count {
        let line = lines[i].trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("#EXT-X-STREAM-INF:") {
            // No CONTENT-ID guard needed: the `height > bestHeight` condition naturally
            // selects the first entry per quality level (original audio in YouTube's
            // manifest order, or the first dubbed entry if no original exists).
            // Extract height from RESOLUTION=WxH
            var height = 0
            if let resRange = line.range(of: #"RESOLUTION=\d+x(\d+)"#, options: .regularExpression) {
                let resPart = String(line[resRange])  // "RESOLUTION=1280x720"
                if let h = resPart.components(separatedBy: "x").last.flatMap(Int.init) {
                    height = h
                }
            }
            // Skip to next non-empty, non-comment line (the URI)
            i += 1
            while i < lines.count {
                let candidate = lines[i].trimmingCharacters(in: .whitespaces)
                if !candidate.isEmpty && !candidate.hasPrefix("#") { break }
                i += 1
            }
            if i < lines.count, height >= minHeight, height > bestHeight {
                let uriLine = lines[i].trimmingCharacters(in: .whitespaces)
                let resolved: URL?
                if uriLine.hasPrefix("http://") || uriLine.hasPrefix("https://") {
                    resolved = URL(string: uriLine)
                } else {
                    // Relative URI — resolve against the directory of the master manifest URL
                    let baseDir = baseURL.deletingLastPathComponent()
                    resolved = URL(string: uriLine, relativeTo: baseDir).map { $0.absoluteURL }
                }
                if let url = resolved {
                    bestHeight = height
                    bestURL = url
                }
            }
        }
        i += 1
    }
    return bestURL
}

/// Produces an AVFoundation-safe HLS master while preserving separate audio renditions.
/// YouTube's VisionOS master mixes H.264 and VP9 variants; tvOS may select an unsupported
/// VP9 entry even when resolution hints are set. Filtering the master (rather than loading
/// a video-only variant) keeps `EXT-X-MEDIA` audio groups and removes incompatible video.
///
/// - Parameters:
///   - minimumHeight: when set, only tiers at or above this height are kept. If no tier
///     qualifies, the single highest tier still `<= maximumHeight` is used as a fallback
///     — an explicit 1080p selection degrades to 720p, never silently to 480p/360p.
///   - maximumHeight: hard cap on the kept tier height.
///   - requiredVideoCodec: when set, only entries whose CODECS contain this substring are kept.
public func filterHLSMasterManifest(
    _ manifest: String,
    minimumHeight: Int? = nil,
    maximumHeight: Int,
    requiredVideoCodec: String?
) -> String {
    let lines = manifest.components(separatedBy: .newlines)

    func streamHeight(_ line: String) -> Int? {
        line.trimmingCharacters(in: .whitespaces)
            .range(of: #"RESOLUTION=\d+x(\d+)"#, options: .regularExpression)
            .map { String(line.trimmingCharacters(in: .whitespaces)[$0]) }
            .flatMap { $0.components(separatedBy: "x").last }
            .flatMap(Int.init)
    }

    func codecMatches(_ line: String) -> Bool {
        requiredVideoCodec.map { line.trimmingCharacters(in: .whitespaces).localizedCaseInsensitiveContains($0) } ?? true
    }

    /// Keeps a `STREAM-INF` entry (at index `i`) plus the URI line that immediately follows it.
    func keepEntry(at i: Int, into indices: inout Set<Int>) {
        indices.insert(i)
        var j = i + 1
        while j < lines.count {
            let next = lines[j].trimmingCharacters(in: .whitespaces)
            if next.isEmpty { j += 1; continue }
            if next.hasPrefix("#") { break }
            indices.insert(j)
            break
        }
    }

    var keep: Set<Int> = []
    var keptAnyVideoEntry = false

    // Pass 1 — exact tier: keep entries at >= minimumHeight (when set) and <= maximumHeight.
    var i = 0
    while i < lines.count {
        let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("#EXT-X-STREAM-INF:"),
            let height = streamHeight(trimmed),
            codecMatches(trimmed),
            height <= maximumHeight,
            minimumHeight.map({ height >= $0 }) ?? true
        {
            keep.insert(i)
            keepEntry(at: i, into: &keep)
            keptAnyVideoEntry = true
        }
        i += 1
    }

    // Pass 2 — fallback: no entry met minimumHeight, so keep only the single best
    // tier still at or under maximumHeight (best available <= target).
    if let minimumHeight, !keptAnyVideoEntry {
        keep.removeAll()
        let candidateHeights = lines.compactMap { line -> Int? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("#EXT-X-STREAM-INF:"), codecMatches(trimmed) else { return nil }
            return streamHeight(trimmed)
        }
        if let bestHeight = candidateHeights.filter({ $0 <= maximumHeight }).max() {
            i = 0
            while i < lines.count {
                let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("#EXT-X-STREAM-INF:"),
                    let height = streamHeight(trimmed),
                    height == bestHeight,
                    codecMatches(trimmed)
                {
                    keep.insert(i)
                    keepEntry(at: i, into: &keep)
                }
                i += 1
            }
        }
    }

    var output: [String] = []
    for (idx, line) in lines.enumerated() {
        if keep.contains(idx) {
            output.append(line)
            continue
        }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("#EXT-X-STREAM-INF:") {
            continue // dropped video variant header
        }
        if trimmed.hasPrefix("#EXT-X-MEDIA:"),
            trimmed.localizedCaseInsensitiveContains("TYPE=AUDIO")
        {
            // Keep the audio rendition, marked default so AVPlayer has something to play.
            if trimmed.contains("DEFAULT=NO") {
                output.append(line.replacingOccurrences(of: "DEFAULT=NO", with: "DEFAULT=YES"))
            } else if !trimmed.contains("DEFAULT=") {
                output.append(line + ",DEFAULT=YES")
            } else {
                output.append(line)
            }
            continue
        }
        if trimmed.hasPrefix("#") {
            output.append(line) // keep other tags (#EXTM3U, etc.)
        }
        // Dropped variant URI lines are omitted.
    }

    return output.joined(separator: "\n")
}

private func hlsMediaLineIsOriginalAudio(_ line: String) -> Bool {
    if line.localizedCaseInsensitiveContains("original")
        && !line.localizedCaseInsensitiveContains("dubbed")
    {
        return true
    }
    guard let encoded = extractQuotedHLSAttribute("YT-EXT-XTAGS", from: line) else {
        return false
    }
    let padded = encoded + String(repeating: "=", count: (4 - encoded.count % 4) % 4)
    guard let data = Data(base64Encoded: padded) else { return false }
    return data.range(of: Data("original".utf8)) != nil
        && data.range(of: Data("dubbed".utf8)) == nil
}
