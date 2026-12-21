# COpenEXR (lane media)

OpenEXRCore, the C core of [OpenEXR](https://github.com/AcademySoftwareFoundation/openexr)
**v3.3.17** (tag `v3.3.17`, commit `eea9d792ae396449c4860489e704e3f37d01be2f`), BSD-3-Clause
(`LICENSE.md` next to this file). Used by `MediaKit` to decode every EXR compression
(NONE, RLE, ZIPS, ZIP, PIZ, PXR24, B44, B44A, DWAA, DWAB), multi-part and multi-layer files.

- `include/openexr*.h` and `src/*.c|*.h` (except the files below) are the upstream
  `src/lib/OpenEXRCore` files, unmodified.
- Written for Dikiz (replacements for CMake-generated or external pieces):
  `include/OpenEXRConfig.h`, `include/IlmThreadConfig.h`, `include/ImathConfig.h` (reports Imath 3.0
  so the built-in half conversion is used), `include/module.modulemap`,
  `src/OpenEXRConfigInternal.h`, `src/libdeflate.h` + `src/dikiz_deflate_shim.c` (the small part of
  the libdeflate API OpenEXRCore calls, implemented on the system zlib; symbols renamed).
- Why 3.3.x and not 3.4/3.5: from 3.4 on OpenEXRCore adds HTJ2K (C++, OpenJPH) and zstd
  (Blosc2); 3.3.x is plain C with only a deflate dependency. Security fixes are backported to 3.3.x.
- Update: replace the upstream files from a newer 3.3.x tag, keep the Dikiz files, run
  `swift test --filter MediaKitTests`.
