import CompanionCore
import Foundation

/// Downloads the extension's releases for `ExtensionUpdates`. Both roles use it: the setup window
/// for the first download, which the user asks for, and the agent once a day after that.
final class ExtensionUpdater: @unchecked Sendable {
    static let shared = ExtensionUpdater()

    private static let checkedKey = "extensionCheckedAt"
    private static let interval: TimeInterval = 24 * 60 * 60
    /// After a failed look (offline, say), try again in an hour rather than on every request.
    private static let retry: TimeInterval = 60 * 60
    /// The zip is a few hundred kilobytes. Anything far beyond that isn't it.
    private static let largest = 20 * 1024 * 1024

    private let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    private let queue = DispatchQueue(label: "extension-updater")
    private var checking = false

    /// The folder browsers load the extension from.
    var folder: URL { ExtensionUpdates.folder(in: support) }

    /// The version in the folder. Nil until the user downloads the extension in the setup window:
    /// the agent never starts keeping an extension on its own.
    var installed: String? { ExtensionUpdates.version(in: folder) }

    /// For the agent: the newest version the app holds. Looks for a newer release in the background
    /// once a day, so the answer can be a day old; the request that asks never waits for the network.
    func newest() -> String? {
        guard installed != nil else { return nil }
        let checked = UserDefaults.standard.object(forKey: Self.checkedKey) as? Date ?? .distantPast
        if Date().timeIntervalSince(checked) >= Self.interval { look() }
        return ExtensionUpdates.newest(in: support)
    }

    /// Puts the waiting version in the folder. Returns the version the folder holds afterwards.
    func promote() -> String? {
        guard installed != nil else { return nil }
        return (try? ExtensionUpdates.promote(in: support)) ?? installed
    }

    /// For the setup window: downloads the newest release and puts it in the folder.
    func install() async throws -> String {
        try await download()
        guard let version = try ExtensionUpdates.promote(in: support) else {
            throw ExtensionUpdates.Failure.notOurExtension
        }
        UserDefaults.standard.set(Date(), forKey: Self.checkedKey)
        return version
    }

    private func look() {
        let start = queue.sync {
            defer { checking = true }
            return !checking
        }
        guard start else { return }
        IdleExit.shared.begin()
        Task {
            let defaults = UserDefaults.standard
            do {
                try await download()
                defaults.set(Date(), forKey: Self.checkedKey)
            } catch {
                defaults.set(Date(timeIntervalSinceNow: Self.retry - Self.interval), forKey: Self.checkedKey)
            }
            queue.sync { checking = false }
            IdleExit.shared.end()
        }
    }

    /// Downloads the newest release, if it's newer than what the app holds, and sets it aside.
    private func download() async throws {
        // no cookies or cache: the requests carry nothing about the user
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        var listing = URLRequest(
            url: ExtensionUpdates.releasesURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        listing.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let release = ExtensionUpdates.latest(inReleases: try await fetch(listing, with: session)) else {
            throw URLError(.badServerResponse)
        }
        if let held = ExtensionUpdates.newest(in: support), !Updates.isNewer(release.version, than: held) { return }

        let zip = try await fetch(
            URLRequest(url: release.zip, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60),
            with: session)
        guard zip.count <= Self.largest, ExtensionUpdates.matches(zip, release) else {
            throw ExtensionUpdates.Failure.corruptDownload
        }

        // unpacked next to where it ends up, so moving it into place stays on one disk
        let files = FileManager.default
        let work = ExtensionUpdates.home(in: support).appendingPathComponent("Download \(UUID().uuidString)")
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }
        let archive = work.appendingPathComponent("extension.zip")
        try zip.write(to: archive)
        let unpacked = work.appendingPathComponent("unpacked")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", archive.path, unpacked.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw ExtensionUpdates.Failure.corruptDownload }
        try ExtensionUpdates.stage(unpacked, version: release.version, support: support)
    }

    private func fetch(_ request: URLRequest, with session: URLSession) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}
