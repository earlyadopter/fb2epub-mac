# FB2 to EPUB

A small native macOS app (macOS 27+, Apple Silicon) that converts FictionBook (`.fb2`, `.fb2.zip`)
e-books to EPUB 3. Drop files or folders on the window or the Dock icon; each `Book.epub` is saved
next to its `Book.fb2`, subfolders included.

- Russian and other non-Latin books work, including old windows-1251, KOI8-R and CP866 files
- Footnotes open as pop-ups in Apple Books; covers, series, a nested table of contents, poems, epigraphs and tables are kept
- Output passes [EPUBCheck](https://www.w3.org/publishing/epubcheck/) with no errors
- No third-party dependencies, no network access

## Install

There is no ready-made download yet; a signed and notarized `.dmg` is planned. For now, build it
yourself: `make install` builds the app and copies it to Applications.

## Build

Requires Xcode (Swift 6).

```sh
make test     # unit tests
make check    # convert all fixtures and validate them with epubcheck (brew install epubcheck)
make app      # build/FB2 to EPUB.app (ad-hoc signed)
make install  # copy it to /Applications
make cli      # command-line converter: fb2epub [-o out.epub] book.fb2 …
make release  # Developer ID–signed, notarized DMG (one-time setup: see scripts/release.sh)
```

A build you make yourself is signed ad hoc. That is fine on your own Mac; on another Mac,
macOS blocks it until you allow it in System Settings ▸ Privacy & Security ▸ Open Anyway.

See [planning/spec.md](planning/spec.md) for the full specification.

## License

[MIT](LICENSE)
