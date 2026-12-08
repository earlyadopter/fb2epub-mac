# FB2 to EPUB

A small native macOS app (macOS 27+, Apple Silicon) that converts FictionBook (`.fb2`, `.fb2.zip`)
e-books to EPUB 3. Drop files or folders on the window or the Dock icon; each `Book.epub` is saved
next to its `Book.fb2`, subfolders included.

- Russian and other non-Latin books work, including old windows-1251, KOI8-R and CP866 files
- Footnotes open as pop-ups in Apple Books; covers, series, a nested table of contents, poems, epigraphs and tables are kept
- Output passes [EPUBCheck](https://www.w3.org/publishing/epubcheck/) with no errors
- No third-party dependencies, no network access

## Why this exists

For years I converted my FB2 books with [Fb2Epub for Mac](https://fb2epub.macupdate.com/): drop a
book on a small window, get an EPUB. It was last updated in 2016 and is built for Intel Macs only.
On macOS 27 it no longer opens for me; macOS just warns that version 28 won't support it.

FB2 is a common e-book format, especially for Russian-language books, but Apple Books can't open it.
This app brings back the same simple drop-and-convert workflow as a native Apple Silicon app.

It targets current macOS only: macOS 27 and later, with no Intel version and no support for older
systems. It uses only Apple's built-in frameworks, so there is less to break with each new macOS,
and it's open source, so anyone can fix or update it.

This is an independent project written from scratch. It shares no code with Fb2Epub and is not
affiliated with its developer.

## Install

**[Download the latest version](https://github.com/earlyadopter/fb2epub-mac/releases/latest)** (requires macOS 27 or later
on Apple Silicon). Open the `.dmg` and drag **FB2 to EPUB** to Applications. Releases are signed with
a Developer ID and notarized by Apple, so the app opens without security warnings.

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
