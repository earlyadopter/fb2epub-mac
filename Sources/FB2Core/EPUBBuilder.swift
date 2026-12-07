import CryptoKit
import Foundation
import NaturalLanguage

struct Person {
    var first = "", middle = "", last = "", nickname = ""

    init(_ node: XNode) {
        first = collapse(node.first("first-name")?.text ?? "")
        middle = collapse(node.first("middle-name")?.text ?? "")
        last = collapse(node.first("last-name")?.text ?? "")
        nickname = collapse(node.first("nickname")?.text ?? "")
    }

    var display: String {
        let parts = [first, middle, last].filter { !$0.isEmpty }
        return parts.isEmpty ? nickname : parts.joined(separator: " ")
    }

    var fileAs: String {
        guard !last.isEmpty else { return display }
        let rest = [first, middle].filter { !$0.isEmpty }.joined(separator: " ")
        return rest.isEmpty ? last : "\(last), \(rest)"
    }
}

struct ImageAsset {
    let path: String
    let mediaType: String
    let data: Data
    let manifestID: String
}

struct TOCEntry {
    let depth: Int
    let label: String
    let href: String
}

/// One XHTML file: a section (or the part of one) rendered at a given depth.
struct UnitItem {
    var file = ""
    let node: XNode
    let children: [XChild]
    let depth: Int
    let isFirst: Bool
    let isNotes: Bool
    /// Sections whose own heading part was empty; their ids resolve to this file.
    let carried: [XNode]
}

/// Builds an EPUB 3 (with EPUB 2 NCX) from a parsed FB2 tree.
///
/// Rendering runs twice: the first pass only records which file every id ends up in, so the
/// second pass can write links that point at the right file. Text content is never altered.
final class EPUBBuilder {
    static let splitThreshold = 250_000

    private let root: XNode
    private let modified: Date
    private(set) var warnings: [String] = []
    private var warningSet: Set<String> = []
    private var silent = false

    // Metadata
    private var title: String
    private var lang = "und"
    private var isRTL = false
    private var authors: [Person] = []
    private var translators: [Person] = []
    private var annotation: XNode?
    private var coverID: String?
    private var sequence: (name: String, number: String?)?
    private var date: String?
    private var publisher: String?
    private var isbn: String?
    private var documentID = ""

    // Images
    private var assets: [String: ImageAsset] = [:]
    private var usedAssets: [String] = []
    private var usedAssetSet: Set<String> = []

    // Ids
    private var nodeIDs: [ObjectIdentifier: String] = [:]
    private var sourceIDs: [String: String] = [:]
    private var usedIDs: Set<String> = []
    private var generatedIDs: [ObjectIdentifier: String] = [:]
    private var generatedCounter = 0
    private var noteTargets: Set<String> = []
    private var fileOnlyTargets: [String: String] = [:]

    // Render state
    private var currentFile = ""
    private var knownIDs: [String: String] = [:]
    private var renderedIDs: [String: String] = [:]
    private var noteBackRefs: [String: String] = [:]
    private var toc: [TOCEntry] = []
    private var insideLink = false
    private var carry: [XNode] = []
    private var sizeCache: [ObjectIdentifier: Int] = [:]

    init(root: XNode, fallbackTitle: String, modified: Date) {
        self.root = root
        self.title = fallbackTitle.isEmpty ? "Untitled" : fallbackTitle
        self.modified = modified
    }

    private func warn(_ message: String) {
        guard !silent, warningSet.insert(message).inserted else { return }
        warnings.append(message)
    }

    // MARK: - Build

    func build() -> Data {
        readMetadata()
        loadBinaries()

        let bodies = root.all("body")
        var mainBodies = bodies.filter { $0.attr("name") == nil }
        var notesBodies = bodies.filter { $0.attr("name") != nil }
        if mainBodies.isEmpty, let first = bodies.first {
            mainBodies = [first]
            notesBodies = Array(bodies.dropFirst())
        }
        for body in bodies { collectIDs(body) }
        for body in notesBodies { collectNoteTargets(body) }
        if lang == "und" { detectLanguage(mainBodies) }
        configureDirection()

        var items: [UnitItem] = []
        for body in mainBodies { items += plan(body, depth: 0, force: true) }
        if items.isEmpty {
            warn("The book contains no text")
            items.append(UnitItem(node: XNode(name: "body"), children: [], depth: 0, isFirst: true,
                                  isNotes: false, carried: []))
        }
        for body in notesBodies {
            items.append(UnitItem(node: body, children: body.children, depth: 0, isFirst: true,
                                  isNotes: true, carried: []))
        }
        var chapter = 0, notes = 0
        for index in items.indices {
            if items[index].isNotes {
                notes += 1
                items[index].file = notes == 1 ? "notes.xhtml" : "notes\(notes).xhtml"
            } else {
                chapter += 1
                items[index].file = String(format: "ch%03d.xhtml", chapter)
            }
            for section in items[index].carried {
                if let id = nodeIDs[ObjectIdentifier(section)] { fileOnlyTargets[id] = items[index].file }
            }
        }

        silent = true
        _ = renderAll(items)
        knownIDs = renderedIDs
        silent = false
        let pages = renderAll(items)
        return package(items: items, pages: pages)
    }

