import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - ChannelViewModelTests
//
// Regression tests for GitHub issue #138: a channel's video list stopped after the first page
// (about 50 items). The Home tab's continuation tokens are per shelf and return no videos, so
// the list must page the Videos tab instead. Shorts are not in the Videos tab; they come from
// the Home shelf.

@Suite("ChannelViewModel pagination")
@MainActor
struct ChannelViewModelTests {

    private struct FetchFailure: Error {}

    private func video(_ id: String, isShort: Bool = false) -> Video {
        Video(id: id, title: "Video \(id)", channelTitle: "Channel", isShort: isShort)
    }

    private func loadedVM(
        home: [Video], homeToken: String? = "home_shelf_token", videosTab: VideoGroup,
        videosTabError: Error? = nil
    ) async -> (ChannelViewModel, MockInnerTubeAPI) {
        let mock = MockInnerTubeAPI()
        mock.channelResult = (
            Channel(id: "UCchannel", title: "Channel"),
            VideoGroup(title: "Home", videos: home, nextPageToken: homeToken)
        )
        mock.channelVideosResult = videosTab
        mock.channelVideosError = videosTabError
        let vm = ChannelViewModel(api: mock)
        await vm.loadAsync(channelId: "UCchannel")
        return (vm, mock)
    }

    @Test("load() takes the first page from the Videos tab, not the Home shelves")
    func firstPageComesFromVideosTab() async {
        let (vm, mock) = await loadedVM(
            home: [video("homeOnly1")],
            videosTab: VideoGroup(title: "V", videos: [video("grid1"), video("grid2")], nextPageToken: "grid_p2"))

        #expect(vm.videos.map(\.id) == ["grid1", "grid2"])
        #expect(
            mock.calls.map(\.method) == ["fetchChannel", "fetchChannelVideos"],
            "Home supplies the header, the Videos tab supplies the list")
        #expect(mock.calls.last?.args == ["UCchannel", "nil"])
    }

    @Test("loadMore() continues with the Videos tab token, never the Home token")
    func loadMoreUsesVideosTabToken() async {
        let (vm, mock) = await loadedVM(
            home: [video("homeOnly1")],
            videosTab: VideoGroup(title: "V", videos: [video("grid1")], nextPageToken: "grid_p2"))

        mock.channelVideosResult = VideoGroup(title: "V", videos: [video("grid2")], nextPageToken: "grid_p3")
        await vm.loadMoreAsync()

        #expect(vm.videos.map(\.id) == ["grid1", "grid2"])
        #expect(mock.calls.last?.args == ["UCchannel", "grid_p2"])

        mock.channelVideosResult = VideoGroup(title: "V", videos: [video("grid3")])
        await vm.loadMoreAsync()

        #expect(vm.videos.map(\.id) == ["grid1", "grid2", "grid3"])
        #expect(mock.calls.last?.args == ["UCchannel", "grid_p3"])
        #expect(
            !mock.calls.contains { $0.args.contains("home_shelf_token") },
            "The per-shelf Home token returns no videos and must not be sent")
    }

    @Test("Shorts from the Home shelf land in shorts, not in the paged video list")
    func shortsComeFromHome() async {
        let (vm, _) = await loadedVM(
            home: [video("homeShort1", isShort: true), video("homeVideo1")],
            videosTab: VideoGroup(title: "V", videos: [video("grid1")], nextPageToken: "grid_p2"))

        #expect(vm.shorts.map(\.id) == ["homeShort1"])
        #expect(vm.videos.map(\.id) == ["grid1"])
    }

    @Test("An empty Videos tab falls back to the Home videos")
    func emptyVideosTabFallsBackToHome() async {
        let (vm, _) = await loadedVM(
            home: [video("homeVideo1")], videosTab: VideoGroup(title: "V", videos: []))

        #expect(vm.videos.map(\.id) == ["homeVideo1"])
    }

    @Test("A failing Videos tab still shows the Home page and does not raise an error")
    func failingVideosTabFallsBackToHome() async {
        let (vm, _) = await loadedVM(
            home: [video("homeVideo1"), video("homeShort1", isShort: true)],
            videosTab: VideoGroup(title: "V", videos: []), videosTabError: FetchFailure())

        #expect(vm.videos.map(\.id) == ["homeVideo1", "homeShort1"])
        #expect(vm.shorts.map(\.id) == ["homeShort1"])
        #expect(vm.error == nil)
    }

    @Test("Channel videos inherit channel title, id, and avatar instead of view-count strings")
    func channelVideosInheritChannelMetadataAndAvatar() async {
        let avatar = URL(string: "https://yt3.ggpht.com/flamingo=s176-c")!
        let mock = MockInnerTubeAPI()
        mock.channelResult = (
            Channel(id: "UCflamingo", title: "Flamingo", thumbnailURL: avatar),
            VideoGroup(
                title: "Home",
                videos: [Video(id: "short1", title: "Short 1", channelTitle: "", isShort: true)]
            )
        )
        mock.channelVideosResult = VideoGroup(
            title: "Videos",
            videos: [
                Video(id: "v1", title: "SUZY SAYS.", channelTitle: ""),
                Video(id: "v2", title: "GTA VI", channelTitle: "1.7M views"),
            ],
            nextPageToken: "p2"
        )
        let vm = ChannelViewModel(api: mock)
        await vm.loadAsync(channelId: "UCflamingo")

        #expect(vm.videos.count == 2)
        #expect(vm.videos[0].channelTitle == "Flamingo")
        #expect(vm.videos[0].channelId == "UCflamingo")
        #expect(vm.videos[0].channelAvatarURL == avatar)
        #expect(vm.videos[1].channelTitle == "Flamingo")
        #expect(vm.videos[1].viewCount == 1_700_000)
        #expect(vm.videos[1].channelAvatarURL == avatar)
        #expect(vm.shorts.first?.channelTitle == "Flamingo")
        #expect(vm.shorts.first?.channelAvatarURL == avatar)

        mock.channelVideosResult = VideoGroup(
            title: "Videos",
            videos: [Video(id: "v3", title: "SAY CHEESE!", channelTitle: "419K views")]
        )
        await vm.loadMoreAsync()

        #expect(vm.videos.last?.channelTitle == "Flamingo")
        #expect(vm.videos.last?.viewCount == 419_000)
        #expect(vm.videos.last?.channelAvatarURL == avatar)
    }
}

