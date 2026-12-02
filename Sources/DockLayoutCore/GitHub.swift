import CryptoKit
import Foundation

public struct GitHubResponse {
    public let status: Int
    public let body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }
}

/// Sends one request to the GitHub.com REST API.
public protocol GitHubTransport {
    func send(_ method: String, _ path: String, body: Data?) throws -> GitHubResponse
}

/// Sends requests through the user's own `gh`, which keeps the sign-in to
/// itself: no token is ever read, stored or printed here.
public struct GitHubCLI: GitHubTransport {
    private static let maxOutput = 32 << 20
    private let environment: [String: String]
    private let timeout: TimeInterval

    public init(environment: [String: String] = ProcessInfo.processInfo.environment, timeout: TimeInterval = 120) {
        self.environment = environment
        self.timeout = timeout
    }

    public func send(_ method: String, _ path: String, body: Data?) throws -> GitHubResponse {
        let tool = (environment["PATH"] ?? "").split(separator: ":").filter { $0.hasPrefix("/") }
            .map { "\($0)/gh" }.first(where: FileManager.default.isExecutableFile)
        guard let tool else { throw SyncError.noGitHubCLI }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        // The body goes through a pipe, which gh can't rewind, so a redirected
        // upload is never sent on to wherever the redirect points.
        process.arguments = ["api", "--hostname", "github.com", "--include", "--method", method, path]
            + (body == nil ? [] : ["--input", "-"])
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        // These change where gh connects or what it prints.
        let dropped = ["GH_HOST", "GH_REPO", "GH_DEBUG", "DEBUG", "GH_FORCE_TTY", "CLICOLOR_FORCE",
                       "GH_ENTERPRISE_TOKEN", "GITHUB_ENTERPRISE_TOKEN"]
        process.environment = environment.filter { !dropped.contains($0.key) }
            .merging(["GH_PROMPT_DISABLED": "1", "GH_NO_UPDATE_NOTIFIER": "1", "NO_COLOR": "1"]) { $1 }

        let output = Pipe()
        let input = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = body == nil ? FileHandle.nullDevice : input
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do { try process.run() } catch { throw SyncError.noGitHubCLI }

        if let body {
            DispatchQueue.global().async {
                // gh may quit without reading it all.
                _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                try? input.fileHandleForWriting.write(contentsOf: body)
                try? input.fileHandleForWriting.close()
            }
        }
        let received = Received()
        let read = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            while let chunk = try? output.fileHandleForReading.read(upToCount: 1 << 16), !chunk.isEmpty {
                received.data.append(chunk)
                if received.data.count > Self.maxOutput {
                    received.overflowed = true
                    break
                }
            }
            read.signal()
        }

        let deadline = DispatchTime.now() + timeout
        let finished = read.wait(timeout: deadline) == .success
        guard finished, !received.overflowed, exited.wait(timeout: deadline) == .success else {
            process.terminate()
            if exited.wait(timeout: .now() + 2) == .timedOut, process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
            throw finished && received.overflowed ? SyncError.unexpectedAnswer : SyncError.timedOut
        }
        if process.terminationStatus == 4 { throw SyncError.notSignedIn }
        return try Self.parse(received.data, succeeded: process.terminationStatus == 0)
    }

    private final class Received: @unchecked Sendable {
        var data = Data()
        var overflowed = false
    }

    /// Reads `gh api --include`: a status line, headers, an empty line, the body.
    private static func parse(_ output: Data, succeeded: Bool) throws -> GitHubResponse {
        guard !output.isEmpty else { throw SyncError.unreachable }
        guard let end = output.range(of: Data("\n\r\n".utf8)) else { throw SyncError.unexpectedAnswer }
        let line = String(decoding: output.prefix { $0 != 0x0A }, as: UTF8.self).split(separator: " ")
        guard line.count >= 2, line[0].hasPrefix("HTTP/"), let status = Int(line[1]),
              succeeded || status > 299 else { throw SyncError.unexpectedAnswer }
        return GitHubResponse(status: status, body: Data(output[end.upperBound...]))
    }
}

struct SyncRepository: Codable, Equatable {
    /// GitHub keeps this when a repository is renamed or moved, and never reuses it.
    let id: Int64
    let name: String
}

/// The one repository layouts are kept in. Past the first lookup every request
/// names it by id, so no rename or redirect can point one at another repository.
struct SyncRemote {
    private static let sourceRepository = "nicolas-webdev/docklayout"
    /// What GitHub offers to put in a new repository.
    private static let allowedFiles: Set<String> = [SyncSnapshot.path, "README.md", "LICENSE", ".gitignore"]

    let transport: GitHubTransport

    /// Exactly `owner/repository`, with nothing that could change a request's path.
    static func validate(name: String) throws {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let letters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"
        guard parts.count == 2, (1...100).contains(parts[0].count), (1...100).contains(parts[1].count),
              parts[0].unicodeScalars.allSatisfy(letters.unicodeScalars.contains),
              parts[1].unicodeScalars.allSatisfy((letters + ".").unicodeScalars.contains),
              parts[1] != ".", parts[1] != ".."
        else { throw SyncError.invalidRepository(name) }
        guard name.lowercased() != sourceRepository else { throw SyncError.sourceRepository }
    }