    private func renderAll(_ items: [UnitItem]) -> [String] {
        renderedIDs = [:]
        noteBackRefs = [:]
        toc = []
        usedAssets = []
        usedAssetSet = []
        return items.map(render)
    }

    // MARK: - Metadata

    private func readMetadata() {
        let description = root.first("description")
        let info = description?.first("title-info")
        if let bookTitle = info?.first("book-title").map({ collapse($0.text) }), !bookTitle.isEmpty {
            title = bookTitle
        }
        authors = (info?.all("author") ?? []).map(Person.init).filter { !$0.display.isEmpty }
        translators = (info?.all("translator") ?? []).map(Person.init).filter { !$0.display.isEmpty }
        lang = Self.normalizeLanguage(info?.first("lang")?.text)
        if let note = info?.first("annotation"), !collapse(note.text).isEmpty { annotation = note }
        if let href = info?.first("coverpage")?.first("image")?.attr("href") { coverID = Self.stripHash(href) }
        if let seq = info?.first("sequence"), let name = seq.attr("name").map(collapse), !name.isEmpty {
            let number = seq.attr("number").flatMap { $0.wholeMatch(of: #/\d{1,6}(\.\d{1,3})?/#) != nil ? $0 : nil }
            sequence = (name, number)
        }
        let isoDate = #/\d{4}(-\d{2}(-\d{2})?)?/#
        if let dateNode = info?.first("date") {
            let candidate = (dateNode.attr("value") ?? collapse(dateNode.text)).trimmingCharacters(in: .whitespaces)
            if candidate.wholeMatch(of: isoDate) != nil { date = candidate }
        }
        let publishInfo = description?.first("publish-info")
        if let name = publishInfo?.first("publisher").map({ collapse($0.text) }), !name.isEmpty { publisher = name }
        if date == nil, let year = publishInfo?.first("year").map({ collapse($0.text) }),
           year.wholeMatch(of: isoDate) != nil {
            date = year
        }
        if let raw = publishInfo?.first("isbn")?.text {
            let digits = raw.filter { $0.isNumber || $0 == "X" || $0 == "x" }
            if digits.count == 10 || digits.count == 13 { isbn = digits.uppercased() }
        }
        documentID = collapse(description?.first("document-info")?.first("id")?.text ?? "")
    }

    static func normalizeLanguage(_ raw: String?) -> String {
        let value = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "_", with: "-")
        guard value.wholeMatch(of: #/[A-Za-z]{2,3}(-[A-Za-z0-9]{1,8})*/#) != nil else { return "und" }
        var parts = value.split(separator: "-").map(String.init)
        parts[0] = parts[0].lowercased()
        return parts.joined(separator: "-")
    }

    private func detectLanguage(_ bodies: [XNode]) {
        var sample = ""
        for body in bodies {
            body.appendText(to: &sample)
            if sample.count > 4000 { break }
        }
        if let language = NLLanguageRecognizer.dominantLanguage(for: String(sample.prefix(4000))) {
            lang = language.rawValue
            warn("The book does not declare its language; detected “\(lang)”")
        }
    }

    private func configureDirection() {
        let primary = lang.split(separator: "-").first.map(String.init) ?? lang
        isRTL = ["ar", "he", "iw", "fa", "ur", "yi", "ps", "sd", "ug", "dv"].contains(primary)
    }

    // MARK: - Images

    private func loadBinaries() {
        var index = 0
        for binary in root.all("binary") {
            guard let id = binary.attr("id"), !id.isEmpty else { continue }
            guard let data = Data(base64Encoded: binary.text, options: .ignoreUnknownCharacters), !data.isEmpty else {
                warn("Image “\(id)” could not be decoded and was left out")
                continue
            }
            guard let (ext, mediaType) = Self.imageType(data) else {
                warn("Image “\(id)” is not a JPEG, PNG, GIF or WebP file and was left out")
                continue
            }
            index += 1
            let name = String(format: "img%03d", index)
            assets[id] = ImageAsset(path: "images/\(name).\(ext)", mediaType: mediaType, data: data, manifestID: name)
        }
    }

    static func imageType(_ data: Data) -> (String, String)? {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return ("jpg", "image/jpeg") }
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return ("png", "image/png") }
        if bytes.starts(with: Array("GIF87a".utf8)) || bytes.starts(with: Array("GIF89a".utf8)) { return ("gif", "image/gif") }
        if bytes.count == 12, bytes.starts(with: Array("RIFF".utf8)), Array(bytes[8..<12]) == Array("WEBP".utf8) {
            return ("webp", "image/webp")
        }
        return nil
    }

