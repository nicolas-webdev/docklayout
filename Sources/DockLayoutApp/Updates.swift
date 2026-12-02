import CoreServices
import CryptoKit
import Foundation

struct ReleaseVersion: Comparable, CustomStringConvertible {
    private let numbers: [Int]

    init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ part in
            !part.isEmpty && (part.count == 1 || part.first != "0")
                && part.utf8.allSatisfy { (48...57).contains($0) }
        }) else { return nil }
        numbers = parts.compactMap { Int($0) }
        guard numbers.count == 3 else { return nil }
    }

    static func < (left: ReleaseVersion, right: ReleaseVersion) -> Bool {
        left.numbers.lexicographicallyPrecedes(right.numbers)
    }

    var description: String { numbers.map(String.init).joined(separator: ".") }
}

enum UpdateError: LocalizedError {
    case invalidRelease
    case missingAsset(ReleaseVersion)
    case http(Int)
    case unsafeRedirect
    case size
    case checksum

    var errorDescription: String? {
        switch self {
        case .invalidRelease: return "GitHub did not return a stable Dock Layout version."
        case .missingAsset(let version): return "Version \(version) has no verifiable Dock Layout disk image."
        case .http(let status): return "GitHub returned HTTP \(status)."
        case .unsafeRedirect: return "GitHub redirected to an unexpected address."
        case .size: return "The disk image or release response has an unexpected size."
        case .checksum: return "The disk image does not match the published SHA-256 checksum."
        }
    }
}

struct UpdateCheck {
    let latest: ReleaseVersion
    let asset: UpdateAsset?
}

struct UpdateAsset {
    let url: URL
    let size: Int
    let digest: String

    fileprivate init(url: URL, size: Int, digest: String) {
        self.url = url
        self.size = size
        self.digest = digest
    }
}

struct UpdateClient {
    static let repository = "nicolas-webdev/docklayout"
    static let latestURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    static let maxDMG = 64 << 20

    typealias Fetch = (URL, Int, Bool) async throws -> Data
    var fetch: Fetch = { try await UpdateRequest.get($0, limit: $1, allowCDN: $2) }

    func check(installed: String) async throws -> UpdateCheck {
        guard let current = ReleaseVersion(installed) else { throw UpdateError.invalidRelease }
        let response = try await fetch(Self.latestURL, 1 << 20, false)
        struct Release: Decodable {
            struct Asset: Decodable {
                let name: String
                let browser_download_url: String
                let size: Int
                let digest: String?
            }
            let tag_name: String
            let draft: Bool
            let prerelease: Bool
            let assets: [Asset]
        }
        guard let release = try? JSONDecoder().decode(Release.self, from: response),
              !release.draft, !release.prerelease, release.tag_name.hasPrefix("v"),
              let latest = ReleaseVersion(String(release.tag_name.dropFirst()))
        else { throw UpdateError.invalidRelease }
        guard current < latest else { return UpdateCheck(latest: latest, asset: nil) }

        let name = "DockLayout-\(latest).dmg"
        let url = URL(string: "https://github.com/\(Self.repository)/releases/download/v\(latest)/\(name)")!
        let matches = release.assets.filter { $0.name == name }
        guard matches.count == 1, let asset = matches.first, asset.browser_download_url == url.absoluteString,
              (1...Self.maxDMG).contains(asset.size), let digest = asset.digest,
              digest.hasPrefix("sha256:"), digest.utf8.count == 71,
              digest.utf8.dropFirst(7).allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw UpdateError.missingAsset(latest) }
        return UpdateCheck(latest: latest, asset: UpdateAsset(url: url, size: asset.size, digest: digest))
    }

    func download(_ asset: UpdateAsset) async throws -> URL {
        let bytes = try await fetch(asset.url, asset.size, true)
        guard bytes.count == asset.size else { throw UpdateError.size }
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        guard "sha256:\(hash)" == asset.digest else { throw UpdateError.checksum }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DockLayout-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent(asset.url.lastPathComponent)
        do {
            try bytes.write(to: file, options: .withoutOverwriting)
            // Preserve macOS's normal handling of a file downloaded from the web.
            try (file as NSURL).setResourceValue([
                kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
                kLSQuarantineAgentNameKey as String: "Dock Layout",
                kLSQuarantineDataURLKey as String: asset.url,
            ], forKey: .quarantinePropertiesKey)
            return file
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}

/// One credential-free public HTTPS request. Delegate callbacks run on the
/// session's serial delegate queue, and the byte limit also applies to responses
/// that omit Content-Length.
final class UpdateRequest: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let limit: Int
    private let allowCDN: Bool
    private let completion: CheckedContinuation<Data, Error>
    private var redirects = 0
    private var body = Data()
    private var problem: UpdateError?

    private init(limit: Int, allowCDN: Bool, completion: CheckedContinuation<Data, Error>) {
        self.limit = limit
        self.allowCDN = allowCDN
        self.completion = completion
    }

    static func get(_ url: URL, limit: Int, allowCDN: Bool) async throws -> Data {
        try await withCheckedThrowingContinuation { completion in
            let delegate = UpdateRequest(limit: limit, allowCDN: allowCDN, completion: completion)
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            config.timeoutIntervalForRequest = 20
            config.timeoutIntervalForResource = allowCDN ? 120 : 30
            let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
            var request = URLRequest(url: url)
            request.setValue("DockLayout", forHTTPHeaderField: "User-Agent")
            if !allowCDN { request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept") }
            session.dataTask(with: request).resume()
        }
    }

    static func isReleaseCDN(_ url: URL) -> Bool {
        url.scheme == "https" && url.user == nil && url.password == nil && url.port == nil &&
            ["release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(url.host) &&
            url.path.hasPrefix("/github-production-release-asset/")
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard allowCDN, redirects < 3, let url = request.url, Self.isReleaseCDN(url) else {
            problem = .unsafeRedirect
            completionHandler(nil)
            return
        }
        redirects += 1
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if problem == nil {
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                problem = .http(http.statusCode)
            } else if !(response is HTTPURLResponse) {
                problem = .invalidRelease
            } else if response.expectedContentLength > Int64(limit) {
                problem = .size
            }
        }
        completionHandler(problem == nil ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard problem == nil else { return }
        guard data.count <= limit - body.count else {
            problem = .size
            dataTask.cancel()
            return
        }
        body.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        if let failure = problem ?? error {
            completion.resume(throwing: failure)
        } else {
            completion.resume(returning: body)
        }
    }
}
