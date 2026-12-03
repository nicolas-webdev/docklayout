import CryptoKit
import Foundation

@main
struct ReleasedUpdaterCheck {
    static func main() async throws {
        let image = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let digest = "sha256:" + SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined()

        func updater(assetName: String) throws -> UpdateClient {
            let metadata = try JSONSerialization.data(withJSONObject: [
                "tag_name": "v0.5.1", "draft": false, "prerelease": false,
                "assets": [[
                    "name": assetName, "digest": digest, "size": image.count,
                    "browser_download_url": "https://github.com/nicolas-webdev/docklayout/releases/download/v0.5.1/\(assetName)",
                ]],
            ])
            return UpdateClient { url, _, _ in url == UpdateClient.latestURL ? metadata : image }
        }

        let compatible = try updater(assetName: "DockLayout-0.5.1.dmg")
        let check = try await compatible.check(installed: "0.5.0")
        guard check.latest.description == "0.5.1", let asset = check.asset else {
            fatalError("The released updater did not offer the compatible image.")
        }
        let downloaded = try await compatible.download(asset)
        defer { try? FileManager.default.removeItem(at: downloaded.deletingLastPathComponent()) }
        guard try Data(contentsOf: downloaded) == image,
              downloaded.lastPathComponent == "DockLayout-0.5.1.dmg",
              try downloaded.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil else {
            fatalError("Unexpected bytes, wire filename, or quarantine metadata.")
        }

        let renamed = try updater(assetName: "RubberDock-0.5.1.dmg")
        do {
            _ = try await renamed.check(installed: "0.5.0")
            fatalError("The released updater unexpectedly accepted a renamed asset.")
        } catch UpdateError.missingAsset {
            print("v0.5.0 updater accepted the compatibility filename and rejected the renamed asset.")
        }
    }
}