    private func useAsset(_ href: String?) -> ImageAsset? {
        guard let href, !href.isEmpty else { return nil }
        let id = Self.stripHash(href)
        guard let asset = assets[id] else {
            warn("Image “\(id)” is referenced but missing from the book")
            return nil
        }
        if usedAssetSet.insert(id).inserted { usedAssets.append(id) }
        return asset
    }

    private static func stripHash(_ href: String) -> String {
        href.hasPrefix("#") ? String(href.dropFirst()) : href
    }

    // MARK: - Ids

    private func collectIDs(_ node: XNode) {
        if let raw = node.attr("id"), !raw.isEmpty, sourceIDs[raw] == nil {
            let id = uniqueID(Self.sanitizeID(raw))
            sourceIDs[raw] = id
            nodeIDs[ObjectIdentifier(node)] = id
        }
        for case .element(let child) in node.children { collectIDs(child) }
    }

    private func collectNoteTargets(_ node: XNode) {
        if let id = nodeIDs[ObjectIdentifier(node)] { noteTargets.insert(id) }
        for case .element(let child) in node.children { collectNoteTargets(child) }
    }

    /// Makes an XML NCName out of anything FB2 authors put in `id` attributes.
    static func sanitizeID(_ raw: String) -> String {
        var id = ""
        for scalar in raw.unicodeScalars {
            let ok = scalar.isASCII && (scalar.properties.isAlphabetic || ("0"..."9").contains(scalar)
                || scalar == "-" || scalar == "_" || scalar == ".")
            id.unicodeScalars.append(ok ? scalar : "_")
        }
        if let first = id.unicodeScalars.first, first.isASCII && first.properties.isAlphabetic || first == "_" {
            return id
        }
        return "id-" + id
    }

    private func uniqueID(_ base: String) -> String {
        var candidate = base
        var suffix = 2
        while usedIDs.contains(candidate) {
            candidate = "\(base)-\(suffix)"
            suffix += 1
        }
        usedIDs.insert(candidate)
        return candidate
    }

    private func generatedID(for node: XNode, prefix: String) -> String {
        let key = ObjectIdentifier(node)
        if let existing = generatedIDs[key] { return existing }
        var candidate: String
        repeat {
            generatedCounter += 1
            candidate = "\(prefix)-\(generatedCounter)"
        } while usedIDs.contains(candidate)
        usedIDs.insert(candidate)
        generatedIDs[key] = candidate
        return candidate
    }

    private func idAttribute(_ node: XNode) -> String {
        guard let id = nodeIDs[ObjectIdentifier(node)] else { return "" }
        renderedIDs[id] = currentFile
        return " id=\"\(id)\""
    }

    // MARK: - Planning (which content goes into which file)

    private func estimate(_ node: XNode) -> Int {
        let key = ObjectIdentifier(node)
        if let cached = sizeCache[key] { return cached }
        var total = 40
        for child in node.children { total += estimate(child) }
        sizeCache[key] = total
        return total
    }

    private func estimate(_ child: XChild) -> Int {
        switch child {
        case .text(let text): text.utf8.count
        case .element(let element): estimate(element)
        }
    }

    private func makeItem(_ node: XNode, _ children: [XChild], depth: Int, isFirst: Bool) -> UnitItem {
        let item = UnitItem(node: node, children: children, depth: depth, isFirst: isFirst, isNotes: false, carried: carry)
        carry = []
        return item
    }

    private static func isMeaningful(_ children: [XChild]) -> Bool {
        children.contains { child in
            switch child {
            case .element: true
            case .text(let text): !isBlank(text)
            }
        }
    }

    /// Top-level sections always get their own file; anything larger than the threshold is
    /// split at sub-section boundaries, or failing that at paragraph boundaries.
    private func plan(_ node: XNode, depth: Int, force: Bool) -> [UnitItem] {
        let hasSubsections = node.first("section") != nil
        if !force && estimate(node) <= Self.splitThreshold {
            return [makeItem(node, node.children, depth: depth, isFirst: true)]
        }
        if hasSubsections {
            var items: [UnitItem] = []
            var run: [XChild] = []
            var headDone = false
            func flush() {
                if Self.isMeaningful(run) {
                    items.append(makeItem(node, run, depth: depth, isFirst: !headDone))
                } else if !headDone {
                    carry.append(node)
                }
                headDone = true
                run = []
            }
            for child in node.children {
                if case .element(let element) = child, element.name == "section" {
                    flush()
                    items += plan(element, depth: depth + 1, force: false)
                } else {
                    run.append(child)
                }
            }
            if Self.isMeaningful(run) { flush() }
            return items
        }
        if estimate(node) <= Self.splitThreshold || node.elements.count <= 1 {
            return [makeItem(node, node.children, depth: depth, isFirst: true)]
        }
        var items: [UnitItem] = []
        var chunk: [XChild] = []
        var size = 0
        for child in node.children {
            let childSize = estimate(child)
            if size + childSize > Self.splitThreshold && Self.isMeaningful(chunk) {
                items.append(makeItem(node, chunk, depth: depth, isFirst: items.isEmpty))
                chunk = []
                size = 0
            }
            chunk.append(child)
            size += childSize
        }
        if Self.isMeaningful(chunk) || items.isEmpty {
            items.append(makeItem(node, chunk, depth: depth, isFirst: items.isEmpty))
        }
        return items
    }

