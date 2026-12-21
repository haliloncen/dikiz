// Dikiz (lane media): the subset of libdeflate's API that OpenEXRCore's compression.c uses,
// implemented on the system zlib (dikiz_deflate_shim.c). Symbols are renamed so they can never
// clash with a real libdeflate linked elsewhere. Reports version 1.18 so OpenEXRCore takes the
// "set_memory_allocator" code path.
#ifndef DIKIZ_LIBDEFLATE_SHIM_H
#define DIKIZ_LIBDEFLATE_SHIM_H
#include <stddef.h>

#define LIBDEFLATE_VERSION_MAJOR 1
#define LIBDEFLATE_VERSION_MINOR 18

#define libdeflate_set_memory_allocator dikiz_exr_deflate_set_memory_allocator
#define libdeflate_alloc_compressor dikiz_exr_deflate_alloc_compressor
#define libdeflate_zlib_compress dikiz_exr_deflate_zlib_compress
#define libdeflate_zlib_compress_bound dikiz_exr_deflate_zlib_compress_bound
#define libdeflate_free_compressor dikiz_exr_deflate_free_compressor
#define libdeflate_alloc_decompressor dikiz_exr_deflate_alloc_decompressor
#define libdeflate_zlib_decompress_ex dikiz_exr_deflate_zlib_decompress_ex
#define libdeflate_free_decompressor dikiz_exr_deflate_free_decompressor

struct libdeflate_compressor;
struct libdeflate_decompressor;

enum libdeflate_result {
    LIBDEFLATE_SUCCESS = 0,
    LIBDEFLATE_BAD_DATA = 1,
    LIBDEFLATE_SHORT_OUTPUT = 2,
    LIBDEFLATE_INSUFFICIENT_SPACE = 3,
};

void libdeflate_set_memory_allocator (void* (*malloc_func) (size_t), void (*free_func) (void*));
struct libdeflate_compressor* libdeflate_alloc_compressor (int compression_level);
size_t libdeflate_zlib_compress (struct libdeflate_compressor* c, const void* in, size_t in_nbytes,
                                 void* out, size_t out_nbytes_avail);
size_t libdeflate_zlib_compress_bound (struct libdeflate_compressor* c, size_t in_nbytes);
void libdeflate_free_compressor (struct libdeflate_compressor* c);
struct libdeflate_decompressor* libdeflate_alloc_decompressor (void);
enum libdeflate_result libdeflate_zlib_decompress_ex (struct libdeflate_decompressor* d,
                                                      const void* in, size_t in_nbytes,
                                                      void* out, size_t out_nbytes_avail,
                                                      size_t* actual_in_nbytes_ret,
                                                      size_t* actual_out_nbytes_ret);
void libdeflate_free_decompressor (struct libdeflate_decompressor* d);

#endif
