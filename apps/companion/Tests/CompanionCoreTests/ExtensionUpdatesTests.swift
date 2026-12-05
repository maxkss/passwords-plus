import Foundation
import Testing

@testable import CompanionCore

/// The manifest key of this fork's extension (apps/extension/src/config.ts).
private let ourKey =
    "MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA4UzIAcUywMEzpDBGPrIMuPdG10YU0v97DXfu09GWlKIwkyUS8TyWPmoD8RMu6qm6NNiNDy9sHQCP/K2nhtD2fzDyBvBd5Lc2n3PSzBcjjsWlzqWujgFgDjho86VbbbX4nYgm0NRlhrFeTiCX9qymUPclx+iSTHKBwhGCO0Y8nFdpJO2UPzCqOhTb/5VlhOVwgBipivdZL6ksT4e2a6e8AXOtyIBAwMuMz7SDuS0h+sNHhZ1GG2YLJ3V39LM79MbcHrW6kbV1Ju1fIu3bhA8SIeCynFtBeuyqvZqwPg95SwdrUCe3nZBJV5Ng9VBci0FEfdTo1FnF4VapHsF2azFwhwIDAQAB"

private func release(_ tag: String, asset: String? = nil, url: String? = nil, extra: String = "") -> String {
    let version = tag.replacingOccurrences(of: "extension-v", with: "")
    let name = asset ?? "passwords-plus-\(version)-chrome.zip"
    let download = url ?? "https://github.com/maxkss/passwords-plus/releases/download/\(tag)/\(name)"
    return #"{"tag_name":"\#(tag)","assets":[{"name":"\#(name)","browser_download_url":"\#(download)"}]\#(extra)}"#
}

private func releases(_ items: String...) -> Data {
    Data("[\(items.joined(separator: ","))]".utf8)
}

@Suite struct ExtensionUpdatesTests {
    private func temporarySupport() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    /// An unpacked extension as a release's zip holds it.
    private func unpack(_ version: String, key: String = ourKey, in support: URL) throws -> URL {
        let folder = support.appendingPathComponent("unpacked \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let manifest: [String: Any] = ["manifest_version": 3, "version": version, "key": key]
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
        try Data("// \(version)".utf8).write(to: folder.appendingPathComponent("background.js"))
        return folder
    }

    @Test func findsTheNewestExtensionRelease() {
        let data = releases(
            release("companion-v9.0.0"), release("extension-v1.9.2"), release("extension-v1.10.0"),
            release("extension-v2.0.0", extra: #","prerelease":true"#),
            release("extension-v3.0.0", extra: #","draft":true"#))
        let found = ExtensionUpdates.latest(inReleases: data)
        #expect(found?.version == "1.10.0")
        #expect(
            found?.zip.absoluteString
                == "https://github.com/maxkss/passwords-plus/releases/download/extension-v1.10.0/passwords-plus-1.10.0-chrome.zip"
        )
    }

    @Test(arguments: [
        // a download from anywhere but this repository's releases
        release("extension-v1.4.0", url: "https://example.com/passwords-plus-1.4.0-chrome.zip"),
        release(
            "extension-v1.4.0",
            url: "https://github.com/someone/else/releases/download/extension-v1.4.0/passwords-plus-1.4.0-chrome.zip"),
        // no Chromium zip
        release("extension-v1.4.0", asset: "passwords-plus-1.4.0-firefox.zip"),
        // a version that isn't dotted numbers
        release("extension-v1.4.0/../x"),
        "not a release",
    ])
    func skipsReleasesItCantUse(item: String) {
        #expect(ExtensionUpdates.latest(inReleases: releases(item)) == nil)
    }

    @Test func checksTheDownloadAgainstGitHubsChecksum() throws {
        let sha = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"  // of "hello"
        let data = releases(
            #"{"tag_name":"extension-v1.4.0","assets":[{"name":"passwords-plus-1.4.0-chrome.zip","browser_download_url":"https://github.com/maxkss/passwords-plus/releases/download/extension-v1.4.0/passwords-plus-1.4.0-chrome.zip","digest":"sha256:\#(sha)"}]}"#
        )
        let found = try #require(ExtensionUpdates.latest(inReleases: data))
        #expect(found.sha256 == sha)
        #expect(ExtensionUpdates.matches(Data("hello".utf8), found))
        #expect(!ExtensionUpdates.matches(Data("hullo".utf8), found))
    }

    @Test func derivesTheExtensionIDFromTheKey() {
        #expect(ExtensionUpdates.extensionID(ofKey: ourKey) == Identity.extensionID)
    }

    @Test func keepsANewVersionAsideUntilAskedFor() throws {
        let support = temporarySupport()
        defer { try? FileManager.default.removeItem(at: support) }
        let folder = ExtensionUpdates.folder(in: support)

        try ExtensionUpdates.stage(try unpack("1.3.0", in: support), version: "1.3.0", support: support)
        #expect(ExtensionUpdates.version(in: folder) == nil)
        #expect(try ExtensionUpdates.promote(in: support) == "1.3.0")

        try ExtensionUpdates.stage(try unpack("1.4.0", in: support), version: "1.4.0", support: support)
        // the running extension's files are untouched until it asks
        #expect(ExtensionUpdates.version(in: folder) == "1.3.0")
        #expect(ExtensionUpdates.newest(in: support) == "1.4.0")
        #expect(try ExtensionUpdates.promote(in: support) == "1.4.0")
        #expect(try String(contentsOf: folder.appendingPathComponent("background.js"), encoding: .utf8) == "// 1.4.0")
        // the extension reads this to learn that the app keeps it up to date
        #expect(
            try String(contentsOf: folder.appendingPathComponent("install.json"), encoding: .utf8)
                == #"{"updates":"app"}"#)
        // nothing waiting: asking again changes nothing
        #expect(try ExtensionUpdates.promote(in: support) == "1.4.0")
    }

    @Test func neverGoesBackToAnOlderVersion() throws {
        let support = temporarySupport()
        defer { try? FileManager.default.removeItem(at: support) }
        try ExtensionUpdates.stage(try unpack("1.4.0", in: support), version: "1.4.0", support: support)
        try ExtensionUpdates.promote(in: support)
        try ExtensionUpdates.stage(try unpack("1.3.0", in: support), version: "1.3.0", support: support)
        #expect(try ExtensionUpdates.promote(in: support) == "1.4.0")
        #expect(ExtensionUpdates.newest(in: support) == "1.4.0")
    }

    @Test func refusesDownloadsThatArentOurExtension() throws {
        let support = temporarySupport()
        defer { try? FileManager.default.removeItem(at: support) }

        // another key means another extension ID, which native messaging wouldn't allow
        let otherKey = try unpack("1.4.0", key: "AAAA", in: support)
        #expect(throws: ExtensionUpdates.Failure.notOurExtension) {
            try ExtensionUpdates.stage(otherKey, version: "1.4.0", support: support)
        }
        let otherVersion = try unpack("1.5.0", in: support)
        #expect(throws: ExtensionUpdates.Failure.wrongVersion) {
            try ExtensionUpdates.stage(otherVersion, version: "1.4.0", support: support)
        }
        let linked = try unpack("1.4.0", in: support)
        try FileManager.default.createSymbolicLink(
            at: linked.appendingPathComponent("secrets"), withDestinationURL: URL(fileURLWithPath: "/etc"))
        #expect(throws: ExtensionUpdates.Failure.unsafeContents) {
            try ExtensionUpdates.stage(linked, version: "1.4.0", support: support)
        }
        #expect(ExtensionUpdates.newest(in: support) == nil)
    }
}