    // MARK: - Rendering

    private func render(_ item: UnitItem) -> String {
        currentFile = item.file
        let body: String
        if item.isNotes {
            body = renderNotesBody(item.node)
        } else if item.depth == 0 {
            body = renderBlocks(item.children, depth: 0)
        } else {
            body = renderSection(item.node, children: item.children, depth: item.depth, isFirst: item.isFirst)
        }
        return xhtml(body: body)
    }

    private func renderSection(_ node: XNode, children: [XChild], depth: Int, isFirst: Bool) -> String {
        guard isFirst else {
            return "<section class=\"continued\">\n" + renderBlocks(children, depth: depth) + "</section>\n"
        }
        let anchor = nodeIDs[ObjectIdentifier(node)] ?? generatedID(for: node, prefix: "sec")
        renderedIDs[anchor] = currentFile
        var label = node.first("title").map(titleText) ?? ""
        if label.isEmpty && depth == 1 { label = snippet(node) }
        if !label.isEmpty { toc.append(TOCEntry(depth: depth, label: label, href: "\(currentFile)#\(anchor)")) }
        return "<section id=\"\(anchor)\">\n" + renderBlocks(children, depth: depth) + "</section>\n"
    }

    private func renderBlocks(_ children: [XChild], depth: Int, inPoem: Bool = false) -> String {
        var out = ""
        for child in children {
            switch child {
            case .text(let text):
                if !isBlank(text) { out += "<p>\(escape(text))</p>\n" }
            case .element(let element):
                out += renderBlock(element, depth: depth, inPoem: inPoem)
            }
        }
        return out
    }

    private static let blockNames: Set<String> = [
        "section", "title", "subtitle", "p", "v", "text-author", "date", "empty-line", "epigraph", "cite",
        "annotation", "poem", "stanza", "image", "table",
    ]

    private func renderBlock(_ node: XNode, depth: Int, inPoem: Bool) -> String {
        // Sections place their own anchor; titles never carry one.
        let id = node.name == "section" || node.name == "title" ? "" : idAttribute(node)
        switch node.name {
        case "section":
            return renderSection(node, children: node.children, depth: depth + 1, isFirst: true)
        case "title":
            return renderTitle(node, depth: depth, inPoem: inPoem)
        case "subtitle":
            return "<p class=\"subtitle\"\(id)>\(renderInline(node.children))</p>\n"
        case "p":
            return "<p\(id)>\(renderInline(node.children))</p>\n"
        case "v":
            return "<p class=\"v\"\(id)>\(renderInline(node.children))</p>\n"
        case "text-author":
            return "<p class=\"text-author\"\(id)>\(renderInline(node.children))</p>\n"
        case "date":
            return "<p class=\"date\"\(id)>\(renderInline(node.children))</p>\n"
        case "empty-line":
            return "<p class=\"empty\"\(id)>&#160;</p>\n"
        case "epigraph":
            return "<blockquote class=\"epigraph\"\(id)>\n\(renderBlocks(node.children, depth: depth))</blockquote>\n"
        case "cite":
            return "<blockquote class=\"cite\"\(id)>\n\(renderBlocks(node.children, depth: depth))</blockquote>\n"
        case "annotation":
            return "<div class=\"annotation\"\(id)>\n\(renderBlocks(node.children, depth: depth))</div>\n"
        case "poem":
            return "<div class=\"poem\"\(id)>\n\(renderBlocks(node.children, depth: depth, inPoem: true))</div>\n"
        case "stanza":
            return "<div class=\"stanza\"\(id)>\n\(renderBlocks(node.children, depth: depth, inPoem: true))</div>\n"
        case "image":
            guard let asset = useAsset(node.attr("href")) else { return id.isEmpty ? "" : "<div\(id)></div>\n" }
            return "<div class=\"image\"\(id)><img src=\"\(asset.path)\" alt=\"\(escapeAttribute(node.attr("alt") ?? ""))\"/></div>\n"
        case "table":
            return renderTable(node, id: id)
        default:
            warn("Unsupported element <\(node.name)>: its text was kept, its formatting was not")
            if node.elements.contains(where: { Self.blockNames.contains($0.name) }) {
                return "<div\(id)>\n\(renderBlocks(node.children, depth: depth, inPoem: inPoem))</div>\n"
            }
            return "<p\(id)>\(renderInline(node.children))</p>\n"
        }
    }

    private func titleLines(_ title: XNode) -> [String] {
        var lines: [String] = []
        for child in title.children {
            switch child {
            case .text(let text) where !isBlank(text): lines.append(escape(text))
            case .element(let element) where element.name != "empty-line":
                let line = renderInline(element.children)
                if !line.isEmpty { lines.append(line) }
            default: break
            }
        }
        return lines
    }

