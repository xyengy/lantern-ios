import Foundation

// P10 regression check: Swift StoryLogic.parseTurn must produce the same beat as server.py parse_turn
// for the golden cases in tools/parse_golden_cases.json (generated from server.py).

func normalize(_ v: Any) -> Any {
    if let d = v as? [String: Any] {
        var out: [String: Any] = [:]
        for (k, val) in d { out[k] = normalize(val) }
        return out
    }
    if let a = v as? [Any] { return a.map { normalize($0) } }
    if let n = v as? NSNumber {
        if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
        let d = n.doubleValue
        if d == d.rounded() && abs(d) < 9e15 { return Int(d) }
        return d
    }
    return v
}

func canonJSON(_ obj: Any) -> String {
    let norm = normalize(obj)
    if let data = try? JSONSerialization.data(withJSONObject: norm, options: [.sortedKeys]),
       let s = String(data: data, encoding: .utf8) { return s }
    return "\(norm)"
}

@main
enum ParseGolden {
    static func main() {
        guard CommandLine.arguments.count > 1 else {
            print("usage: parse_golden <parse_golden_cases.json>")
            exit(2)
        }
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cases = root["cases"] as? [[String: Any]] else {
            print("FAIL could not read golden cases")
            exit(2)
        }

        var failures = 0
        for c in cases {
            let name = c["name"] as? String ?? "?"
            let text = c["text"] as? String ?? ""
            let prev = c["prev"] as? [String: Any]
            guard let story = c["story"] as? [String: Any], let expected = c["expected"] as? [String: Any] else {
                failures += 1
                print("FAIL \(name) malformed case")
                continue
            }
            do {
                var actual = try StoryLogic.parseTurn(text, prev: prev, story: story)
                actual.removeValue(forKey: "ts")
                actual.removeValue(forKey: "player_action")
                let a = canonJSON(actual)
                let e = canonJSON(expected)
                if a == e {
                    print("PASS \(name)")
                } else {
                    failures += 1
                    print("FAIL \(name)\n  expected: \(e)\n  actual:   \(a)")
                }
            } catch {
                failures += 1
                print("FAIL \(name) threw \(error)")
            }
        }
        if failures == 0 {
            print("ALL PASS \(cases.count) parse golden cases")
            exit(0)
        }
        print("FAILURES \(failures)/\(cases.count)")
        exit(1)
    }
}
