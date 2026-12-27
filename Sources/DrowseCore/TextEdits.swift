import Foundation

/// Finds values in JSON text, so that one of them can be replaced and the rest of the file stays as it is.
struct JSONText {
    private let bytes: [UInt8]

    init(_ data: Data) { bytes = [UInt8](data) }

    /// The range of the value at `path`, a list of object keys.
    func value(at path: [String]) -> Range<Int>? {
        var start = skipSpace(0)
        for key in path {
            guard let next = member(key, of: start) else { return nil }
            start = next
        }
        return end(of: start).map { start..<$0 }
    }

    private func member(_ key: String, of object: Int) -> Int? {
        guard object < bytes.count, bytes[object] == UInt8(ascii: "{") else { return nil }
        var index = skipSpace(object + 1)
        while index < bytes.count, bytes[index] == UInt8(ascii: "\"") {
            guard let nameEnd = end(of: index) else { return nil }
            let name = try? JSONDecoder().decode(String.self, from: Data(bytes[index..<nameEnd]))
            let value = skipSpace(skipSpace(nameEnd) + 1)
            if name == key { return value }
            guard let valueEnd = end(of: value) else { return nil }
            index = skipSpace(skipSpace(valueEnd) + 1)
        }
        return nil
    }

    private func skipSpace(_ index: Int) -> Int {
        var index = index
        while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
        return index
    }

    private func end(of start: Int) -> Int? {
        var depth = 0
        var index = start
        var inString = false
        while index < bytes.count {
            let byte = bytes[index]
            if inString {
                if byte == UInt8(ascii: "\\") { index += 1 }
                if byte == UInt8(ascii: "\"") {
                    inString = false
                    if depth == 0 { return index + 1 }
                }
            } else {
                switch byte {
                case UInt8(ascii: "\""): inString = true
                case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    if depth == 0 { return index }
                    depth -= 1
                    if depth == 0 { return index + 1 }
                case UInt8(ascii: ","), 0x20, 0x09, 0x0A, 0x0D: if depth == 0 { return index }
                default: break
                }
            }
            index += 1
        }
        return depth == 0 && !inString ? index : nil
    }
}

/// Finds a table of a TOML file by its header, for the same purpose.
struct TOMLText {
    private struct Piece {
        var text: String
        var header: [String]?
        var key: String?
    }

    private let pieces: [Piece]

    /// Splits the text into headers, whole `key = value` statements and everything else.
    init(_ text: String) {
        var pieces: [Piece] = []
        var open = Openness()
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if open.isOpen {
                pieces[pieces.count - 1].text += "\n" + line
                open.read(line)
                continue
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            var piece = Piece(text: line)
            if trimmed.hasPrefix("[") {
                piece.header = trimmed.hasPrefix("[[") ? ["[["] : Self.names(trimmed.dropFirst())
            } else if !trimmed.isEmpty, !trimmed.hasPrefix("#") {
                piece.key = Self.names(trimmed[...]).first
                open.read(line)
            }
            pieces.append(piece)
        }
        self.pieces = pieces
    }

    /// The parts of a dotted name, up to `]` or `=`.
    private static func names(_ text: Substring) -> [String] {
        var parts: [String] = []
        var part = ""
        var quote: Character?
        for character in text {
            if let current = quote {
                if character == current { quote = nil } else { part.append(character) }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == "." {
                parts.append(part)
                part = ""
            } else if character == "]" || character == "=" {
                break
            } else if !character.isWhitespace {
                part.append(character)
            }
        }
        return parts + [part]
    }

    /// The text with the table at `path` changed: statements with `keys` and the subtables with those names
    /// are cut out. Statements of `added` go right under the header, its subtables to the end of the table.
    /// Also returns what was cut, in a form that can be added again.
    func replacing(_ keys: Set<String>, in path: [String], with added: String) -> (text: String, cut: String)? {
        let new = TOMLText(added).pieces
        let subtables = new.firstIndex { $0.header != nil } ?? new.endIndex
        var output: [String] = []
        var cut: [String] = []
        var inTable = false
        var inCutSubtable = false
        var found = false
        for piece in pieces {
            if let header = piece.header {
                if inTable { output += new[subtables...].map(\.text) }
                inTable = header == path
                inCutSubtable =
                    header.count > path.count && Array(header.prefix(path.count)) == path
                    && keys.contains(header[path.count])
            }
            if inCutSubtable || inTable && piece.key.map(keys.contains) == true {
                cut.append(piece.text)
            } else {
                output.append(piece.text)
            }
            if inTable, piece.header != nil {
                found = true
                output += new[..<subtables].map(\.text)
            }
        }
        if inTable { output += new[subtables...].map(\.text) }
        guard found else { return nil }
        return (output.joined(separator: "\n"), cut.joined(separator: "\n"))
    }

    /// Whether a string or an array is still open at the end of a line.
    private struct Openness {
        private var depth = 0
        private var multiline: String?
        var isOpen: Bool { depth > 0 || multiline != nil }

        mutating func read(_ line: String) {
            var rest = line[...]
            while let character = rest.first {
                if let end = multiline {
                    guard let range = rest.range(of: end) else { return }
                    rest = rest[range.upperBound...]
                    multiline = nil
                } else if rest.hasPrefix("\"\"\"") || rest.hasPrefix("'''") {
                    multiline = String(rest.prefix(3))
                    rest = rest.dropFirst(3)
                } else if character == "\"" || character == "'" {
                    rest = rest.dropFirst()
                    while let next = rest.first, next != character {
                        rest = rest.dropFirst(next == "\\" && character == "\"" ? 2 : 1)
                    }
                    rest = rest.dropFirst()
                } else if character == "#" {
                    return
                } else {
                    if "[{".contains(character) { depth += 1 }
                    if "]}".contains(character) { depth -= 1 }
                    rest = rest.dropFirst()
                }
            }
        }
    }
}
