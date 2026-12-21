// Dikiz (lane media): libdeflate-compatible zlib-format (RFC 1950) compress/decompress on top of
// the system zlib, for OpenEXRCore. Written for Dikiz (Apache-2.0); zlib itself is under the zlib licence.
#include "libdeflate.h"
#include <limits.h>
#include <stdlib.h>
#include <zlib.h>

struct libdeflate_compressor { int level; };
struct libdeflate_decompressor { int unused; };

void libdeflate_set_memory_allocator (void* (*malloc_func) (size_t), void (*free_func) (void*))
{
    (void) malloc_func;
    (void) free_func;
}

struct libdeflate_compressor* libdeflate_alloc_compressor (int compression_level)
{
    struct libdeflate_compressor* c = malloc (sizeof (struct libdeflate_compressor));
    if (!c) return NULL;
    if (compression_level < 0) compression_level = Z_DEFAULT_COMPRESSION;
    if (compression_level > 9) compression_level = 9;
    c->level = compression_level;
    return c;
}

size_t libdeflate_zlib_compress_bound (struct libdeflate_compressor* c, size_t in_nbytes)
{
    (void) c;
    if (in_nbytes > (size_t) UINT_MAX) return (size_t) -1;
    return (size_t) compressBound ((uLong) in_nbytes) + 16;
}

size_t libdeflate_zlib_compress (struct libdeflate_compressor* c, const void* in, size_t in_nbytes,
                                 void* out, size_t out_nbytes_avail)
{
    if (!c || in_nbytes > (size_t) UINT_MAX) return 0;
    uLongf dest_len = (uLongf) (out_nbytes_avail > (size_t) UINT_MAX ? UINT_MAX : out_nbytes_avail);
    if (compress2 ((Bytef*) out, &dest_len, (const Bytef*) in, (uLong) in_nbytes, c->level) != Z_OK)
        return 0;
    return (size_t) dest_len;
}

void libdeflate_free_compressor (struct libdeflate_compressor* c) { free (c); }

struct libdeflate_decompressor* libdeflate_alloc_decompressor (void)
{
    return calloc (1, sizeof (struct libdeflate_decompressor));
}

enum libdeflate_result libdeflate_zlib_decompress_ex (struct libdeflate_decompressor* d,
                                                      const void* in, size_t in_nbytes,
                                                      void* out, size_t out_nbytes_avail,
                                                      size_t* actual_in_nbytes_ret,
                                                      size_t* actual_out_nbytes_ret)
{
    z_stream s;
    int      rc;
    (void) d;
    if (in_nbytes > (size_t) UINT_MAX || out_nbytes_avail > (size_t) UINT_MAX) return LIBDEFLATE_BAD_DATA;
    s.zalloc    = Z_NULL;
    s.zfree     = Z_NULL;
    s.opaque    = Z_NULL;
    s.next_in   = (Bytef*) in;
    s.avail_in  = (uInt) in_nbytes;
    s.next_out  = (Bytef*) out;
    s.avail_out = (uInt) out_nbytes_avail;
    if (inflateInit (&s) != Z_OK) return LIBDEFLATE_BAD_DATA;
    rc = inflate (&s, Z_FINISH);
    if (actual_in_nbytes_ret) *actual_in_nbytes_ret = in_nbytes - s.avail_in;
    if (actual_out_nbytes_ret) *actual_out_nbytes_ret = (size_t) s.total_out;
    inflateEnd (&s);
    if (rc == Z_STREAM_END)
    {
        if (!actual_out_nbytes_ret && (size_t) s.total_out != out_nbytes_avail)
            return LIBDEFLATE_SHORT_OUTPUT;
        return LIBDEFLATE_SUCCESS;
    }
    if (rc == Z_BUF_ERROR && s.avail_out == 0) return LIBDEFLATE_INSUFFICIENT_SPACE;
    return LIBDEFLATE_BAD_DATA;
}

void libdeflate_free_decompressor (struct libdeflate_decompressor* d) { free (d); }
