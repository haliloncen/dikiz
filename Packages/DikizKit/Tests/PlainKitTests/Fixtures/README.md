# Fixtures for PlainKitTests

Small synthetic files only. Never copy the owner's files or real secrets here.

- Text fixtures are written by `make-fixtures.py` (run it in this folder): Turkish sample text in
  Windows-1254 and ISO-8859-9, UTF-16LE without BOM, CRLF text, a CP437 `.nfo`, a Dockerfile,
  a Justfile, an extensionless `#!` script (`deploy`), extensionless notes, a LICENSE, and
  dotfile contents stored under neutral names (`gitignore.fixture`, `codeowners.fixture`,
  `env.fixture`): the tests copy them to a temp folder as `.gitignore`, `CODEOWNERS`, `.env`
  (a real `.gitignore` here would change git's behaviour; `.env` is git-ignored).
- `id_rsa`: foundation fixture, not a key; the name alone must hide it.
- Binary fixtures (Mach-O thin/universal with load commands and a code signature blob, ELF,
  PE, magic-byte samples) are built in Swift by `SyntheticBinaries` in the tests.
- Secret-content samples are fake (base64 of "fake-key-for-tests-only") and live inline in
  the tests; nothing that looks like a key is committed as a file.
- `golden/`: expected outputs (text and PNG). Regenerate with `DIKIZ_UPDATE_GOLDEN=1 swift test --filter PlainKitTests`.
