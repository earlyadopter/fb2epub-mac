import Compression
import Foundation

/// Just enough ZIP to write EPUB containers and read `.fb2.zip` files. No third-party code:
/// raw DEFLATE comes from Apple's Compression framework (`COMPRESSION_ZLIB` is RFC 1951).

enum CRC32 {
    static let table: [UInt32] = (0..<256).map { n in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1) }
        return c
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        table.withUnsafeBufferPointer { table in
            data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                for byte in bytes { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
            }
        }
        return crc ^ 0xFFFF_FFFF
    }
}

enum Deflate {
    static func compress(_ input: Data) -> Data? {
        guard !input.isEmpty else { return nil }
        let capacity = input.count + input.count / 8 + 1024
        var output = Data(count: capacity)
        let written = output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                          src.bindMemory(to: UInt8.self).baseAddress!, input.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        output.count = written
        return output
    }

    /// Inflates into a buffer of exactly `expectedSize` bytes, so a lying header can never
    /// make it allocate or write more than that.
    static func decompress(_ input: Data, expectedSize: Int) -> Data? {
        if expectedSize == 0 { return Data() }
        guard !input.isEmpty else { return nil }
        var output = Data(count: expectedSize)
        let written = output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, expectedSize,
                                          src.bindMemory(to: UInt8.self).baseAddress!, input.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        return written == expectedSize ? output : nil
    }
}

extension Data {
    mutating func appendLE(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8(value >> 8))
    }

    mutating func appendLE(_ value: UInt32) {
        for shift in stride(from: 0, to: 32, by: 8) { append(UInt8((value >> UInt32(shift)) & 0xFF)) }
    }

    fileprivate func le16(_ offset: Int) throws -> UInt16 {
        guard offset >= 0, offset + 2 <= count else { throw ConversionError.archive("The ZIP archive is damaged") }
        return UInt16(self[offset]) | UInt16(self[offset + 1]) << 8
    }

    fileprivate func le32(_ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset + 4 <= count else { throw ConversionError.archive("The ZIP archive is damaged") }
        return UInt32(self[offset]) | UInt32(self[offset + 1]) << 8
            | UInt32(self[offset + 2]) << 16 | UInt32(self[offset + 3]) << 24
    }
}

struct ZipWriter {
    private var archive = Data()
    private var central = Data()
    private var count: UInt16 = 0
    private let dosTime: UInt16
    private let dosDate: UInt16

    init(modified: Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: modified)
        let year = Swift.max(1980, Swift.min(2107, c.year ?? 1980))
        dosTime = UInt16((c.hour ?? 0) << 11 | (c.minute ?? 0) << 5 | (c.second ?? 0) / 2)
        dosDate = UInt16((year - 1980) << 9 | (c.month ?? 1) << 5 | (c.day ?? 1))
    }

    /// Adds an entry. Entries are stored when `compress` is false or deflate does not help.
    /// No extra fields are ever written (EPUB requires this for `mimetype`).
    mutating func add(path: String, data: Data, compress: Bool = true) {
        let name = Data(path.utf8)
        let crc = CRC32.checksum(data)
        var method: UInt16 = 0
        var payload = data
        if compress, let deflated = Deflate.compress(data), deflated.count < data.count {
            method = 8
            payload = deflated
        }
        let offset = UInt32(archive.count)
        let flags: UInt16 = 0x0800 // names are UTF-8

        archive.appendLE(UInt32(0x0403_4B50))
        archive.appendLE(UInt16(20))
        archive.appendLE(flags)
        archive.appendLE(method)
        archive.appendLE(dosTime)
        archive.appendLE(dosDate)
        archive.appendLE(crc)
        archive.appendLE(UInt32(payload.count))
        archive.appendLE(UInt32(data.count))
        archive.appendLE(UInt16(name.count))
        archive.appendLE(UInt16(0))
        archive.append(name)
        archive.append(payload)

        central.appendLE(UInt32(0x0201_4B50))
        central.appendLE(UInt16(20)) // version made by
        central.appendLE(UInt16(20)) // version needed
        central.appendLE(flags)
        central.appendLE(method)
        central.appendLE(dosTime)
        central.appendLE(dosDate)
        central.appendLE(crc)
        central.appendLE(UInt32(payload.count))
        central.appendLE(UInt32(data.count))
        central.appendLE(UInt16(name.count))
        central.appendLE(UInt16(0)) // extra
        central.appendLE(UInt16(0)) // comment
        central.appendLE(UInt16(0)) // disk
        central.appendLE(UInt16(0)) // internal attributes
        central.appendLE(UInt32(0)) // external attributes
        central.appendLE(offset)
        central.append(name)
        count += 1
    }

    func finish() -> Data {
        var out = archive
        let centralOffset = UInt32(out.count)
        out.append(central)
        out.appendLE(UInt32(0x0605_4B50))
        out.appendLE(UInt16(0))
        out.appendLE(UInt16(0))
        out.appendLE(count)
        out.appendLE(count)
        out.appendLE(UInt32(central.count))
        out.appendLE(centralOffset)
        out.appendLE(UInt16(0))
        return out
    }
}

