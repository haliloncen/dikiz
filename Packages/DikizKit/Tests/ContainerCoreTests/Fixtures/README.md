# Fixtures for ContainerCoreTests

Small synthetic files only. Never copy the owner's files or real secrets here.

- `make_fixtures.py` regenerates everything except `sample.zip` (`python3 -I make_fixtures.py`).
  RAR 4/5 (stored), RPM, deb, xar, CRX, Zip64 and the hostile zips are written by hand in the script;
  7z needs Homebrew's `libarchive`, and zstd/lz4/brotli their Homebrew tools.
- The "private key" in `mixed.zip` and `id_ed25519.gz` is a fake, assembled from string pieces.
- `sparse.tar` holds the same file in the old GNU and the pax 1.0 sparse format; `turkish.xar` has a name in
  base64, as the `xar` tool writes it. Both were checked with macOS's bsdtar and xar.
- `crafted/` holds headers with numbers over Int64.max. They have no golden: `HostileInputTests` only asks
  that they do not crash. More crafted input is built in the tests (`Make.swift`).
- `golden/` holds the text dumps and images; rewrite with `DIKIZ_UPDATE_GOLDEN=1 swift test --filter ContainerCoreTests`
  and review the diff.