    func find(_ name: String) throws -> SyncRepository {
        try Self.validate(name: name)
        return try lookUp("repos/\(name)", expecting: name)
    }

    /// Fails unless the repository is still the same one, under the same name, and private.
    func verify(_ repository: SyncRepository) throws {
        guard try lookUp("repositories/\(repository.id)", expecting: repository.name) == repository
        else { throw SyncError.unexpectedAnswer }
    }

    private func lookUp(_ path: String, expecting name: String) throws -> SyncRepository {
        struct Answer: Decodable {
            let id: Int64
            let full_name: String
            let html_url: String
            let `private`: Bool
            let visibility: String
            let fork: Bool
        }
        let answer: Answer = try get(path)
        guard answer.full_name == name else { throw SyncError.renamed(from: name, to: answer.full_name) }
        guard answer.id > 0, answer.html_url == "https://github.com/\(name)" else { throw SyncError.unexpectedAnswer }
        guard answer.private, answer.visibility == "private" else { throw SyncError.notPrivate(name) }
        guard !answer.fork else { throw SyncError.notDedicated(name, found: "it is a fork") }
        return SyncRepository(id: answer.id, name: name)
    }

    /// The snapshot and its blob hash, or nil if none was uploaded yet.
    func fetch(_ repository: SyncRepository) throws -> (sha: String, layouts: [String: LayoutFile])? {
        struct Tree: Decodable {
            struct Entry: Decodable {
                let path: String
                let mode: String
                let sha: String
                let size: Int?
            }
            let tree: [Entry]
            let truncated: Bool
        }
        struct Blob: Decodable {
            let content: String
            let encoding: String
        }
        let base = "repositories/\(repository.id)/git"
        // The contents API would follow a link inside the repository. The tree shows what is really there.
        let response = try transport.send("GET", "\(base)/trees/HEAD", body: nil)
        if response.status == 409, Self.message(in: response) == "Git Repository is empty." { return nil }
        let tree: Tree = try Self.decode(response)
        guard !tree.truncated else { throw SyncError.unexpectedAnswer }
        if let other = tree.tree.first(where: { !Self.allowedFiles.contains($0.path) || $0.mode != "100644" }) {
            throw SyncError.notDedicated(repository.name, found: "it holds \(other.path.prefix(80).debugDescription)")
        }
        guard let entry = tree.tree.first(where: { $0.path == SyncSnapshot.path }) else { return nil }
        guard let size = entry.size, size <= SyncSnapshot.maxFileBytes else { throw SyncError.badSnapshot("it is too large") }
        guard entry.sha.count == 40, entry.sha.allSatisfy(\.isHexDigit) else { throw SyncError.unexpectedAnswer }

        let blob: Blob = try get("\(base)/blobs/\(entry.sha)")
        guard blob.encoding == "base64",
              let data = Data(base64Encoded: blob.content, options: .ignoreUnknownCharacters),
              Self.blobHash(data) == entry.sha
        else { throw SyncError.unexpectedAnswer }
        return (entry.sha, try SyncSnapshot.decode(data))
    }

    /// Uploads a snapshot. GitHub refuses it if the file no longer has the hash `sha`.
    func upload(_ snapshot: Data, to repository: SyncRepository, replacing sha: String?) throws {
        struct Answer: Decodable {
            struct Content: Decodable { let sha: String }
            let content: Content
        }
        var body = ["message": "Update Dock layouts", "content": snapshot.base64EncodedString()]
        body["sha"] = sha
        let response = try transport.send(
            "PUT", "repositories/\(repository.id)/contents/\(SyncSnapshot.path)",
            body: try JSONSerialization.data(withJSONObject: body)
        )
        if [409, 422].contains(response.status) { throw SyncError.changedOnGitHub }
        let answer: Answer = try Self.decode(response)
        guard answer.content.sha == Self.blobHash(snapshot) else { throw SyncError.unexpectedAnswer }
    }

    private func get<T: Decodable>(_ path: String) throws -> T {
        try Self.decode(try transport.send("GET", path, body: nil))
    }

    private static func decode<T: Decodable>(_ response: GitHubResponse) throws -> T {
        switch response.status {
        case 200, 201: break
        case 401: throw SyncError.notSignedIn
        case 403, 404, 429: throw SyncError.refused(status: response.status)
        default: throw SyncError.failed(status: response.status)
        }
        guard let answer = try? JSONDecoder().decode(T.self, from: response.body) else { throw SyncError.unexpectedAnswer }
        return answer
    }

    private static func message(in response: GitHubResponse) -> String? {
        (try? JSONSerialization.jsonObject(with: response.body) as? [String: Any])?["message"] as? String
    }

    /// The hash Git gives a file with these contents.
    static func blobHash(_ data: Data) -> String {
        var hash = Insecure.SHA1()
        hash.update(data: Data("blob \(data.count)\0".utf8))
        hash.update(data: data)
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
