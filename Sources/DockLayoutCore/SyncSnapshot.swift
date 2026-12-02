import CryptoKit
import Foundation

/// A layout file's exact bytes, and a fingerprint of what they hold.
struct LayoutFile: Equatable {
    static let maxBytes = 1 << 20

    let data: Data
    /// Saving the same Dock twice writes the same layout with its keys in
    /// another order, so files are compared by content and not by bytes.
    let fingerprint: String

    /// Nil unless `data` is a plist holding the layout keys and nothing else.
    init?(_ data: Data) {
        guard data.count <= Self.maxBytes,
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? NSDictionary,
              plist.count > 0,
              plist.allKeys.allSatisfy({ ($0 as? String).map(layoutKeys.contains) == true }),
              plist.allValues.allSatisfy({ ($0 as? NSArray)?.allSatisfy { $0 is NSDictionary } == true })
        else { return nil }
        var hash = PlistHash()
        guard hash.add(plist) else { return nil }
        self.data = data
        fingerprint = hash.finish()
    }
}

/// Hashes a plist by content. Gives up on one that is too deep or too large,
/// which a small file can be by referring to the same object many times.
private struct PlistHash {
    private var hash = SHA256()
    private var budget = 16 << 20

    mutating func finish() -> String {
        hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    mutating func add(_ value: Any, depth: Int = 0) -> Bool {
        guard depth < 32 else { return false }
        switch value {
        case let string as NSString:
            return add("s", Data((string as String).utf8))
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return add("b", Data([number.boolValue ? 1 : 0])) }
            if CFNumberIsFloatType(number) { return add("r", Data(String(number.doubleValue.bitPattern).utf8)) }
            return add("i", Data(number.stringValue.utf8))
        case let data as NSData:
            return add("d", data as Data)
        case let date as NSDate:
            return add("t", Data(String(date.timeIntervalSinceReferenceDate.bitPattern).utf8))
        case let array as NSArray:
            guard add("a", Data(String(array.count).utf8)) else { return false }
            return array.allSatisfy { add($0, depth: depth + 1) }
        case let dictionary as NSDictionary:
            let keys = dictionary.allKeys.compactMap { $0 as? String }
            // Swift treats two spellings of "é" as one key and crashes on a dictionary with both.
            guard keys.count == dictionary.count, Set(keys).count == keys.count,
                  add("m", Data(String(keys.count).utf8)) else { return false }
            return keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }.allSatisfy { key in
                add("k", Data(key.utf8)) && dictionary.object(forKey: key).map { add($0, depth: depth + 1) } == true
            }
        default:
            return false
        }
    }

    private mutating func add(_ kind: String, _ bytes: Data) -> Bool {
        budget -= bytes.count + 8
        guard budget >= 0 else { return false }
        hash.update(data: Data("\(kind)\(bytes.count):".utf8))
        hash.update(data: bytes)
        return true
    }
}

/// The one file kept on GitHub: every layout's name and exact bytes.
enum SyncSnapshot {
    static let path = "docklayout-layouts.json"
    static let maxLayouts = 200
    /// The layouts' own bytes, together.
    static let maxBytes = 8 << 20
    /// The file, where those bytes are base64.
    static let maxFileBytes = 12 << 20
    private static let format = "docklayout-layouts"
    private static let version = 1

    static func encode(_ layouts: [String: LayoutFile]) throws -> Data {
        guard fits(layouts) else { throw SyncError.tooLarge }
        let entries = layouts.sorted { $0.key < $1.key }
            .map { ["name": $0.key, "plist": $0.value.data.base64EncodedString()] }
        let root: [String: Any] = ["format": format, "version": version, "layouts": entries]
        return try JSONSerialization.data(
            withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
    }

    /// Accepts only what `encode` can write.
    static func decode(_ data: Data) throws -> [String: LayoutFile] {
        func bad(_ reason: String) -> SyncError { .badSnapshot(reason) }
        guard data.count <= maxFileBytes else { throw bad("it is too large") }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["format"] as? String == format, let found = root["version"] as? Int
        else { throw bad("it isn't a Dock Layout file") }
        guard found == version else { throw bad("it has version \(found), and this docklayout reads version \(version)") }
        guard Set(root.keys) == ["format", "version", "layouts"], let entries = root["layouts"] as? [[String: Any]]
        else { throw bad("it has unexpected contents") }
        guard entries.count <= maxLayouts else { throw bad("it holds too many layouts") }

        var layouts: [String: LayoutFile] = [:]
        var taken: Set<String> = []
        for entry in entries {
            guard Set(entry.keys) == ["name", "plist"], let name = entry["name"] as? String,
                  let encoded = entry["plist"] as? String, LayoutStore.isValidName(name)
            else { throw bad("it has an entry that isn't a named layout") }
            guard taken.insert(name.lowercased()).inserted else { throw bad("it holds \(name) twice") }
            guard let file = Data(base64Encoded: encoded).flatMap(LayoutFile.init)
            else { throw bad("\(name) isn't a Dock layout") }
            layouts[name] = file
        }
        guard fits(layouts) else { throw bad("it is too large") }
        return layouts
    }

    private static func fits(_ layouts: [String: LayoutFile]) -> Bool {
        layouts.count <= maxLayouts && layouts.values.reduce(0) { $0 + $1.data.count } <= maxBytes
    }
}
