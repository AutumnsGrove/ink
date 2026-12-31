/// Byte-level line helpers for the parsers. Every delimiter they look for is ASCII, and ASCII bytes never
/// occur inside a multi-byte UTF-8 sequence, so a whole vault can be screened without building Characters.
enum LineScan {
    /// Calls `body` with each LF, CRLF or CR separated line, including a final empty one.
    static func lines(_ bytes: UnsafeBufferPointer<UInt8>, _ body: (UnsafeBufferPointer<UInt8>) -> Void) {
        var start = 0
        var i = 0
        while i < bytes.count {
            let byte = bytes[i]
            if byte == 10 || byte == 13 {
                body(UnsafeBufferPointer(rebasing: bytes[start..<i]))
                if byte == 13, i + 1 < bytes.count, bytes[i + 1] == 10 { i += 1 }
                start = i + 1
            }
            i += 1
        }
        body(UnsafeBufferPointer(rebasing: bytes[start...]))
    }

    /// A code fence: up to three spaces, then three or more backticks or tildes.
    static func fence(_ line: UnsafeBufferPointer<UInt8>) -> (UInt8, Int)? {
        var i = 0
        while i < line.count, line[i] == 32 { i += 1 }
        guard i <= 3, i < line.count, line[i] == 96 || line[i] == 126 else { return nil }
        var n = 0
        while i + n < line.count, line[i + n] == line[i] { n += 1 }
        return n >= 3 ? (line[i], n) : nil
    }

    /// Calls `body` with every line outside code fences that contains `marker`.
    static func unfenced(_ text: Substring, containing marker: UInt8, _ body: (String) -> Void) {
        var copy = text
        copy.withUTF8 { bytes in
            var open: (UInt8, Int)?
            lines(bytes) { line in
                if let found = fence(line) {
                    if let current = open {
                        if found.0 == current.0 && found.1 >= current.1 { open = nil }
                    } else {
                        open = found
                    }
                    return
                }
                if open == nil, line.contains(marker) { body(String(decoding: line, as: UTF8.self)) }
            }
        }
    }
}
