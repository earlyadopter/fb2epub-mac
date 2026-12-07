import FB2Core
import Foundation

let usage = """
usage: fb2epub [-o output.epub] book.fb2 [more.fb2 …]

Converts FB2 books (.fb2, .fb2.zip) to EPUB. Each book.epub is written next to its
source, replacing an existing file of that name. -o is allowed with a single input only.

"""

var arguments = Array(CommandLine.arguments.dropFirst())
var output: URL?

if arguments.isEmpty || arguments.contains("-h") || arguments.contains("--help") {
    FileHandle.standardError.write(Data(usage.utf8))
    exit(arguments.isEmpty ? 64 : 0)
}
if let flag = arguments.firstIndex(of: "-o") {
    guard flag + 1 < arguments.count else {
        FileHandle.standardError.write(Data(usage.utf8))
        exit(64)
    }
    output = URL(fileURLWithPath: arguments[flag + 1])
    arguments.removeSubrange(flag...(flag + 1))
}
if output != nil && arguments.count != 1 {
    FileHandle.standardError.write(Data("fb2epub: -o needs exactly one input file\n".utf8))
    exit(64)
}

var failures = 0
for path in arguments {
    do {
        let result = try FB2Converter.convert(input: URL(fileURLWithPath: path), output: output)
        print("✓ \(path) → \(result.output.path(percentEncoded: false))")
        for warning in result.warnings { print("  ⚠ \(warning)") }
    } catch {
        failures += 1
        FileHandle.standardError.write(Data("✗ \(path): \(error.localizedDescription)\n".utf8))
    }
}
exit(failures == 0 ? 0 : 1)