@Suite("Channel search popularity")
struct ChannelViewModelTestsPopularity {
    @Test("abbreviated counts sort by numeric popularity, not display text")
    func counts() {
        #expect(InnerTubeAPI.subscriberPopularity("1.2M subscribers") == 1_200_000)
        #expect(InnerTubeAPI.subscriberPopularity("950K subscribers") == 950_000)
        #expect(InnerTubeAPI.subscriberPopularity("1,234 subscribers") == 1_234)
        #expect(InnerTubeAPI.subscriberPopularity(nil) == 0)
        #expect(InnerTubeAPI.subscriberPopularity("@handle") == 0)
        #expect(InnerTubeAPI.subscriberPopularity("2B subscribers") > InnerTubeAPI.subscriberPopularity("90M subscribers"))
    }
}

#if os(macOS)
@Suite("Keychain migration policy")
struct ChannelViewModelTestsKeychainMigration {
    private let token = Data("test-session".utf8)

    @Test("copies and verifies every entry before deleting legacy storage")
    func succeeds() {
        var stored: [String: Data] = [:]
        var removed = false
        let entries = ["access": token.base64EncodedString(), "refresh": token.base64EncodedString()]
        let result = MacLocalVaultStore.migrateEntries(entries, read: {
            stored[$0].map { .stored($0) } ?? .missing
        }, write: { stored[$0] = $1; return true }, removeLegacy: {
            #expect(stored.count == entries.count)
            removed = true
            return true
        })
        #expect(result && removed)
    }

    @Test("write failure, denied access, corrupt data, or failed readback retain legacy file")
    func failures() {
        for failure in 0..<4 {
            var removed = false
            let entries = ["access": failure == 2 ? "not base64!" : token.base64EncodedString()]
            let result = MacLocalVaultStore.migrateEntries(entries,
                read: { _ in failure == 1 ? .failure : .missing },
                write: { _, _ in failure != 0 },
                removeLegacy: { removed = true; return true })
            #expect(!result && !removed)
        }
    }

    @Test("retry keeps newer Keychain values rather than overwriting them")
    func preservesKeychain() {
        var wrote = false
        let result = MacLocalVaultStore.migrateEntries(["access": token.base64EncodedString()],
            read: { _ in .stored(Data("new-session".utf8)) },
            write: { _, _ in wrote = true; return true }, removeLegacy: { true })
        #expect(result && !wrote)
    }
}
#endif
