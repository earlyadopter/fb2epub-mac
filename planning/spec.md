# FB2 → EPUB for Mac — Specification

Status: v1 implemented (2026-12-03). Decisions: replace existing EPUBs; personal use now, open-source-ready later; English UI.

## 1. Problem

A converter app from 2016 no longer launches on macOS 27. It is [Fb2Epub for Mac](https://fb2epub.macupdate.com/) 1.10, listed as Intel 64-bit and last updated in June 2016. The installed copy is x86_64 only, so it needs Rosetta 2, which Apple is phasing out after macOS 27 (this matches the "macOS 28 won't open it" warning). Why it already fails to open on 27 is **unverified**: Rosetta is installed and works on this Mac, and the app's signature verifies. Its job is still needed: turn `.fb2` e-books into `.epub` so they open in Apple Books and other readers. FB2 is common for Russian-language books.

## 2. Goals / non-goals

**Goals**
- A native Apple Silicon app that runs on macOS 27 and is built to keep working on macOS 28 and later: no Rosetta, no deprecated APIs, and no third-party runtime.
- A small window where you drop one or more `.fb2` files and get `.epub` files **with the same base name in the same folder**.
- Full Unicode support: Cyrillic (Russian, Ukrainian, Belarusian…), Latin with diacritics, Greek, CJK, Hebrew and Arabic text survive the conversion without loss.
- Output passes `epubcheck` with no errors and opens in Apple Books.

**Non-goals (v1)**
- EPUB → FB2, MOBI/AZW, or PDF output.
- Editing metadata or covers.
- App Store distribution.
- Intel Macs. macOS 27 runs on Apple Silicon only.

## 3. User experience

### Window
- One small window of about 360×240 pt, which can be resized. It shows a dashed drop zone with the text "Drop .fb2 files here" and a secondary "Choose Files…" button that opens `NSOpenPanel` with multiple selection.
- It follows the system light/dark appearance. The UI is in English (Russian localization is optional; see Direction questions).

### Input methods (all go through the same pipeline)
1. Drag files onto the window.
2. Drag files onto the Dock icon.
3. Finder → Open With → FB2 to EPUB. The app declares that it can *open* `.fb2` but does not claim to be the default handler.
4. Choose Files… button.

Folders that are dropped are searched **recursively, including all subfolders**, for `.fb2` / `.fb2.zip` files. Each EPUB is written next to its source, so the folder structure is kept. Plain `.zip` files inside folders are ignored (a folder tree can hold many unrelated archives), as are hidden files and package contents such as `.app` bundles. A `.zip` dropped directly is still accepted.

### Accepted inputs
- `*.fb2`: plain XML.
- `*.fb2.zip` and `*.zip` that contain exactly one `.fb2`, which is common in Russian online libraries. Output name: `Book.fb2.zip` → `Book.epub`.
- Anything else is listed as "skipped: not an FB2 file" and causes no error dialog.

### Output
- `/path/to/Book Title.fb2` → `/path/to/Book Title.epub`.
- The file name is kept byte-for-byte, including Cyrillic letters, spaces and Unicode normalization.
- The file is written to a temp file in the same folder and then moved atomically into place, so a failed conversion never leaves a half-written `.epub`.
- If `Book.epub` already exists, it is **replaced** (decided 2026-12-03).

### Progress and results
- Files are converted in the background without freezing the UI, a few at a time in parallel, up to the number of CPU cores.
- Each file gets one row in a results list under the drop zone: ✓ converted / ⚠ converted with warnings / ✗ failed, plus a one-line reason. Clicking a row reveals the `.epub` in Finder.
- No modal error dialogs during a batch.
- When a batch finishes, the app does nothing extra, unless the batch took more than 5 seconds and the app is in the background. In that case the Dock icon bounces once. This needs no notification permission prompt.

## 4. Conversion requirements

### 4.1 Parsing and encoding (the Russian-text requirement)
- FB2 is XML. Encoding detection follows the XML spec in this order: byte-order mark (BOM) → the `encoding=` attribute in the XML declaration → UTF-8.
- These encodings must be supported: **UTF-8, UTF-16 LE/BE, windows-1251, KOI8-R, CP866, ISO-8859-5, windows-1252**. Many older Russian FB2 files are windows-1251.
- Decoding approach: decode to a Swift `String` with an explicit encoding (`CFStringConvertEncodingToNSStringEncoding` for these code pages), remove or rewrite the encoding declaration, then parse UTF-8 bytes with `XMLParser`. The parser's own encoding support is not relied on.
- If a file declares an encoding wrongly, the app uses the right one and shows "⚠ encoding guessed". Example: it says windows-1251 but the bytes are valid multi-byte UTF-8, or it says UTF-8 but the bytes are not UTF-8. A file that is *mostly* valid UTF-8, such as a truncated download or one damaged byte, stays UTF-8: bad bytes become U+FFFD and the file gets a ⚠. Only text that clearly is not UTF-8 is read as windows-1251.
- If `<lang>` is missing or invalid, the language is detected from the text with Apple's NaturalLanguage framework (⚠ shown).
- Malformed XML: a common, recoverable error such as an unescaped `&` gets one retry after a lenient fix. If that fails, the file is ✗ with the parser's line and column number.
- Everything is written as **UTF-8**. Every XHTML file declares `xml:lang` / `lang` from `<title-info><lang>`, and the OPF declares `dc:language`. This lets readers pick correct fonts, hyphenation and text direction.

### 4.2 Fonts
- **No fonts are embedded by default.** Reading apps render Cyrillic and other scripts with system fonts as long as the text is valid UTF-8 and has a language tag. Embedding fonts makes files bigger and raises licensing issues.
- The CSS uses generic families only (`serif`, with `sans-serif` for headings), so the reader's font choice applies.
- Right-to-left languages (`he`, `ar`, `fa`, `ur`) set `dir="rtl"` on `<html>` and `page-progression-direction="rtl"` in the spine.

### 4.3 FB2 → EPUB mapping

| FB2 | EPUB 3 |
|---|---|
| `description/title-info/book-title` | `dc:title` |
| `author` (first/middle/last/nickname) | `dc:creator` (display "First Last"), `file-as` "Last, First" |
| `lang` | `dc:language`, `xml:lang` |
| `sequence name/number` | `belongs-to-collection` + `group-position` |
| `annotation` | `dc:description` (plain text) + an "Annotation" page after the cover |
| `date`, `publish-info/*`, `isbn` | `dc:date`, `dc:publisher`, `dc:identifier` (ISBN) |
| `document-info/id` | `dc:identifier` (`urn:uuid:` if it is a UUID; otherwise a UUIDv5 built from it) |
| `coverpage/image` | cover image (`properties="cover-image"`) + `cover.xhtml` as the first spine item |
| `body` (main) | content chapters |
| `body[@name="notes"]` / `"comments"` | `notes.xhtml`, with back-links |
| `section` (nested) | one XHTML file per top-level section; nested sections become `<section>` with `h2`–`h6` |
| `title` / `subtitle` | `h1`–`h6` (by depth) / `p.subtitle` |
| `p`, `empty-line`, `emphasis`, `strong`, `strikethrough`, `sub`, `sup`, `code` | `p`, `p.empty`, `em`, `strong`, `s`, `sub`, `sup`, `code` |
| `epigraph`, `cite`, `poem`/`stanza`/`v`, `text-author` | `blockquote.epigraph`, `blockquote`, `div.poem`/`div.stanza`/`p.v`, `p.text-author` |
| `a l:href="#id" type="note"` | `<a epub:type="noteref">` → `<aside epub:type="footnote">` in `notes.xhtml` (opens as a pop-up note in Apple Books) |
| `a l:href="http…"` | external `<a href>` |
| `image l:href="#id"` | `<img>` pointing to the extracted binary file |
| `binary id content-type` (base64) | files in `OEBPS/images/` with the matching media type |
| `table/tr/th/td` | `table/tr/th/td` (colspan/rowspan kept) |
| unknown elements | their text content is kept, the tag is dropped, and the file gets a ⚠ |

- **Table of contents**: an EPUB 3 `nav.xhtml` plus an EPUB 2 `toc.ncx` for older readers. Section titles become nested TOC entries. A top-level section with no title is labeled with the first 40 characters of its text. Untitled nested sections, which are often scene breaks, are left out of the TOC.
- **Large chapters**: top-level sections always get their own file. XHTML files above about 250 KB are split at the nearest child section or paragraph boundary, because some readers slow down on huge files.
- IDs are made unique across files, and links are rewritten to `file.xhtml#id`.
- **Text is never changed.** Typography (dashes, quotes, soft hyphens, `&nbsp;`) passes through as-is.

### 4.4 Packaging
- The container is EPUB 3.3 with OCF 3.0.
- `mimetype` must be the first ZIP entry, **stored** without compression, with no extra field.
- Other entries use deflate.
- ZIP writing is done in-house (about 200 lines of Swift on top of `Compression`'s raw `COMPRESSION_ZLIB` deflate plus a CRC-32). No third-party ZIP library is used. Reading `.fb2.zip` uses the same module (inflate) and supports the deflate and store methods only.
- Entries use UTF-8 file names (general-purpose flag bit 11). Internal paths are ASCII only (`ch001.xhtml`, `img001.jpg`).
- The `dcterms:modified` timestamp is set at conversion time.

### 4.5 Limits and safety
- Input size limit: 200 MB per file. FB2 files with large embedded images can reach about 50 MB.
- The XML parser has external entity resolution **disabled** (`shouldResolveExternalEntities = false`) to block XXE attacks through a crafted FB2.
- Zip-bomb guard for `.fb2.zip`: decompression stops at 500 MB or at a ratio above 100:1.
- Base64 binaries that fail to decode are dropped with a ⚠ warning. The book still converts.
- Element nesting deeper than 256 levels is refused, so a hostile file cannot exhaust the stack.

## 5. Architecture

- **Language and UI**: Swift 6 and SwiftUI on macOS 27 (minimum deployment target 27.0, arm64 only). It is a Swift package, with no Xcode project; `make app` builds the `.app` bundle from it.
- **Modules** (one Swift package plus one app target):
  - `FB2Core`: decoding, a lightweight XML tree, the EPUB writer, the ZIP writer/reader and the folder scan. It uses only Foundation, `Compression`, `CryptoKit` (UUIDv5) and `NaturalLanguage`, and has no UI dependencies, so it can be tested directly.
  - `fb2epub` CLI: a thin wrapper (`fb2epub in.fb2 [out.epub]`) used for tests, batch runs and scripting.
  - `FB2ToEPUB.app`: SwiftUI window, `onDrop`, `NSApplicationDelegate` `application(_:open:)` for the Dock icon and Open With, and a `TaskGroup` worker pool.
- **No third-party dependencies.** Every dependency is something that can stop working ten years from now, which is exactly what happened to the old app.
- **UTIs**: the app declares an imported type `org.gribuser.fb2` (extension `fb2`, conforms to `public.xml`) with `LSHandlerRank = Alternate`, and accepts `public.zip-archive`.

### Sandbox and signing (important)
- **The app is NOT sandboxed.** A sandboxed app gets access to a dropped *file* but **not to its parent folder**, so it could not write `Book.epub` next to `Book.fb2` without asking for folder access every time. The app is not going to the App Store, so the sandbox brings no benefit here.
- The hardened runtime is on.
- Signing:
  - Default (`make app`): **ad-hoc signed and built locally**. An app you build yourself has no quarantine flag, so Gatekeeper lets it run on this Mac. Cost: $0.
  - Releases (`make release`, `scripts/release.sh`): the app is signed with **Developer ID Application** (hardened runtime, secure timestamp) and packed into a DMG, which is signed, notarized with `notarytool` and stapled. The ticket is stapled, so first launch works offline. The script never changes the keychain: the certificate is created in Xcode and the notary credentials are stored once with `notarytool store-credentials`, both by the owner.
  - If the developer membership lapses, copies already downloaded keep working; only new signed releases stop. Only a certificate revocation by Apple blocks new installs ([renewal](https://developer.apple.com/support/renewal/), [certificates](https://developer.apple.com/support/certificates/)).
- Bundle id `com.earlyadopterlabs.fb2epub`; license MIT.

## 6. Testing and acceptance

**Fixtures** (`Tests/Fixtures/`), using public-domain texts only:
1. Russian, UTF-8, with a cover, footnotes, poems, an epigraph, and nested sections (for example Pushkin, from a public-domain source).
2. The same book encoded as **windows-1251**.
3. KOI8-R and UTF-16 variants (generated from #1 with `iconv`).
4. English, Latin script only.
5. Mixed scripts: Greek, Ukrainian `ґєії`, Chinese, Hebrew (RTL).
6. A `.fb2.zip` file.
7. Broken files: a wrong encoding declaration, an unescaped `&`, truncated XML, bad base64, an XXE payload, a zip bomb.
8. The user's real `.fb2` files (supplied by the user; not committed).

**Automated checks** (`swift test` plus a script):
- Every fixture except the deliberately broken ones converts, and `epubcheck` reports **0 errors**. `epubcheck` is installed via Homebrew and is only needed for development.
- Round-trip text check: the normalized plain text extracted from the FB2 equals the plain text extracted from the EPUB's XHTML. This proves no characters were lost (this check matters most for Cyrillic).
- The windows-1251 and UTF-8 versions of the same book produce identical XHTML.
- The XXE fixture does not read local files. The zip-bomb fixture is stopped by the size guard.
- ZIP structure: the first entry is `mimetype`, stored, at offset 0.

**Manual acceptance** (in the real UI):
- Drag 10 files, including Cyrillic file names, onto the window → 10 `.epub` files appear next to them.
- Repeat with a Dock-icon drop and with Open With.
- Open 3 of the results in **Apple Books**: the cover shows, the TOC can be navigated, footnotes open as pop-ups, and Cyrillic text renders correctly.
- Launch the app on a clean user account, or after `xattr -cr`, to confirm there is no Gatekeeper prompt for the locally built app.

## 7. Security audit

- **Attack surface**: local files only. There is no network code, no server, no accounts and no secrets. A stranger can only reach the app by convincing you to drop a malicious `.fb2` onto it.
- **Injection and parsing risks**:
  - XXE and entity expansion: external entities are disabled. The input size cap limits billion-laughs attacks; `XMLParser` also limits entity expansion.
  - Zip bomb and path traversal in `.fb2.zip`: only the single `.fb2` entry is read, in memory. Archive paths are never used as output paths.
  - Base64 binaries: the declared `content-type` is checked against the image's magic bytes. Anything that isn't JPEG, PNG or GIF is dropped.
  - Script in FB2 text: all text is XML-escaped when the XHTML is written. Raw HTML from the input is never passed through, and external links are written as plain `href` attributes with no `javascript:` scheme (dropped).
- **File system**: the app writes only `<same folder>/<same name>.epub` and its own temp file next to it, and never deletes input files.
- **No sandbox**: this is an accepted risk for a personal tool. The hardened runtime is on and the app requests no entitlements.

## 8. Projected expenses audit

| Item | Free tier / cap | Projected use | Monthly cost |
|---|---|---|---|
| Hosting, servers, DB, egress | n/a: no backend | 0 | $0 |
| Non-human traffic (crawlers, pollers) | n/a: nothing exposed to the internet | 0 | $0 |
| Xcode, Swift toolchain | free | already installed | $0 |
| epubcheck (dev only) | free (Homebrew) | already installed | $0 |
| Code signing | ad-hoc is free | local use | $0 |
| Apple Developer Program | $99/yr | existing membership | $0 extra |
| GitHub repo + Actions CI | free for public repos | a few short runs per push | $0 |

Expected total: **$0/month** (open source, public repo). No metered quotas exist, and there is nothing to set alerts on.
