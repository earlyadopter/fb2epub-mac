import Foundation

public enum ConversionError: Error, LocalizedError, Sendable {
    case notFB2(String)
    case tooLarge(Int)
    case malformedXML(line: Int, column: Int, message: String)
    case archive(String)
    case unsupportedEncoding(String)
    case undecodable(String)
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notFB2(let root): "Not an FB2 book (the file's root element is <\(root)>)"
        case .tooLarge(let bytes): "File is too large (\(bytes / 1_048_576) MB; the limit is 200 MB)"
        case .malformedXML(let line, let column, let message): "Broken XML at line \(line), column \(column): \(message)"
        case .archive(let message): message
        case .unsupportedEncoding(let name): "Unsupported text encoding “\(name)”"
        case .undecodable(let name): "The text could not be decoded (tried \(name), UTF-8, windows-1251)"
        case .writeFailed(let message): message
        }
    }
}

public struct ConversionResult: Sendable {
    public let output: URL
    public let warnings: [String]
}

public enum FB2Converter {
    public static let maxInputBytes = 200 * 1_048_576
    static let maxArchiveEntryBytes = 500 * 1_048_576

    /// Whether a file looks like something this converter accepts (`.fb2`, `.fb2.zip`, `.zip`).
    public static func isCandidate(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return name.hasSuffix(".fb2") || name.hasSuffix(".zip")
    }

    /// Expands dropped items into the files to convert. Files dropped directly are kept as-is
    /// (the caller reports non-FB2 ones as skipped); folders are searched recursively, including
    /// all subfolders, for `.fb2` and `.fb2.zip` files. A plain `.zip` inside a folder is
    /// ignored, because a folder tree can hold many unrelated archives. Hidden files and
    /// package contents (e.g. `.app` bundles) are skipped. The order is stable: by path,
    /// sorted the way Finder sorts.
    public static func collectInputs(_ urls: [URL]) -> [URL] {
        var result: [URL] = []
        for url in urls {
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isFolder else { result.append(url); continue }
            var found: [URL] = []
            let enumerator = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants])
            while let item = enumerator?.nextObject() as? URL {
                let name = item.lastPathComponent.lowercased()
                guard name.hasSuffix(".fb2") || name.hasSuffix(".fb2.zip"),
                      (try? item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                found.append(item)
            }
            result += found.sorted {
                $0.path(percentEncoded: false).localizedStandardCompare($1.path(percentEncoded: false)) == .orderedAscending
            }
        }
        return result
    }

    /// `Book.fb2` → `Book.epub`, `Book.fb2.zip` → `Book.epub`, in the same folder.
    public static func outputURL(for input: URL) -> URL {
        var base = input.deletingPathExtension()
        if input.pathExtension.lowercased() == "zip", base.pathExtension.lowercased() == "fb2" {
            base = base.deletingPathExtension()
        }
        return base.appendingPathExtension("epub")
    }

    /// Converts a file and writes the EPUB next to it (replacing an existing one atomically).
    public static func convert(input: URL, output: URL? = nil, modified: Date = Date()) throws -> ConversionResult {
        let destination = output ?? outputURL(for: input)
        let size = try input.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= maxInputBytes else { throw ConversionError.tooLarge(size) }
        let raw = try Data(contentsOf: input)
        let fallbackTitle = outputURL(for: input).deletingPathExtension().lastPathComponent
        let (epub, warnings) = try makeEPUB(from: raw, fallbackTitle: fallbackTitle, modified: modified)
        try writeAtomically(epub, to: destination)
        return ConversionResult(output: destination, warnings: warnings)
    }

    /// Pure conversion: FB2 (or zipped FB2) bytes in, EPUB bytes and warnings out.
    public static func makeEPUB(from raw: Data, fallbackTitle: String = "Untitled",
                                modified: Date = Date()) throws -> (epub: Data, warnings: [String]) {
        var warnings: [String] = []
        var xml = raw
        if raw.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            xml = try extractFB2(fromZip: raw)
        }
        let decoded = try XMLDecoding.decode(xml)
        if decoded.guessed {
            warnings.append("Encoding guessed as \(decoded.encoding) (the file's encoding declaration was wrong)")
        }
        if decoded.replaced > 0 {
            warnings.append("\(decoded.replaced) damaged character(s) replaced with “\u{FFFD}”")
        }
        let root: XNode
        switch XMLTree.parse(decoded.data) {
        case .success(let node):
            root = node
        case .failure(let failure):
            switch XMLTree.parse(Data(XMLDecoding.repair(decoded.text).utf8)) {
            case .success(let node):
                root = node
                warnings.append("Repaired broken XML (line \(failure.line): \(failure.message))")
            case .failure:
                throw ConversionError.malformedXML(line: failure.line, column: failure.column, message: failure.message)
            }
        }
        guard root.name == "FictionBook" else { throw ConversionError.notFB2(root.name) }
        let builder = EPUBBuilder(root: root, fallbackTitle: fallbackTitle, modified: modified)
        let epub = builder.build()
        return (epub, warnings + builder.warnings)
    }

    static func extractFB2(fromZip data: Data) throws -> Data {
        let zip = try ZipReader(data)
        let books = zip.entries.filter {
            !$0.isDirectory && !$0.name.hasPrefix("__MACOSX/") && $0.name.lowercased().hasSuffix(".fb2")
        }
        guard books.count == 1 else {
            throw ConversionError.archive(books.isEmpty
                ? "The ZIP archive contains no .fb2 file"
                : "The ZIP archive contains \(books.count) .fb2 files; expected exactly one")
        }
        return try zip.extract(books[0], maxSize: maxArchiveEntryBytes)
    }

    /// Writes to a temporary file in the destination folder, then renames it over the
    /// destination, so a failure never leaves a half-written EPUB behind.
    static func writeAtomically(_ data: Data, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        let temp = folder.appendingPathComponent(".fb2epub-\(UUID().uuidString).tmp")
        do {
            try data.write(to: temp)
        } catch {
            throw ConversionError.writeFailed("Could not write to “\(folder.lastPathComponent)”: \(error.localizedDescription)")
        }
        if rename(temp.path(percentEncoded: false), url.path(percentEncoded: false)) != 0 {
            let reason = String(cString: strerror(errno))
            try? FileManager.default.removeItem(at: temp)
            throw ConversionError.writeFailed("Could not save “\(url.lastPathComponent)”: \(reason)")
        }
    }
}
