#!/bin/zsh
# Converts every fixture that should convert and validates the result with epubcheck.
# Usage: scripts/epubcheck-fixtures.sh [output-dir]
set -u
root=${0:A:h:h}
out=${1:-$(mktemp -d -t fb2epub-check)}
mkdir -p "$out"
command -v epubcheck >/dev/null || { echo "epubcheck not found (brew install epubcheck)"; exit 2; }
swift build --package-path "$root" --product fb2epub -c release >/dev/null || exit 2
cli="$(swift build --package-path "$root" -c release --show-bin-path)/fb2epub"

failures=0
for f in "$root"/Tests/Fixtures/*.fb2 "$root"/Tests/Fixtures/*.fb2.zip "$root"/Tests/Fixtures/encodings/*.fb2 \
         "$root"/Tests/Fixtures/broken/{wrong-declaration,unescaped-amp,bad-base64,xxe}.fb2; do
  name=${f:t}
  epub="$out/${name%%.fb2*}.${f:h:t}.epub"
  if ! "$cli" -o "$epub" "$f" >/dev/null 2>"$out/err.txt"; then
    echo "✗ $name: $(cat "$out/err.txt")"; failures=$((failures + 1)); continue
  fi
  summary=$(epubcheck "$epub" 2>&1 | grep '^Messages:')
  if [[ $summary == *"0 fatals / 0 errors"* ]]; then
    echo "✓ $name — $summary"
  else
    echo "✗ $name — $summary"; epubcheck "$epub" 2>&1 | grep -E '^(ERROR|FATAL)' | head -5
    failures=$((failures + 1))
  fi
done
echo "Output in $out"
exit $(( failures > 0 ))
