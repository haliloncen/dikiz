// ContainerCoreC: C shim for ContainerCore.
// - archive.h / archive_entry.h: vendored public headers of libarchive 3.8.11 (BSD-2-Clause,
//   see ../LICENSE-libarchive.txt). We link the system /usr/lib/libarchive.2.dylib (3.7.4) and
//   call only functions present there. Readers are chosen by magic bytes; filters that would
//   fall back to external programs (zstd, lz4, lzop, grzip, lrzip) are never enabled.
// - bzlib.h / zlib.h: system libbz2 and zlib (SDK headers; zlib only for crc32).
#ifndef CONTAINERCOREC_H
#define CONTAINERCOREC_H
#include "archive.h"
#include "archive_entry.h"
#include <bzlib.h>
#include <zlib.h>

/// Runtime libarchive version number (e.g. 3007004).
int dikiz_libarchive_version(void);

#endif