struct ZipEntry {
    let name: String
    let flags: UInt16
    let method: UInt16
    let crc: UInt32
    let compressedSize: Int
    let size: Int
    let headerOffset: Int

    var isDirectory: Bool { name.hasSuffix("/") }
}

struct ZipReader {
    let data: Data
    let entries: [ZipEntry]

    init(_ input: Data) throws {
        let data = Data(input) // zero-based indices
        self.data = data
        self.entries = try Self.readCentralDirectory(data)
    }

    private static func readCentralDirectory(_ data: Data) throws -> [ZipEntry] {
        var end = -1
        var position = data.count - 22
        let lowest = Swift.max(0, data.count - 22 - 65_535)
        while position >= lowest {
            if try data.le32(position) == 0x0605_4B50 { end = position; break }
            position -= 1
        }
        guard end >= 0 else { throw ConversionError.archive("Not a valid ZIP archive") }
        let total = Int(try data.le16(end + 10))
        var offset = Int(try data.le32(end + 16))
        var entries: [ZipEntry] = []
        for _ in 0..<total {
            guard try data.le32(offset) == 0x0201_4B50 else {
                throw ConversionError.archive("The ZIP archive is damaged")
            }
            let nameLength = Int(try data.le16(offset + 28))
            let extraLength = Int(try data.le16(offset + 30))
            let commentLength = Int(try data.le16(offset + 32))
            guard offset + 46 + nameLength <= data.count else {
                throw ConversionError.archive("The ZIP archive is damaged")
            }
            let nameBytes = data.subdata(in: (offset + 46)..<(offset + 46 + nameLength))
            entries.append(ZipEntry(
                name: String(data: nameBytes, encoding: .utf8) ?? String(decoding: nameBytes, as: UTF8.self),
                flags: try data.le16(offset + 8),
                method: try data.le16(offset + 10),
                crc: try data.le32(offset + 16),
                compressedSize: Int(try data.le32(offset + 20)),
                size: Int(try data.le32(offset + 24)),
                headerOffset: Int(try data.le32(offset + 42))))
            offset += 46 + nameLength + extraLength + commentLength
        }
        return entries
    }

    func extract(_ entry: ZipEntry, maxSize: Int) throws -> Data {
        if entry.flags & 1 != 0 { throw ConversionError.archive("The ZIP archive is password-protected") }
        guard entry.size <= maxSize else {
            throw ConversionError.archive("The file inside the ZIP is too large (\(entry.size / 1_048_576) MB)")
        }
        if entry.size > 1_048_576 && entry.size / Swift.max(entry.compressedSize, 1) > 100 {
            throw ConversionError.archive("The ZIP archive looks like a zip bomb (compression ratio over 100:1)")
        }
        guard try data.le32(entry.headerOffset) == 0x0403_4B50 else {
            throw ConversionError.archive("The ZIP archive is damaged")
        }
        let start = entry.headerOffset + 30 + Int(try data.le16(entry.headerOffset + 26))
            + Int(try data.le16(entry.headerOffset + 28))
        guard start + entry.compressedSize <= data.count else {
            throw ConversionError.archive("The ZIP archive is damaged")
        }
        let raw = data.subdata(in: start..<(start + entry.compressedSize))
        let output: Data
        switch entry.method {
        case 0:
            guard raw.count == entry.size else { throw ConversionError.archive("The ZIP archive is damaged") }
            output = raw
        case 8:
            guard let inflated = Deflate.decompress(raw, expectedSize: entry.size) else {
                throw ConversionError.archive("The ZIP archive is damaged")
            }
            output = inflated
        default:
            throw ConversionError.archive("Unsupported ZIP compression method \(entry.method)")
        }
        guard CRC32.checksum(output) == entry.crc else {
            throw ConversionError.archive("The ZIP archive is damaged (checksum mismatch)")
        }
        return output
    }
}
