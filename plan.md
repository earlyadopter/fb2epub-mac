# FB2 → EPUB for Mac — Plan

Spec: [planning/spec.md](planning/spec.md)

## Direction questions
- [x] Existing `Book.epub`: **replace** it (decided 2026-12-03)
- [x] Distribution: personal use now (ad-hoc signed, $0); may be released for free or open-sourced later (decided 2026-12-03)
- [x] UI language: English only (decided 2026-12-03)
- [x] Open source: MIT license, bundle id `com.earlyadopterlabs.fb2epub` (decided 2026-12-07)
- [x] The old app: Fb2Epub for Mac 1.10 (2016, Intel 64-bit), https://fb2epub.macupdate.com/

## M1 — Core converter (CLI)
- [x] Swift package with `FB2Core` + `fb2epub` CLI + app target (macOS 27, arm64)
- [x] Encoding detection + decoding (UTF-8/16, windows-1251, KOI8-R, CP866, ISO-8859-5, windows-1252, mis-declared files, damaged bytes)
- [x] FB2 parser → tree (XXE disabled, size cap, nesting cap, repair of bare `&` / HTML entities)
- [x] ZIP writer/reader (stored `mimetype` first, deflate, CRC-32, zip-bomb guard)
- [x] EPUB 3 writer: OPF, nav.xhtml, toc.ncx, chapters (split above 250 KB), pop-up footnotes, cover, annotation, images, CSS, RTL
- [x] Fixtures (`scripts/make_fixtures.py`) + `swift test` (22 tests) + `scripts/epubcheck-fixtures.sh` (14 books, 0 errors)

## M2 — App
- [x] SwiftUI drop window + Choose Files… + results list (click a row to reveal it in Finder)
- [x] Dock-icon drop / Open With (`application(_:open:)`), UTI declarations
- [x] Recursive folder drop: EPUBs land in the matching subfolders (user request 2026-12-03)
- [x] Background worker pool, atomic writes, replace existing EPUB
- [x] Not sandboxed, hardened runtime, ad-hoc signing; `make app` → `build/FB2 to EPUB.app`

## M3 — Acceptance
- [ ] Human: convert some of your real `.fb2` files (especially older windows-1251 ones) and open 3 of the results in Apple Books. Check that the cover shows, the TOC navigates, footnotes open as pop-ups, and the Cyrillic text is correct. Report any ⚠/✗ rows.
- [ ] Human: `make install` (copies the app to /Applications), then try dropping files on the Dock icon
- [ ] App icon (currently the generic one)
- [ ] Rows from a folder drop show only the file name; add the subfolder when the same name appears more than once

## Later (release)
- [x] Developer ID signing + notarization: `make release` → signed, notarized, stapled DMG in `build/release/` (dry run `SIGN_ID=- NOTARIZE=0 make release` tested)
- [x] Developer ID Application certificate installed (2026-12-08). Made via openssl CSR + web portal because Xcode showed role "Admin" and Certificate Assistant failed ("item could not be found in the keychain"). Backup: `~/Documents/apple-signing/fb2epub-developer-id/fb2epub-developer-id.p12`, password in the Passwords app. `NOTARIZE=0 make release` signs app + DMG with it (spctl: "Unnotarized Developer ID", as expected)
- [ ] Human: renew the Developer ID certificate before it **expires 2028-01-07** (only needed to sign new releases; installed copies keep working)
- [x] Notary credentials stored as keychain profile `fb2epub-notary` (2026-12-08)
- [x] `make release` → `FB2-to-EPUB-1.0-430d960.dmg` notarized in 42 s, stapled; spctl: "accepted, source=Notarized Developer ID" for the DMG and the app inside (2026-12-08)
- [ ] Human: download the DMG from the **draft** GitHub release v1.0 in a browser, install, open, convert a book; then say "publish"
- [x] License (MIT) + README install/license sections + GitHub Actions CI (`swift test`)
- [x] GitHub repo: public `fb2epub-mac` (approved 2026-12-07)
- [x] CI is green on `macos-latest` after the first push (2026-12-07)
- [ ] Next: once `make release` works, publish the DMG as a GitHub release and restore the download instructions in README
- [x] Supported systems: macOS 27+ on Apple Silicon only; no Intel, no older macOS (decided 2026-12-07)
- [ ] earlyadopterlabs.com: paragraph on /projects, optional details page with screenshots, download link to the GitHub release (not the App Store)
- [ ] README screenshots; epubcheck in CI
