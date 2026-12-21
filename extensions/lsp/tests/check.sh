#!/bin/sh
# Builds the extension, lays it out as flint installs it, and runs the conformance checker
# (flint-editor/extension-protocol, conformance/ext) against it. usage: tests/check.sh
# FLINT_EXT_CHECK=path runs a checker you built instead of `go run …@latest`.
set -e
cd "$(dirname "$0")/.."
name=$(sed -n 's/^name *= *//p' extension.ini | head -1)
owner=$(sed -n 's/^owner *= *//p' extension.ini | head -1)
case "$(uname -s)-$(uname -m)" in
    Linux-x86_64) target=linux-x86_64 ;;
    Darwin-arm64) target=macos-arm64 ;;
    *) echo "no target for $(uname -s)-$(uname -m)"; exit 77 ;;
esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
dir=$work/$owner/$name
mkdir -p "$dir/bin"
CGO_ENABLED=0 go build -o "$dir/bin/$name-$target" .
cp extension.ini "$dir/"
icon=$(sed -n 's/^icon *= *//p' extension.ini | head -1)
[ -z "$icon" ] || cp "$icon" "$dir/"
if [ -n "$FLINT_EXT_CHECK" ]; then
    "$FLINT_EXT_CHECK" "$dir"
else
    go run github.com/flint-editor/extension-protocol/conformance/ext@latest "$dir"
fi
