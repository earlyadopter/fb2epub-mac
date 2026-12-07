import Foundation
import Testing
@testable import FB2Core

let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Fixtures")
let fixedDate = Date(timeIntervalSince1970: 1_780_000_000)

// MARK: - Helpers

func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: fixtures.appendingPathComponent(name))
}

func convert(_ name: String) throws -> (epub: Data, warnings: [String]) {
    try FB2Converter.makeEPUB(from: fixture(name), fallbackTitle: "fallback", modified: fixedDate)
}

func unpack(_ epub: Data) throws -> [String: Data] {
    let zip = try ZipReader(epub)
    var files: [String: Data] = [:]
    for entry in zip.entries { files[entry.name] = try zip.extract(entry, maxSize: 100_000_000) }
    return files
}

func string(_ data: Data?) -> String { data.map { String(decoding: $0, as: UTF8.self) } ?? "" }

/// Content pages (chapters + notes) in spine order.
func contentPages(_ files: [String: Data]) -> [(name: String, xhtml: String)] {
    let opf = string(files["OEBPS/content.opf"])
    let order = opf.matches(of: #/<itemref idref="([^"]+)"/>/#).map { String($0.1) }
    return order.filter { $0.hasPrefix("ch") || $0.hasPrefix("notes") }
        .map { ("OEBPS/\($0).xhtml", string(files["OEBPS/\($0).xhtml"])) }
}

func squash(_ text: String) -> String { String(text.filter { !$0.isWhitespace }) }

func bodyText(xhtml: String) throws -> String {
    let root = try XMLTree.parse(Data(xhtml.utf8)).get()
    return root.first("body")?.text ?? ""
}

func fb2BodyText(_ raw: Data) throws -> String {
    let decoded = try XMLDecoding.decode(raw)
    let root = try XMLTree.parse(decoded.data).get()
    return root.all("body").map(\.text).joined()
}

/// Every character of every FB2 <body> must appear, in order, in the EPUB's content pages.
func assertTextPreserved(fb2: Data, epub: Data) throws {
    let files = try unpack(epub)
    let epubText = try contentPages(files).map { try bodyText(xhtml: $0.xhtml) }.joined()
    let source = try fb2BodyText(fb2.starts(with: [0x50, 0x4B]) ? FB2Converter.extractFB2(fromZip: fb2) : fb2)
    #expect(!squash(source).isEmpty)
    #expect(squash(epubText) == squash(source))
}

// MARK: - Conversion of well-formed books

@Test(arguments: [
    "ru-pushkin.fb2", "ru-pushkin.fb2.zip", "en-alice.fb2", "uk-mixed-scripts.fb2", "he-rtl.fb2",
    "encodings/ru-pushkin.cp1251.fb2", "encodings/ru-pushkin.koi8r.fb2", "encodings/ru-pushkin.cp866.fb2",
    "encodings/ru-pushkin.iso88595.fb2", "encodings/ru-pushkin.utf16.fb2",
])
func convertsWithoutLosingText(name: String) throws {
    let (epub, warnings) = try convert(name)
    #expect(warnings.isEmpty, "unexpected warnings: \(warnings)")
    try assertTextPreserved(fb2: fixture(name), epub: epub)
}

@Test(arguments: ["cp1251", "koi8r", "cp866", "iso88595", "utf16"])
func legacyEncodingsProduceIdenticalPages(suffix: String) throws {
    let reference = try contentPages(unpack(convert("ru-pushkin.fb2").epub))
    let variant = try contentPages(unpack(convert("encodings/ru-pushkin.\(suffix).fb2").epub))
    #expect(variant.map(\.name) == reference.map(\.name))
    #expect(variant.map(\.xhtml) == reference.map(\.xhtml))
}

@Test func cyrillicMetadataAndStructure() throws {
    let files = try unpack(convert("ru-pushkin.fb2").epub)
    let opf = string(files["OEBPS/content.opf"])
    #expect(opf.contains("<dc:title id=\"title\">Капитанская дочка (отрывки)</dc:title>"))
    #expect(opf.contains(">Александр Сергеевич Пушкин</dc:creator>"))
    #expect(opf.contains("property=\"file-as\">Пушкин, Александр Сергеевич</meta>"))
    #expect(opf.contains("<dc:language>ru</dc:language>"))
    #expect(opf.contains("belongs-to-collection\" id=\"series\">Тестовая серия</meta>"))
    #expect(opf.contains("properties=\"cover-image\""))
    #expect(opf.contains("urn:uuid:6f1c3a52-8d2e-4b7a-9c1f-2a3b4c5d6e7f"))
    #expect(string(files["OEBPS/ch002.xhtml"]).contains("xml:lang=\"ru\""))

    let nav = string(files["OEBPS/nav.xhtml"])
    #expect(nav.contains(">Глава I. Сержант гвардии</a>"))
    #expect(nav.contains(">Примечания</a>"))
}

@Test func footnotesLinkBothWays() throws {
    let files = try unpack(convert("ru-pushkin.fb2").epub)
    let chapter = string(files["OEBPS/ch002.xhtml"])
    let notes = string(files["OEBPS/notes.xhtml"])
    #expect(chapter.contains("<a epub:type=\"noteref\" class=\"noteref\" id=\"nref-1\" href=\"notes.xhtml#n1\">[1]</a>"))
    #expect(notes.contains("<aside epub:type=\"footnote\" class=\"note\" id=\"n1\">"))
    #expect(notes.contains("<a href=\"ch002.xhtml#nref-1\">1</a>"))
}

@Test func rightToLeftBooks() throws {
    let files = try unpack(convert("he-rtl.fb2").epub)
    #expect(string(files["OEBPS/content.opf"]).contains("page-progression-direction=\"rtl\""))
    #expect(string(files["OEBPS/ch001.xhtml"]).contains("dir=\"rtl\""))
}

@Test func escapingAndInlineFormatting() throws {
    let files = try unpack(convert("en-alice.fb2").epub)
    let page = string(files["OEBPS/ch002.xhtml"])
    #expect(page.contains("Ampersand &amp; less-than &lt; greater-than &gt;"))
    #expect(page.contains("H<sub>2</sub>O, E = mc<sup>2</sup>, <s>struck</s>, <code>code()</code>"))
    #expect(page.contains("<a href=\"https://www.gutenberg.org/ebooks/11\">a link</a>"))
    #expect(page.contains("<td colspan=\"2\">The White Rabbit</td>"))
    #expect(page.contains("<img class=\"inline\" src=\"images/img001.png\""))
    // Untitled top-level section is still in the table of contents.
    #expect(string(files["OEBPS/nav.xhtml"]).contains(">Alice was beginning to get very tired of…</a>"))
}

// MARK: - Packaging

@Test func mimetypeIsFirstAndStored() throws {
    let epub = try convert("ru-pushkin.fb2").epub
    let bytes = [UInt8](epub.prefix(38 + 20))
    #expect(bytes[0..<4] == [0x50, 0x4B, 0x03, 0x04])
    #expect(bytes[8] == 0 && bytes[9] == 0)        // method: stored
    #expect(bytes[28] == 0 && bytes[29] == 0)      // no extra field
    #expect(String(decoding: bytes[30..<38], as: UTF8.self) == "mimetype")
    #expect(String(decoding: bytes[38..<58], as: UTF8.self) == "application/epub+zip")
}

@Test func zipRoundTrip() throws {
    var writer = ZipWriter(modified: fixedDate)
    let big = Data(String(repeating: "Съешь же ещё этих мягких французских булок. ", count: 2000).utf8)
    writer.add(path: "a.txt", data: big)
    writer.add(path: "пусто.txt", data: Data())
    writer.add(path: "stored.bin", data: Data([1, 2, 3]), compress: false)
    let reader = try ZipReader(writer.finish())
    #expect(reader.entries.map(\.name) == ["a.txt", "пусто.txt", "stored.bin"])
    #expect(reader.entries[0].method == 8)
    #expect(try reader.extract(reader.entries[0], maxSize: .max) == big)
    #expect(try reader.extract(reader.entries[1], maxSize: .max).isEmpty)
    #expect(try reader.extract(reader.entries[2], maxSize: .max) == Data([1, 2, 3]))
}

// MARK: - Large books

@Test func largeChaptersAreSplitWithoutLosingText() throws {
    let paragraph = "<p>Длинный абзац для проверки разбиения большой главы на несколько файлов, номер {n}.</p>\n"
    var xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0"><description><title-info>
    <book-title>Big</book-title><lang>ru</lang></title-info></description><body>
    <section id="huge"><title><p>Огромная глава</p></title>
    """
    for n in 0..<4000 { xml += paragraph.replacingOccurrences(of: "{n}", with: String(n)) }
    xml += "</section><section><title><p>Part</p></title>"
    for part in 0..<3 {
        xml += "<section><title><p>Sub \(part)</p></title>"
        for n in 0..<1200 { xml += paragraph.replacingOccurrences(of: "{n}", with: "\(part)-\(n)") }
        xml += "</section>"
    }
    xml += "</section></body></FictionBook>"
    let data = Data(xml.utf8)

    let (epub, _) = try FB2Converter.makeEPUB(from: data, modified: fixedDate)
    let files = try unpack(epub)
    let pages = contentPages(files)
    #expect(pages.count >= 5)
    #expect(pages.allSatisfy { $0.xhtml.utf8.count < 400_000 })
    try assertTextPreserved(fb2: data, epub: epub)
    let nav = string(files["OEBPS/nav.xhtml"])
    for part in 0..<3 { #expect(nav.contains(">Sub \(part)</a>")) }
}

// MARK: - Broken and hostile input

@Test func wrongEncodingDeclarationIsDetected() throws {
    let (epub, warnings) = try convert("broken/wrong-declaration.fb2")
    #expect(warnings.contains { $0.contains("windows-1251") })
    #expect(try string(unpack(epub)["OEBPS/ch002.xhtml"]).contains("Отец мой Андрей Петрович Гринёв"))
}

@Test func bareAmpersandsAreRepaired() throws {
    let (epub, warnings) = try convert("broken/unescaped-amp.fb2")
    #expect(warnings.contains { $0.hasPrefix("Repaired broken XML") })
    #expect(try string(unpack(epub)["OEBPS/ch001.xhtml"]).contains("Tom &amp; Jerry\u{A0}forever — R&amp;D."))
}

@Test func truncatedFileFailsWithLocation() throws {
    #expect {
        _ = try convert("broken/truncated.fb2")
    } throws: { error in
        guard case ConversionError.malformedXML(let line, _, _) = error else { return false }
        return line > 1
    }
}

@Test func nonFB2XMLIsRejected() throws {
    #expect(throws: ConversionError.self) { _ = try convert("broken/not-fb2.fb2") }
}

@Test func badImagesAreDroppedButTextSurvives() throws {
    let (epub, warnings) = try convert("broken/bad-base64.fb2")
    #expect(warnings.contains { $0.contains("“junk” could not be decoded") })
    #expect(warnings.contains { $0.contains("“text” is not a JPEG") })
    #expect(try string(unpack(epub)["OEBPS/ch001.xhtml"]).contains("Text survives."))
}

@Test func externalEntitiesAreNeverRead() throws {
    let hosts = (try? String(contentsOfFile: "/etc/hosts", encoding: .utf8)) ?? "localhost"
    let marker = hosts.split(separator: "\n").first { !$0.hasPrefix("#") && !$0.isEmpty }.map(String.init) ?? "localhost"
    do {
        let (epub, _) = try convert("broken/xxe.fb2")
        let all = try unpack(epub).values.map { string($0) }.joined()
        #expect(!all.contains(marker))
        #expect(!all.contains("localhost"))
    } catch is ConversionError {
        // Refusing the file is also acceptable.
    }
}

@Test func zipBombsAreRefused() throws {
    var writer = ZipWriter(modified: fixedDate)
    writer.add(path: "bomb.fb2", data: Data(repeating: 0x20, count: 50_000_000))
    #expect {
        _ = try FB2Converter.makeEPUB(from: writer.finish())
    } throws: { error in
        guard case ConversionError.archive(let message) = error else { return false }
        return message.contains("zip bomb")
    }
}

@Test func deeplyNestedXMLIsRefused() throws {
    let depth = 5000
    let xml = "<FictionBook><body>" + String(repeating: "<section>", count: depth) + "x"
        + String(repeating: "</section>", count: depth) + "</body></FictionBook>"
    #expect(throws: ConversionError.self) { _ = try FB2Converter.makeEPUB(from: Data(xml.utf8)) }
}

// MARK: - Files on disk

@Test func outputNames() {
    let cases = [
        ("/b/Книга.fb2", "/b/Книга.epub"),
        ("/b/Book.FB2", "/b/Book.epub"),
        ("/b/Book.fb2.zip", "/b/Book.epub"),
        ("/b/Book.zip", "/b/Book.epub"),
        ("/b/Tolstoy. War and Peace.fb2", "/b/Tolstoy. War and Peace.epub"),
    ]
    for (input, expected) in cases {
        #expect(FB2Converter.outputURL(for: URL(fileURLWithPath: input)).path(percentEncoded: false) == expected)
    }
}

@Test func convertsNextToSourceAndReplacesExistingEPUB() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fb2epub-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let input = folder.appendingPathComponent("Капитанская дочка.fb2")
    try fixture("ru-pushkin.fb2").write(to: input)
    let existing = folder.appendingPathComponent("Капитанская дочка.epub")
    try Data("old".utf8).write(to: existing)

    let result = try FB2Converter.convert(input: input, modified: fixedDate)
    #expect(result.output.lastPathComponent == "Капитанская дочка.epub")
    #expect(try Data(contentsOf: existing).starts(with: [0x50, 0x4B, 0x03, 0x04]))
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted()
    #expect(names == ["Капитанская дочка.epub", "Капитанская дочка.fb2"])
}

@Test func deterministicOutput() throws {
    #expect(try convert("ru-pushkin.fb2").epub == convert("ru-pushkin.fb2").epub)
}

@Test func oneDamagedByteDoesNotTurnTheBookIntoMojibake() throws {
    var bytes = [UInt8](try fixture("ru-pushkin.fb2"))
    let target = Array("Нас было".utf8)
    let at = (0...(bytes.count - target.count)).first { Array(bytes[$0..<($0 + target.count)]) == target }!
    bytes[at + 1] = 0xFF // break the second byte of "Н"
    let (epub, warnings) = try FB2Converter.makeEPUB(from: Data(bytes), modified: fixedDate)
    #expect(warnings == ["2 damaged character(s) replaced with “\u{FFFD}”"]) // orphaned lead byte + 0xFF
    #expect(try string(unpack(epub)["OEBPS/ch002.xhtml"]).contains("Отец мой Андрей Петрович Гринёв"))
}

@Test func foldersAreSearchedRecursivelyAndEPUBsLandInTheirSubfolders() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("fb2epub-tree-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let book = try fixture("ru-pushkin.fb2")
    let layout = ["Top.fb2", "Пушкин/Повести/Капитанская дочка.fb2", "Пушкин/Стихи.fb2.zip",
                  "a/b/c/d/Deep.FB2", "Other/archive.zip", "Other/readme.txt", ".hidden/Secret.fb2",
                  "Some.app/Contents/Inner.fb2"]
    for path in layout {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (path.hasSuffix(".zip") ? fixture("ru-pushkin.fb2.zip") : book).write(to: url)
    }
    let inputs = FB2Converter.collectInputs([root])
    // The enumerator reports /private/var/… for /var/…, so cut at the root folder's own name.
    let relative = inputs.map { $0.path(percentEncoded: false).components(separatedBy: root.lastPathComponent + "/").last! }
    #expect(relative == ["a/b/c/d/Deep.FB2", "Top.fb2", "Пушкин/Повести/Капитанская дочка.fb2", "Пушкин/Стихи.fb2.zip"])

    for input in inputs { _ = try FB2Converter.convert(input: input, modified: fixedDate) }
    for expected in ["a/b/c/d/Deep.epub", "Top.epub", "Пушкин/Повести/Капитанская дочка.epub", "Пушкин/Стихи.epub"] {
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(expected).path(percentEncoded: false)), "\(expected)")
    }
    // A file dropped directly is passed through even if it is not an FB2 (shown as skipped).
    let direct = root.appendingPathComponent("Other/readme.txt")
    #expect(FB2Converter.collectInputs([direct]) == [direct])
}