    private func renderTitle(_ node: XNode, depth: Int, inPoem: Bool) -> String {
        let lines = titleLines(node)
        guard !lines.isEmpty else { return "" }
        if inPoem {
            return "<div class=\"poem-title\">\n" + lines.map { "<p>\($0)</p>\n" }.joined() + "</div>\n"
        }
        let level = min(depth + 1, 6)
        let cls = depth == 0 ? " class=\"book-title\"" : ""
        return "<h\(level)\(cls)>\(lines.joined(separator: "<br/>"))</h\(level)>\n"
    }

    /// Plain-text heading for the table of contents: lines joined with ". " unless a line
    /// already ends with punctuation.
    private func titleText(_ title: XNode) -> String {
        var result = ""
        for case .element(let line) in title.children where line.name != "empty-line" {
            let text = collapse(line.text)
            guard !text.isEmpty else { continue }
            if !result.isEmpty {
                result += (result.last.map { ".!?:;…".contains($0) } ?? false) ? " " : ". "
            }
            result += text
        }
        return result.isEmpty ? collapse(title.text) : result
    }

    private func snippet(_ node: XNode) -> String {
        let text = collapse(node.text)
        guard text.count > 40 else { return text }
        return String(text.prefix(40)).trimmingCharacters(in: .whitespaces) + "…"
    }

    private func renderTable(_ node: XNode, id: String) -> String {
        var out = "<table\(id)><tbody>\n"
        for row in node.all("tr") {
            out += "<tr>"
            for cell in row.elements where cell.name == "td" || cell.name == "th" {
                var attributes = ""
                for name in ["colspan", "rowspan"] {
                    if let value = cell.attr(name), let number = Int(value), number > 1 {
                        attributes += " \(name)=\"\(number)\""
                    }
                }
                out += "<\(cell.name)\(attributes)>\(renderInline(cell.children))</\(cell.name)>"
            }
            out += "</tr>\n"
        }
        return out + "</tbody></table>\n"
    }

    private func renderInline(_ children: [XChild]) -> String {
        var out = ""
        for child in children {
            switch child {
            case .text(let text): out += escape(text)
            case .element(let element): out += renderInlineElement(element)
            }
        }
        return out
    }

    private func renderInlineElement(_ node: XNode) -> String {
        switch node.name {
        case "emphasis": return "<em>\(renderInline(node.children))</em>"
        case "strong": return "<strong>\(renderInline(node.children))</strong>"
        case "strikethrough": return "<s>\(renderInline(node.children))</s>"
        case "sub", "sup", "code": return "<\(node.name)>\(renderInline(node.children))</\(node.name)>"
        case "style": return renderInline(node.children)
        case "a": return renderLink(node)
        case "image":
            guard let asset = useAsset(node.attr("href")) else { return "" }
            return "<img class=\"inline\" src=\"\(asset.path)\" alt=\"\(escapeAttribute(node.attr("alt") ?? ""))\"/>"
        default:
            warn("Unsupported element <\(node.name)> inside text: its text was kept, its formatting was not")
            return renderInline(node.children)
        }
    }

    private func renderLink(_ node: XNode) -> String {
        guard !insideLink else { return renderInline(node.children) }
        insideLink = true
        let inner = renderInline(node.children)
        insideLink = false
        let href = node.attr("href") ?? ""

        if href.hasPrefix("#") {
            let raw = String(href.dropFirst())
            guard let id = sourceIDs[raw] else {
                warn("Link to “#\(raw)” points to nothing in the book and was removed")
                return inner
            }
            let target: String
            if let file = knownIDs[id] {
                target = "\(file)#\(id)"
            } else if let file = fileOnlyTargets[id] {
                target = file
            } else {
                warn("Link to “#\(raw)” points to text that is not in the book and was removed")
                return inner
            }
            if noteTargets.contains(id) || node.attr("type") == "note" {
                let refID = generatedID(for: node, prefix: "nref")
                renderedIDs[refID] = currentFile
                if noteBackRefs[id] == nil { noteBackRefs[id] = "\(currentFile)#\(refID)" }
                return "<a epub:type=\"noteref\" class=\"noteref\" id=\"\(refID)\" href=\"\(escapeAttribute(target))\">\(inner)</a>"
            }
            return "<a href=\"\(escapeAttribute(target))\">\(inner)</a>"
        }

        let lower = href.lowercased()
        if ["http://", "https://", "mailto:", "ftp://"].contains(where: { lower.hasPrefix($0) }),
           URL(string: href) != nil {
            return "<a href=\"\(escapeAttribute(href))\">\(inner)</a>"
        }
        return inner
    }

