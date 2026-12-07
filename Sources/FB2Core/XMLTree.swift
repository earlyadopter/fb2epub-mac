import Foundation

/// Minimal DOM built from `XMLParser` events.
///
/// Element and attribute names are stored without namespace prefixes: FB2 files in the
/// wild use `l:href`, `xlink:href`, … interchangeably, so only the local name matters.
final class XNode {
    let name: String
    let attributes: [String: String]
    var children: [XChild] = []

    init(name: String, attributes: [String: String] = [:]) {
        self.name = name
        self.attributes = attributes
    }

    func attr(_ name: String) -> String? { attributes[name] }

    var elements: [XNode] {
        children.compactMap { child in
            guard case .element(let element) = child else { return nil }
            return element
        }
    }

    func first(_ name: String) -> XNode? {
        for case .element(let element) in children where element.name == name { return element }
        return nil
    }

    func all(_ name: String) -> [XNode] { elements.filter { $0.name == name } }

    /// Concatenated text content of the whole subtree.
    var text: String {
        var out = ""
        appendText(to: &out)
        return out
    }

    func appendText(to out: inout String) {
        for child in children {
            switch child {
            case .text(let text): out += text
            case .element(let element): element.appendText(to: &out)
            }
        }
    }
}

enum XChild {
    case element(XNode)
    case text(String)
}

struct XMLFailure: Error {
    let message: String
    let line: Int
    let column: Int
}

enum XMLTree {
    /// Hard cap on element nesting so a hostile file cannot exhaust the stack while rendering.
    static let maxDepth = 256

    static func parse(_ data: Data) -> Result<XNode, XMLFailure> {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        // Never fetch external entities or DTDs (XXE).
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        let builder = TreeBuilder()
        parser.delegate = builder
        let ok = parser.parse()
        if builder.tooDeep {
            return .failure(XMLFailure(message: "elements are nested more than \(maxDepth) levels deep",
                                       line: builder.tooDeepLine, column: 0))
        }
        guard ok, let root = builder.root else {
            return .failure(builder.failure ?? XMLFailure(message: "unreadable XML",
                                                          line: parser.lineNumber, column: parser.columnNumber))
        }
        return .success(root)
    }

    static func describe(_ error: Error) -> String {
        let code = (error as NSError).code
        switch XMLParser.ErrorCode(rawValue: code) {
        case .prematureDocumentEndError?: return "the file ends unexpectedly (truncated?)"
        case .undeclaredEntityError?, .entityRefAtEOFError?, .entityReferenceMissingSemiError?,
             .entityReferenceWithoutNameError?, .parsedEntityRefNoNameError?:
            return "bad or unknown entity (&…;)"
        case .tagNameMismatchError?: return "opening and closing tags do not match"
        case .notWellBalancedError?: return "tags are not properly nested"
        case .invalidCharacterError?: return "invalid character"
        case .lessThanSymbolInAttributeError?: return "'<' inside an attribute value"
        case .documentStartError?, .emptyDocumentError?: return "no XML content"
        default: return "XML error \(code)"
        }
    }
}

private final class TreeBuilder: NSObject, XMLParserDelegate {
    var root: XNode?
    var failure: XMLFailure?
    var tooDeep = false
    var tooDeepLine = 0
    private var stack: [XNode] = []
    private var pendingText = ""

    private func flushText() {
        guard !pendingText.isEmpty else { return }
        stack.last?.children.append(.text(pendingText))
        pendingText = ""
    }

    private static func localName(_ name: String) -> String {
        guard let colon = name.lastIndex(of: ":") else { return name }
        return String(name[name.index(after: colon)...])
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        flushText()
        if stack.count >= XMLTree.maxDepth {
            tooDeep = true
            tooDeepLine = parser.lineNumber
            parser.abortParsing()
            return
        }
        var attributes: [String: String] = [:]
        for (key, value) in attributeDict where key != "xmlns" && !key.hasPrefix("xmlns:") {
            attributes[Self.localName(key)] = value
        }
        let node = XNode(name: Self.localName(elementName), attributes: attributes)
        if let parent = stack.last {
            parent.children.append(.element(node))
        } else if root == nil {
            root = node
        }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        flushText()
        if !stack.isEmpty { stack.removeLast() }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        pendingText += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        pendingText += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        if failure == nil {
            failure = XMLFailure(message: XMLTree.describe(parseError),
                                 line: parser.lineNumber, column: parser.columnNumber)
        }
    }
}
