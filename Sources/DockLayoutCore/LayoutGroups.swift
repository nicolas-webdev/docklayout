import Foundation

public struct LayoutGroup {
    public let name: String
    public let layouts: [String]
}

public struct GroupedLayouts {
    public let groups: [LayoutGroup]
    public let ungrouped: [String]

    public var isEmpty: Bool { ungrouped.isEmpty && groups.allSatisfy { $0.layouts.isEmpty } }
}

public enum LayoutGroupError: LocalizedError {
    case invalidName
    case nameTaken
    case notFound

    public var errorDescription: String? {
        switch self {
        case .invalidName: return "Use up to 40 characters, with no control characters. Ungrouped is reserved."
        case .nameTaken: return "Another group already uses that name."
        case .notFound: return "That group no longer exists. Reopen the menu and try again."
        }
    }
}

extension LayoutStore {
    public func groupedLayouts() -> GroupedLayouts {
        let metadata = groupMetadata()
        let byGroup = Dictionary(grouping: names()) { metadata.assignments[$0] }
        return GroupedLayouts(
            groups: metadata.groups.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                .map { LayoutGroup(name: $0, layouts: byGroup[$0] ?? []) },
            ungrouped: byGroup[nil] ?? []
        )
    }

    private var groupsURL: URL { baseDirectory.appendingPathComponent("groups.json") }

    func groupMetadata() -> GroupMetadata {
        // A damaged sidecar falls back to a flat library. Never block on a pipe
        // or read through a symlink when opening the menu.
        let fd = open(groupsURL.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return GroupMetadata() }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              let data = try? handle.read(upToCount: GroupMetadata.limit + 1),
              data.count <= GroupMetadata.limit,
              var metadata = try? JSONDecoder().decode(GroupMetadata.self, from: data),
              metadata.version == 1,
              metadata.groups.allSatisfy(GroupMetadata.valid),
              Set(metadata.groups.map { $0.lowercased() }).count == metadata.groups.count
        else { return GroupMetadata() }
        let groups = Set(metadata.groups)
        metadata.assignments = metadata.assignments.filter { Self.isValidName($0.key) && groups.contains($0.value) }
        return metadata
    }

    /// Store mutations call this under the same lock as profile and sync operations.
    func updateGroups(_ change: (inout GroupMetadata) throws -> Void, then mutateFile: () throws -> Void = {}) throws {
        let before = groupMetadata()
        var after = before
        try change(&after)
        guard before != after else { return try mutateFile() }
        try writeGroups(after)
        do {
            try mutateFile()
        } catch {
            try writeGroups(before)
            throw error
        }
    }

    private func writeGroups(_ metadata: GroupMetadata) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(metadata)
        guard data.count <= GroupMetadata.limit else { throw CocoaError(.fileWriteOutOfSpace) }
        try data.write(to: groupsURL, options: .atomic)
    }
}

struct GroupMetadata: Codable, Equatable {
    static let limit = 1 << 20
    var version = 1
    var groups: [String] = []
    var assignments: [String: String] = [:]

    static func valid(_ name: String) -> Bool {
        (1...40).contains(name.count) &&
            name == name.trimmingCharacters(in: .whitespacesAndNewlines) &&
            name.lowercased() != "ungrouped" &&
            name.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0) }
    }

    static func problem(_ name: String, groups: [String], excluding current: String?) -> LayoutGroupError? {
        guard valid(name) else { return .invalidName }
        return groups.contains { $0 != current && $0.lowercased() == name.lowercased() } ? .nameTaken : nil
    }
}

extension DockLayouts {
    public func groupNameProblem(_ name: String, renaming current: String? = nil) -> LayoutGroupError? {
        GroupMetadata.problem(name, groups: store.groupMetadata().groups, excluding: current)
    }

    public func createGroup(_ name: String) throws {
        try withDockLock {
            try store.updateGroups { metadata in
                if let error = GroupMetadata.problem(name, groups: metadata.groups, excluding: nil) { throw error }
                metadata.groups.append(name)
            }
        }
    }

    public func renameGroup(_ name: String, to newName: String) throws {
        try withDockLock {
            try store.updateGroups { metadata in
                guard let index = metadata.groups.firstIndex(of: name) else { throw LayoutGroupError.notFound }
                if let error = GroupMetadata.problem(newName, groups: metadata.groups, excluding: name) { throw error }
                metadata.groups[index] = newName
                metadata.assignments = metadata.assignments.mapValues { $0 == name ? newName : $0 }
            }
        }
    }

    public func removeGroup(_ name: String) throws {
        try withDockLock {
            try store.updateGroups { metadata in
                guard let index = metadata.groups.firstIndex(of: name) else { throw LayoutGroupError.notFound }
                metadata.groups.remove(at: index)
                metadata.assignments = metadata.assignments.filter { $0.value != name }
            }
        }
    }

    public func moveLayout(_ name: String, toGroup group: String?) throws {
        try withDockLock {
            guard store.names().contains(name) else { throw DockLayoutError.notFound(name) }
            try store.updateGroups { metadata in
                if let group, !metadata.groups.contains(group) { throw LayoutGroupError.notFound }
                metadata.assignments[name] = group
            }
        }
    }
}