    private func renderNotesBody(_ body: XNode) -> String {
        var out = ""
        for child in body.children {
            guard case .element(let element) = child else { continue }
            switch element.name {
            case "title":
                let lines = titleLines(element)
                if !lines.isEmpty { out += "<h1 class=\"notes-title\">\(lines.joined(separator: "<br/>"))</h1>\n" }
            case "section":
                out += renderNoteSection(element)
            default:
                out += renderBlock(element, depth: 1, inPoem: false)
            }
        }
        let label = body.first("title").map(titleText).flatMap { $0.isEmpty ? nil : $0 }
            ?? (body.attr("name") == "comments" ? "Comments" : "Notes")
        toc.append(TOCEntry(depth: 1, label: label, href: currentFile))
        return out
    }

    /// A note becomes an `<aside epub:type="footnote">` (shown as a pop-up in Apple Books),
    /// with its title linking back to the first place that references it.
    private func renderNoteSection(_ section: XNode) -> String {
        guard let id = nodeIDs[ObjectIdentifier(section)] else {
            var out = "<section>\n"
            for case .element(let element) in section.children {
                switch element.name {
                case "title": out += renderTitle(element, depth: 1, inPoem: false)
                case "section": out += renderNoteSection(element)
                default: out += renderBlock(element, depth: 1, inPoem: false)
                }
            }
            return out + "</section>\n"
        }
        renderedIDs[id] = currentFile
        var out = "<aside epub:type=\"footnote\" class=\"note\" id=\"\(id)\">\n"
        for child in section.children {
            switch child {
            case .text(let text):
                if !isBlank(text) { out += "<p>\(escape(text))</p>\n" }
            case .element(let element):
                switch element.name {
                case "title":
                    let label = escape(titleText(element))
                    if let back = noteBackRefs[id] {
                        out += "<p class=\"note-title\"><a href=\"\(escapeAttribute(back))\">\(label)</a></p>\n"
                    } else if !label.isEmpty {
                        out += "<p class=\"note-title\">\(label)</p>\n"
                    }
                case "section":
                    out += renderNoteSection(element)
                default:
                    out += renderBlock(element, depth: 1, inPoem: false)
                }
            }
        }
        return out + "</aside>\n"
    }

    // MARK: - Packaging

    private var htmlAttributes: String {
        "xml:lang=\"\(lang)\" lang=\"\(lang)\"" + (isRTL ? " dir=\"rtl\"" : "")
    }

    private func xhtml(body: String, bodyClass: String? = nil) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" \(htmlAttributes)>
        <head>
        <meta charset="UTF-8"/>
        <title>\(escape(title))</title>
        <link rel="stylesheet" type="text/css" href="style.css"/>
        </head>
        <body\(bodyClass.map { " class=\"\($0)\"" } ?? "")>
        \(body)</body>
        </html>

