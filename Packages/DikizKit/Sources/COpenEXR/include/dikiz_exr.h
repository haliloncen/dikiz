// Dikiz (lane media, Apache-2.0): small C helpers on top of OpenEXRCore so the Swift side never touches
// decoder pipelines or pointers directly.
#ifndef DIKIZ_EXR_H
#define DIKIZ_EXR_H
#include "openexr.h"

#ifdef __cplusplus
extern "C" {
#endif

/// Opens `path` for reading with a silent error handler and size caps (width/height <= 65536,
/// tiles <= 8192). Returns EXR_ERR_SUCCESS and a context to pass to exr_finish().
exr_result_t dikiz_exr_open (const char* path, exr_context_t* out_ctxt);

typedef struct dikiz_exr_decode_request
{
    int32_t     part;
    /// Source channel names for R, G, B, A (NULL = not present). With `luminance` set,
    /// channel[0] is Y and is copied to G and B.
    const char* channel[4];
    int32_t     luminance;
    /// Output size; the data window is sampled nearest-neighbour into it.
    int32_t     out_width;
    int32_t     out_height;
    /// out_width * out_height * 4 floats (RGBA), pre-filled by the caller (alpha 1).
    float*      out;
    /// Stop after this many seconds (0 = no limit). Rows are decoded coarse to fine, and rows not
    /// reached repeat the nearest decoded one, so the whole picture is covered.
    double      max_seconds;

    /* results */
    int32_t chunks_decoded;
    int32_t chunks_failed;
    int32_t timed_out;
    int32_t level_used;
} dikiz_exr_decode_request;

/// Decodes the requested channels of a scanline or tiled part (level chosen so it is at least
/// the output size). Deep parts return EXR_ERR_FEATURE_NOT_IMPLEMENTED.
exr_result_t dikiz_exr_decode_rgba (exr_const_context_t ctxt, dikiz_exr_decode_request* req);

/// Test-fixture writer: scanline parts (or one-level tiles of `tile` pixels), `nchannels` float planes per part (plane-major,
/// width*height floats each), stored as `pixel_type` with compression `comp`.
/// `part_names` may be NULL for a single unnamed part.
exr_result_t dikiz_exr_write (
    const char*        path,
    int32_t            width,
    int32_t            height,
    exr_compression_t  comp,
    exr_pixel_type_t   pixel_type,
    int32_t            nparts,
    const char* const* part_names,
    int32_t            nchannels,
    const char* const* channel_names,
    const float*       planes,
    int32_t            tile);

/// Name of a compression (static string).
const char* dikiz_exr_compression_name (exr_compression_t c);

#ifdef __cplusplus
}
#endif
#endif
