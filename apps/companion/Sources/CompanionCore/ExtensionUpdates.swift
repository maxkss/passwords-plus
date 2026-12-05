import CryptoKit
import Foundation

/// The browser extension as the app keeps it, for browsers that load it unpacked. This fork isn't
/// in the browser stores, and a browser never updates an unpacked extension by itself. So the app
/// downloads each release into one folder, the user loads the extension from there once, and the
/// extension restarts itself when the folder holds a newer version.
///
/// A new version waits beside the folder until the extension asks for it: swapping the files under
/// a running extension would mix two versions.
public enum ExtensionUpdates {
    /// An extension release on GitHub.
    public struct Release: Equatable, Sendable {
        public let version: String
        public let zip: URL
        /// The zip's SHA-256 in hex, as GitHub reports it. Releases from before GitHub did have none.
        public let sha256: String?
    }

    public enum Failure: Error, Equatable, LocalizedError {
        /// The folder isn't our extension: no manifest, or one that would get another extension ID.
        case notOurExtension
        /// The manifest's version isn't the release's.
        case wrongVersion
        /// A link in the folder, which could point outside it.
        case unsafeContents
        /// The download isn't the file GitHub listed.
        case corruptDownload

        public var errorDescription: String? {
            switch self {
            case .notOurExtension: "The download isn't the Passwords Plus extension."
            case .wrongVersion: "The download isn't the version it says it is."
            case .unsafeContents: "The download has files that don't belong in an extension."
            case .corruptDownload: "The download was damaged on the way."
            }
        }
    }

    /// GitHub's list of this repository's releases, newest first.
    public static let releasesURL = URL(
        string: "https://api.github.com/repos/\(Identity.repository)/releases?per_page=30")!
    /// Where a release's files are downloaded from. Nothing is fetched from anywhere else.
    static let downloadPrefix = "https://github.com/\(Identity.repository)/releases/download/"
    static let tagPrefix = "extension-v"
    /// The file in the folder that tells the extension the app keeps it up to date. The extension's
    /// own builds carry it too, saying "none".
    static let markerName = "install.json"

    /// The newest extension release in GitHub's list that has a Chromium zip.
    public static func latest(inReleases data: Data) -> Release? {
        struct Listed: Decodable {
            struct Asset: Decodable {
                let name: String
                let browserDownloadUrl: String
                let digest: String?
            }
            let tagName: String
            let draft: Bool?
            let prerelease: Bool?
            let assets: [Asset]?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let listed = try? decoder.decode([Listed].self, from: data) else { return nil }
        let releases = listed.compactMap { release -> Release? in
            guard release.draft != true, release.prerelease != true, release.tagName.hasPrefix(tagPrefix) else {
                return nil
            }
            let version = String(release.tagName.dropFirst(tagPrefix.count))
            guard isVersion(version),
                let asset = release.assets?.first(where: { $0.name == "passwords-plus-\(version)-chrome.zip" }),
                asset.browserDownloadUrl == "\(downloadPrefix)\(release.tagName)/\(asset.name)",
                let url = URL(string: asset.browserDownloadUrl)
            else { return nil }
            let digest = asset.digest.flatMap { $0.hasPrefix("sha256:") ? String($0.dropFirst(7)) : nil }
            return Release(version: version, zip: url, sha256: digest)
        }
        return releases.max { Updates.isNewer($1.version, than: $0.version) }
    }

    /// Whether `data` is the file the release lists. A release without a checksum can't be checked.
    public static func matches(_ data: Data, _ release: Release) -> Bool {
        guard let expected = release.sha256 else { return true }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == expected.lowercased()
    }

    /// The folder browsers load the extension from.
    public static func folder(in support: URL) -> URL {
        home(in: support).appendingPathComponent("Extension")
    }

    /// The next version, waiting for the extension to ask for it.
    static func staged(in support: URL) -> URL {
        home(in: support).appendingPathComponent("Next Extension")
    }

    /// The app's own folder under `support` (normally ~/Library/Application Support). Downloads are
    /// unpacked here too, so that moving them into place stays on one disk.
    public static func home(in support: URL) -> URL {
        support.appendingPathComponent("Passwords Plus")
    }

    /// The version of our extension in `folder`, if that's what the folder holds.
    public static func version(in folder: URL) -> String? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")),
            let manifest = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let key = manifest["key"] as? String, extensionID(ofKey: key) == Identity.extensionID,
            let version = manifest["version"] as? String, isVersion(version)
        else { return nil }
        return version
    }

    /// The newest version the app holds: the one waiting, or else the one in the folder.
    public static func newest(in support: URL) -> String? {
        let waiting = version(in: staged(in: support))
        let current = version(in: folder(in: support))
        guard let waiting else { return current }
        guard let current else { return waiting }
        return Updates.isNewer(waiting, than: current) ? waiting : current
    }

    /// Checks an unpacked download and sets it aside as the next version. It must be our extension
    /// (its key gives our extension ID, which is what native messaging allows), the version the
    /// release said, and made of plain files.
    public static func stage(_ unpacked: URL, version: String, support: URL) throws {
        guard let found = Self.version(in: unpacked) else { throw Failure.notOurExtension }
        guard found == version else { throw Failure.wrongVersion }
        let files = FileManager.default
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey]
        for case let item as URL in files.enumerator(at: unpacked, includingPropertiesForKeys: keys) ?? .init() {
            let values = try item.resourceValues(forKeys: Set(keys))
            let plain = values.isRegularFile == true || values.isDirectory == true
            if values.isSymbolicLink == true || !plain { throw Failure.unsafeContents }
        }
        try Data(#"{"updates":"app"}"#.utf8).write(to: unpacked.appendingPathComponent(markerName))

        let staged = staged(in: support)
        try files.createDirectory(at: staged.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? files.removeItem(at: staged)
        try files.moveItem(at: unpacked, to: staged)
    }

    /// Puts the waiting version in the folder, if it's newer than what's there. Returns the version
    /// the folder holds afterwards.
    @discardableResult
    public static func promote(in support: URL) throws -> String? {
        let files = FileManager.default
        let folder = folder(in: support)
        let staged = staged(in: support)
        let current = version(in: folder)
        guard let waiting = version(in: staged) else { return current }
        if let current, !Updates.isNewer(waiting, than: current) {
            try? files.removeItem(at: staged)
            return current
        }
        if files.fileExists(atPath: folder.path) {
            // one step, so a browser reading the folder never finds it missing
            _ = try files.replaceItemAt(folder, withItemAt: staged)
        } else {
            try files.moveItem(at: staged, to: folder)
        }
        return version(in: folder)
    }

    /// The ID Chromium gives an extension with this manifest key: the first half of the key's
    /// SHA-256, written with the letters a to p.
    static func extensionID(ofKey key: String) -> String? {
        guard let der = Data(base64Encoded: key) else { return nil }
        let letters = Array("abcdefghijklmnop")
        return SHA256.hash(data: der).prefix(16).reduce(into: "") { id, byte in
            id.append(letters[Int(byte >> 4)])
            id.append(letters[Int(byte & 0x0f)])
        }
    }

    /// Dotted numbers only: versions end up in file names and are compared as numbers.
    static func isVersion(_ version: String) -> Bool {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        return (1...4).contains(parts.count)
            && parts.allSatisfy { !$0.isEmpty && $0.count <= 6 && $0.allSatisfy(\.isASCII) && Int($0) != nil }
    }
}