        """
    }

    private func package(items: [UnitItem], pages: [String]) -> Data {
        var manifest: [(id: String, href: String, type: String, properties: String?)] = []
        var spine: [String] = []
        var files: [(path: String, data: Data)] = []

        func addPage(id: String, file: String, content: String) {
            manifest.append((id, file, "application/xhtml+xml", nil))
            spine.append(id)
            files.append((file, Data(content.utf8)))
        }

        if let asset = useAsset(coverID) {
            currentFile = "cover.xhtml"
            addPage(id: "cover-page", file: "cover.xhtml", content: xhtml(
                body: "<div class=\"cover\"><img src=\"\(asset.path)\" alt=\"Cover\"/></div>\n", bodyClass: "cover"))
        }
        if let annotation {
            currentFile = "annotation.xhtml"
            addPage(id: "annotation", file: "annotation.xhtml", content: xhtml(
                body: "<section class=\"annotation\">\n\(renderBlocks(annotation.children, depth: 1))</section>\n"))
        }
        for (item, page) in zip(items, pages) {
            addPage(id: String(item.file.dropLast(6)), file: item.file, content: page)
        }

        let identifier = bookIdentifier()
        var tocTree = Self.buildTree(toc)
        if tocTree.isEmpty, let first = items.first {
            tocTree = [TOCNode(label: title, href: first.file)]
        }

        manifest.append(("nav", "nav.xhtml", "application/xhtml+xml", "nav"))
        files.append(("nav.xhtml", Data(navDocument(tocTree).utf8)))
        manifest.append(("ncx", "toc.ncx", "application/x-dtbncx+xml", nil))
        files.append(("toc.ncx", Data(ncxDocument(tocTree, identifier: identifier).utf8)))
        manifest.append(("css", "style.css", "text/css", nil))
        files.append(("style.css", Data(Self.stylesheet.utf8)))
        for id in usedAssets {
            guard let asset = assets[id] else { continue }
            manifest.append((asset.manifestID, asset.path, asset.mediaType, id == coverID ? "cover-image" : nil))
            files.append((asset.path, asset.data))
        }

        let opf = packageDocument(identifier: identifier, manifest: manifest, spine: spine)
        var zip = ZipWriter(modified: modified)
        zip.add(path: "mimetype", data: Data("application/epub+zip".utf8), compress: false)
        zip.add(path: "META-INF/container.xml", data: Data(Self.container.utf8))
        zip.add(path: "OEBPS/content.opf", data: Data(opf.utf8))
        for file in files {
            let isImage = file.path.hasPrefix("images/")
            zip.add(path: "OEBPS/" + file.path, data: file.data, compress: !isImage)
        }
        return zip.finish()
    }

    private func bookIdentifier() -> String {
        var raw = documentID
        for prefix in ["urn:uuid:", "{"] where raw.lowercased().hasPrefix(prefix) { raw = String(raw.dropFirst(prefix.count)) }
        if raw.hasSuffix("}") { raw = String(raw.dropLast()) }
        if let uuid = UUID(uuidString: raw) { return "urn:uuid:" + uuid.uuidString.lowercased() }
        let seed = documentID.isEmpty ? title + "|" + authors.map(\.display).joined(separator: "|") : documentID
        return "urn:uuid:" + Self.uuidV5(seed)
    }

    /// Name-based UUID (RFC 4122 v5, URL namespace), so re-converting a book keeps its identity.
    static func uuidV5(_ name: String) -> String {
        var bytes: [UInt8] = [0x6B, 0xA7, 0xB8, 0x11, 0x9D, 0xAD, 0x11, 0xD1, 0x80, 0xB4, 0x00, 0xC0, 0x4F, 0xD4, 0x30, 0xC8]
        bytes += Array(name.utf8)
        var hash = Array(Insecure.SHA1.hash(data: bytes).prefix(16))
        hash[6] = (hash[6] & 0x0F) | 0x50
        hash[8] = (hash[8] & 0x3F) | 0x80
        let hex = hash.map { String(format: "%02x", $0) }.joined()
        let chars = Array(hex)
        return [0..<8, 8..<12, 12..<16, 16..<20, 20..<32].map { String(chars[$0]) }.joined(separator: "-")
    }

    private func packageDocument(identifier: String, manifest: [(id: String, href: String, type: String, properties: String?)],
                                 spine: [String]) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        var meta = ""
        meta += "<dc:identifier id=\"bookid\">\(escape(identifier))</dc:identifier>\n"
        if let isbn { meta += "<dc:identifier id=\"isbn\">urn:isbn:\(isbn)</dc:identifier>\n" }
        meta += "<dc:title id=\"title\">\(escape(title))</dc:title>\n"
        meta += "<dc:language>\(lang)</dc:language>\n"
        for (index, author) in authors.enumerated() {
            let id = "creator\(index + 1)"
            meta += "<dc:creator id=\"\(id)\">\(escape(author.display))</dc:creator>\n"
            meta += "<meta refines=\"#\(id)\" property=\"role\" scheme=\"marc:relators\">aut</meta>\n"
            meta += "<meta refines=\"#\(id)\" property=\"file-as\">\(escape(author.fileAs))</meta>\n"
        }
        for (index, translator) in translators.enumerated() {
            let id = "translator\(index + 1)"
            meta += "<dc:contributor id=\"\(id)\">\(escape(translator.display))</dc:contributor>\n"
            meta += "<meta refines=\"#\(id)\" property=\"role\" scheme=\"marc:relators\">trl</meta>\n"
        }
        if let annotation {
            meta += "<dc:description>\(escape(collapse(annotation.elements.map { $0.text }.joined(separator: " "))))</dc:description>\n"
        }
        if let publisher { meta += "<dc:publisher>\(escape(publisher))</dc:publisher>\n" }
        if let date { meta += "<dc:date>\(date)</dc:date>\n" }
        if let sequence {
            meta += "<meta property=\"belongs-to-collection\" id=\"series\">\(escape(sequence.name))</meta>\n"
            meta += "<meta refines=\"#series\" property=\"collection-type\">series</meta>\n"
            if let number = sequence.number {
                meta += "<meta refines=\"#series\" property=\"group-position\">\(number)</meta>\n"
            }
        }
        meta += "<meta property=\"dcterms:modified\">\(formatter.string(from: modified))</meta>\n"
        if let coverID, let asset = assets[coverID], usedAssetSet.contains(coverID) {
            meta += "<meta name=\"cover\" content=\"\(asset.manifestID)\"/>\n"
        }

        let items = manifest.map { item in
            "<item id=\"\(item.id)\" href=\"\(escapeAttribute(item.href))\" media-type=\"\(item.type)\""
                + (item.properties.map { " properties=\"\($0)\"" } ?? "") + "/>"
        }.joined(separator: "\n")
        let itemrefs = spine.map { "<itemref idref=\"\($0)\"/>" }.joined(separator: "\n")
        let direction = isRTL ? " page-progression-direction=\"rtl\"" : ""
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid" xml:lang="\(lang)"\(isRTL ? " dir=\"rtl\"" : "")>
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        \(meta)</metadata>
        <manifest>
        \(items)
        </manifest>
        <spine toc="ncx"\(direction)>
        \(itemrefs)
        </spine>
        </package>

        """
    }

    final class TOCNode {
        let label: String
        let href: String
        var children: [TOCNode] = []
        init(label: String, href: String) { self.label = label; self.href = href }
    }

    static func buildTree(_ entries: [TOCEntry]) -> [TOCNode] {
        var roots: [TOCNode] = []
        var stack: [(depth: Int, node: TOCNode)] = []
        for entry in entries {
            let node = TOCNode(label: entry.label, href: entry.href)
            while let last = stack.last, last.depth >= entry.depth { stack.removeLast() }
            if let parent = stack.last { parent.node.children.append(node) } else { roots.append(node) }
            stack.append((entry.depth, node))
        }
        return roots
    }

    private func navDocument(_ tree: [TOCNode]) -> String {
        func list(_ nodes: [TOCNode]) -> String {
            "<ol>\n" + nodes.map { node in
                "<li><a href=\"\(escapeAttribute(node.href))\">\(escape(node.label))</a>"
                    + (node.children.isEmpty ? "" : "\n" + list(node.children)) + "</li>\n"
            }.joined() + "</ol>\n"
        }
        return xhtml(body: "<nav epub:type=\"toc\" id=\"toc\">\n<h1>Contents</h1>\n\(list(tree))</nav>\n")
    }

    private func ncxDocument(_ tree: [TOCNode], identifier: String) -> String {
        var order = 0
        func depth(_ nodes: [TOCNode]) -> Int { nodes.map { 1 + depth($0.children) }.max() ?? 0 }
        func points(_ nodes: [TOCNode]) -> String {
            nodes.map { node in
                order += 1
                let current = order
                return "<navPoint id=\"np\(current)\" playOrder=\"\(current)\"><navLabel><text>\(escape(node.label))</text></navLabel>"
                    + "<content src=\"\(escapeAttribute(node.href))\"/>\n" + points(node.children) + "</navPoint>\n"
            }.joined()
        }
        let navMap = points(tree)
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1" xml:lang="\(lang)">
        <head>
        <meta name="dtb:uid" content="\(escapeAttribute(identifier))"/>
        <meta name="dtb:depth" content="\(max(1, depth(tree)))"/>
        <meta name="dtb:totalPageCount" content="0"/>
        <meta name="dtb:maxPageNumber" content="0"/>
        </head>
        <docTitle><text>\(escape(title))</text></docTitle>
        <navMap>
        \(navMap)</navMap>
        </ncx>

        """
    }

    static let container = """
    <?xml version="1.0" encoding="UTF-8"?>
    <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
    <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
    </rootfiles>
    </container>

    """

    /// Generic font families only: reading apps pick their own fonts, which cover Cyrillic,
    /// Greek, CJK, Hebrew, Arabic, … as long as the text is UTF-8 and language-tagged.
    static let stylesheet = """
    body { margin: 0 2%; font-family: serif; line-height: 1.4; }
    h1, h2, h3, h4, h5, h6 { font-family: sans-serif; text-align: center; margin: 1.2em 0 0.8em; page-break-after: avoid; break-after: avoid; }
    h1.book-title { margin-top: 2em; }
    p { margin: 0; text-indent: 1.5em; text-align: justify; hyphens: auto; }
    p.empty { text-indent: 0; }
    p.subtitle { text-indent: 0; text-align: center; font-weight: bold; margin: 1em 0; }
    p.text-author { text-indent: 0; text-align: right; font-style: italic; }
    p.date { text-indent: 0; text-align: right; font-size: 0.9em; }
    blockquote { margin: 1em 5%; }
    blockquote.epigraph { margin: 1em 0 1em 30%; font-style: italic; }
    blockquote.epigraph p { text-indent: 0; }
    div.poem { margin: 1em 0 1em 10%; }
    div.poem-title p { text-indent: 0; font-weight: bold; margin-bottom: 0.5em; }
    div.stanza { margin: 0 0 1em 0; }
    p.v { text-indent: 0; text-align: left; }
    div.image, div.cover { text-align: center; text-indent: 0; margin: 1em 0; }
    div.image img { max-width: 100%; }
    div.cover img { max-width: 100%; max-height: 100%; }
    img.inline { vertical-align: middle; max-height: 1.2em; }
    a.noteref { vertical-align: super; font-size: 0.75em; line-height: 0; text-decoration: none; }
    aside.note { margin: 0 0 1em 0; }
    p.note-title { text-indent: 0; font-weight: bold; }
    table { border-collapse: collapse; margin: 1em auto; }
    td, th { border: 1px solid #888; padding: 0.2em 0.4em; text-indent: 0; }
    section.annotation p { text-indent: 0; margin-bottom: 0.5em; }

    """
}

// MARK: - Text helpers

func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }

func collapse(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

func escape(_ text: String) -> String {
    var out = ""
    out.reserveCapacity(text.utf8.count)
    for scalar in text.unicodeScalars {
        switch scalar {
        case "&": out += "&amp;"
        case "<": out += "&lt;"
        case ">": out += "&gt;"
        default: out.unicodeScalars.append(scalar)
        }
    }
    return out
}

func escapeAttribute(_ text: String) -> String {
    escape(text).replacingOccurrences(of: "\"", with: "&quot;")
}
