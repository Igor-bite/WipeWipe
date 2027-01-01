import Foundation
import Synchronization
import Testing
@testable import AppUpdate

private func release(_ version: String) -> GitHubRelease {
    let name = "WipeWipe-\(version).zip"
    let asset = GitHubRelease.Asset(name: name, size: 10, digest: nil, downloadURL: URL(string: "https://example.com/\(name)")!)
    return GitHubRelease(tag: "v\(version)", notes: "notes", pageURL: URL(string: "https://example.com/v\(version)")!, assets: [asset])
}

@MainActor private final class Env {
    final class Feed: ReleaseFetching, @unchecked Sendable {
        let result = Mutex<Result<GitHubRelease, ReleaseFeedError>>(.success(release("0.2.0")))
        func latestRelease() async throws -> GitHubRelease { try result.withLock { $0 }.get() }
    }
    struct Downloader: UpdateDownloading {
        func download(
            _ asset: GitHubRelease.Asset, into directory: URL, progress: @escaping @Sendable (Double) -> Void
        ) async throws -> URL {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appending(path: asset.name)
            try Data(count: asset.size).write(to: file)
            return file
        }
    }
    struct Verifier: UpdateVerifying {
        let root: URL
        let rejects: Bool
        func verify(archive: URL, offer: UpdateOffer, installedApp: URL) throws -> VerifiedUpdate {
            if rejects { throw UpdateVerifyError.signatureRejected("чужая") }
            return VerifiedUpdate(appURL: root.appending(path: "new.app"), version: offer.version, stagingDirectory: root.appending(path: "staging"))
        }
        func recheck(_ update: VerifiedUpdate) throws {}
    }
    final class Installer: BundleInstalling, @unchecked Sendable {
        let log = Mutex<[String]>([])
        func replace(installed: URL, with new: URL) throws { log.withLock { $0.append("replace") } }
        func relaunch(_ app: URL, afterExitOf pid: Int32) throws { log.withLock { $0.append("relaunch") } }
    }

    let feed = Feed(), installer = Installer()
    let defaults: UserDefaults
    var busy = false
    var terminated = 0
    private(set) var model: UpdateModel!

    init(rejects: Bool = false, hasTeamID: Bool = true) {
        let id = "wipewipe.update.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: id)!
        let root = FileManager.default.temporaryDirectory.appending(path: id)
        model = UpdateModel(
            currentVersion: AppVersion("0.1.0"), appURL: URL(filePath: "/Applications/WipeWipe.app"), appName: "WipeWipe",
            feed: feed, downloader: Downloader(), verifier: Verifier(root: root, rejects: rejects), installer: installer,
            defaults: defaults, downloadDirectory: root, isAppBusy: { [unowned self] in busy },
            location: { InstallConditions(
                hasTeamID: hasTeamID, appPath: $0.path, volumeIsReadOnly: false, folderIsWritable: true, appIsBusy: false) },
            terminate: { [unowned self] in terminated += 1 })
    }
}

@MainActor struct UpdateModelTests {
    @Test func findsAndInstallsNewerVersion() async {
        let env = Env()
        await env.model.check(userInitiated: false)
        #expect(env.model.offer?.version == AppVersion("0.2.0") && env.model.showsBanner)
        await env.model.update()
        #expect(env.installer.log.withLock { $0 } == ["replace", "relaunch"] && env.terminated == 1)
    }

    @Test func sameVersionIsUpToDate() async {
        let env = Env()
        env.feed.result.withLock { $0 = .success(release("0.1.0")) }
        await env.model.check(userInitiated: true)
        #expect(env.model.state == .upToDate && !env.model.showsBanner)
    }

    @Test func waitsForRunningOperation() async {
        let env = Env()
        await env.model.check(userInitiated: false)
        env.busy = true
        await env.model.update()
        #expect(env.installer.log.withLock { $0 }.isEmpty && env.terminated == 0)
        #expect(env.model.block == .appIsBusy)
        env.busy = false
        await env.model.update()
        #expect(env.terminated == 1)
    }

    @Test func rejectedSignatureInstallsNothing() async {
        let env = Env(rejects: true)
        await env.model.check(userInitiated: false)
        await env.model.update()
        #expect(env.installer.log.withLock { $0 }.isEmpty && env.terminated == 0)
        #expect(env.model.statusText.contains("подпись"))
        #expect(env.model.offer != nil)
    }

    @Test func developmentBuildIsNotReplaced() async {
        let env = Env(hasTeamID: false)
        await env.model.check(userInitiated: false)
        await env.model.update()
        #expect(env.installer.log.withLock { $0 }.isEmpty && env.model.block == .notDeveloperID)
    }

    @Test func automaticFailureIsSilentManualIsShown() async {
        let env = Env()
        await env.model.check(userInitiated: false)
        env.feed.result.withLock { $0 = .failure(.rateLimited) }
        await env.model.check(userInitiated: false)
        #expect(env.model.offer != nil && env.model.statusText.contains("Доступна"))
        await env.model.check(userInitiated: true)
        #expect(env.model.statusText.contains("Не удалось") && env.model.offer != nil)
    }

    @Test func dismissHidesOnlyThatVersion() async {
        let env = Env()
        await env.model.check(userInitiated: false)
        env.model.dismiss()
        #expect(!env.model.showsBanner)
        env.feed.result.withLock { $0 = .success(release("0.3.0")) }
        await env.model.check(userInitiated: false)
        #expect(env.model.showsBanner)
    }
}
