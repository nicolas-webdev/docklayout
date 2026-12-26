/// Finds what someone most likely meant by a mistyped word.
public enum Suggestion {
    /// The closest option, ignoring case, or nil if none is close.
    public static func closest(to word: String, in options: [String]) -> String? {
        let typed = Array(word.lowercased())
        let ranked = options.map { ($0, distance(typed, Array($0.lowercased()))) }
        guard let best = ranked.min(by: { $0.1 < $1.1 }), best.1 <= max(1, typed.count / 3), best.1 < typed.count
        else { return nil }
        return best.0
    }

    /// Letters to add, drop, change or swap with a neighbor to get from one word to the other.
    private static func distance(_ from: [Character], _ to: [Character]) -> Int {
        var beforeLast: [Int] = []
        var last = Array(0...to.count)
        for i in from.indices {
            var row = [i + 1]
            for j in to.indices {
                var cost = min(last[j + 1] + 1, row[j] + 1, last[j] + (from[i] == to[j] ? 0 : 1))
                if i > 0, j > 0, from[i] == to[j - 1], from[i - 1] == to[j] {
                    cost = min(cost, beforeLast[j - 1] + 1)
                }
                row.append(cost)
            }
            (beforeLast, last) = (last, row)
        }
        return last[to.count]
    }
}
