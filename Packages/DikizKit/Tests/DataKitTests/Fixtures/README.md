# DataKit fixtures

All files are synthetic. Every "secret" is an invented string containing `FAKE`; tests assert that
`FAKE` never reaches the screen. Nothing here comes from a real service or person.

Regenerate (needs Python 3 and `openssl`; the throwaway signing key is written to the scratch
folder and deleted):

    python3 -I _generator/make_fixtures.py <this folder> <scratch folder>

The signed profile and its certificate change on every run, so `golden/` must be reviewed after it.
The files added later (masking gaps, signature forms, line ends) have their own generator with the same arguments,
`_generator/make_regression_fixtures.py`, so that `signed.mobileconfig` and its golden files stay as they are.

| Files | Covers |
|---|---|
| `people.csv`, `turkish-semicolon.csv` (CP1254), `sample.tsv`, `pipes.psv`, `noheader.tab`, `ragged.csv`, `bom-utf8.csv` | delimiter, encoding, header and type detection |
| `Info.plist`, `binary.plist`, `keyed.plist`, `openstep.plist`, `App.entitlements`, `broken.plist` | plist formats; `keyed.plist` must stay raw (no unarchiving); `broken.plist` is truncated |
| `en.lproj/`, `tr.lproj/`, `Localizable.*`, `tr.po`, `v2.xlf`, `app_tr.arb`, `billion-laughs.xliff` | localisation formats; the last one is an entity bomb plus an external entity |
| `sample.sqlite`, `wal.db`, `not-sqlite.db` | schema, counts, WAL header, non-SQLite `.db` |
| `sample.har`, `terraform.tfstate`, `v3.tfstate` | request table, resources, masking |
| `single.torrent`, `multi.torrent`, `hybrid.torrent`, `expected-hashes.txt` | v1, padding files, v1+v2; hashes come from the generator's own bencoder |
| `wifi.mobileconfig`, `signed.mobileconfig` (CMS), `garbage.mobileconfig`, `client.ovpn`, `wireguard-sample.conf` | payloads, signer, masking |
| `leaky.mobileconfig` | secrets under app-specific names: WireGuard and OpenVPN configs inside a profile, SCEP challenge, MDM URLs |
| `signed-ber-sha1.mobileconfig`, `signed-ber-sha256.mobileconfig`, `signed-der-sha1.mobileconfig` | CMS forms whose first 64 bytes already hold `<?xml` |
| `minimal.ovpn`, `comments-only.ovpn` | a config with nothing to summarise |
| `crlf.strings`, `suggestions.xliff` | CRLF with `//` comments; `alt-trans`, `translate="no"`, repeated ids, two files with one name |
| `v2only.torrent` | BitTorrent v2 without `pieces` |

Hostile inputs (deep JSON, sizes at Int64.max, shared-reference plists) are built in `RegressionTests.swift`.

`golden/` holds expected text and images. `DIKIZ_UPDATE_GOLDEN=1 swift test --filter DataKitTests`
rewrites them; look at the diff before committing. Images depend on the system fonts of the macOS version.
