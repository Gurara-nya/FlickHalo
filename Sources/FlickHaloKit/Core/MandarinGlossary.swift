import Foundation

/// Only consider a single wrong character in a user-supplied Mandarin name.
/// Keep tones, skip ambiguous names and do not touch other languages or commands.
package enum MandarinGlossary {
    private static func isHan(_ character: Character) -> Bool {
        character.unicodeScalars.count == 1 && character.unicodeScalars.first?.properties.isIdeographic == true
    }

    package static func correct(_ input: String, terms: [String]) -> String {
        let names = Set(terms.filter { (3...16).contains($0.count) && $0.allSatisfy(isHan) })
        guard !names.isEmpty else { return input }
        let groups = Dictionary(grouping: names) { $0.applyingTransform(.toLatin, reverse: false) ?? "" }
        let usable = groups.compactMap { key, group -> (String, [Character])? in
            guard group.count == 1, !key.isEmpty else { return nil }
            return (key, Array(group[0]))
        }.sorted { $0.1.count > $1.1.count }
        var text = Array(input)
        var index = 0
        while index < text.count {
            var advance = 1
            if isHan(text[index]) {
                for (sound, name) in usable where index + name.count <= text.count {
                    var different = 0
                    for i in name.indices where text[index + i] != name[i] {
                        different += 1
                        if different > 1 { break }
                    }
                    if different == 0 { advance = name.count; break }
                    guard different == 1 else { continue }
                    let range = index..<(index + name.count)
                    let candidate = String(text[range])
                    guard candidate.allSatisfy(isHan), !names.contains(candidate),
                          candidate.applyingTransform(.toLatin, reverse: false) == sound else { continue }
                    text.replaceSubrange(range, with: name)
                    advance = name.count
                    break
                }
            }
            index += advance
        }
        return String(text)
    }
}
