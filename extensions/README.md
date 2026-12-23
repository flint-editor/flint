# Bundled extensions

Copies of three flint extensions, kept as plain code in this branch.

| Folder | Upstream | Copied from | Upstream base |
|---|---|---|---|
| debug | https://github.com/flint-editor/debug | branch js-debug, 3183eea | d11ac07 |
| tests | https://github.com/flint-editor/tests | branch python-js, c0ae882 | ea1a9ac |
| lsp | https://github.com/flint-editor/lsp | main, c84f9f0 (v0.3.6) | c84f9f0 |

To take newer upstream changes, diff upstream from the base commit above and apply it here:

    git -C <clone> diff <base> upstream/main | git apply --directory=extensions/<folder> -3

Then update the base in this table.

`docker` is our own (no upstream): containers, images, volumes, Docker Hub and the Docker context
with Colima, in the panel bar under Git. Build it with `go build -o bin/docker-macos-arm64 .` in its
folder; it is installed as a linked folder like the others.
