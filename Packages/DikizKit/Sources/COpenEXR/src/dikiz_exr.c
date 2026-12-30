// Dikiz (lane media, Apache-2.0): see include/dikiz_exr.h.
#include "dikiz_exr.h"

#include <stdlib.h>
#include <string.h>
#include <time.h>

static void dikiz_exr_silent (exr_const_context_t ctxt, exr_result_t code, const char* msg)
{
    (void) ctxt;
    (void) code;
    (void) msg;
}

/* Largest tile decoded: 20 megapixels, 640 MB at most. */
#define DIKIZ_MAX_TILE_PIXELS (20 * 1000 * 1000)

static double dikiz_now (void)
{
    struct timespec ts;
    clock_gettime (CLOCK_MONOTONIC, &ts);
    return (double) ts.tv_sec + (double) ts.tv_nsec * 1e-9;
}

exr_result_t dikiz_exr_open (const char* path, exr_context_t* out_ctxt)
{
    exr_context_initializer_t init = EXR_DEFAULT_CONTEXT_INITIALIZER;
    init.error_handler_fn          = dikiz_exr_silent;
    init.max_image_width           = 65536;
    init.max_image_height          = 65536;
    init.max_tile_width            = 8192;
    init.max_tile_height           = 8192;
    init.flags                     = EXR_CONTEXT_FLAG_SILENT_HEADER_PARSE;
    return exr_start_read (out_ctxt, path, &init);
}

const char* dikiz_exr_compression_name (exr_compression_t c)
{
    switch (c)
    {
        case EXR_COMPRESSION_NONE: return "None";
        case EXR_COMPRESSION_RLE: return "RLE";
        case EXR_COMPRESSION_ZIPS: return "ZIPS";
        case EXR_COMPRESSION_ZIP: return "ZIP";
        case EXR_COMPRESSION_PIZ: return "PIZ";
        case EXR_COMPRESSION_PXR24: return "PXR24";
        case EXR_COMPRESSION_B44: return "B44";
        case EXR_COMPRESSION_B44A: return "B44A";
        case EXR_COMPRESSION_DWAA: return "DWAA";
        case EXR_COMPRESSION_DWAB: return "DWAB";
        default: return "unknown";
    }
}

/* Points the decoder's channels at `buf` (RGBA float, `line_floats` floats per line); channels we
 * do not want are skipped. Returns the number of channels wired. */
static int wire_channels (exr_decode_pipeline_t* dec, const dikiz_exr_decode_request* req, float* buf,
                          int32_t line_floats)
{
    int wired = 0;
    for (int c = 0; c < dec->channel_count; ++c)
    {
        exr_coding_channel_info_t* ch = &dec->channels[c];
        ch->decode_to_ptr             = NULL;
        if (ch->x_samples != 1 || ch->y_samples != 1) continue;
        for (int k = 0; k < 4; ++k)
        {
            if (!req->channel[k] || strcmp (req->channel[k], ch->channel_name) != 0) continue;
            ch->decode_to_ptr          = (uint8_t*) (buf + k);
            ch->user_pixel_stride      = 4 * (int32_t) sizeof (float);
            ch->user_line_stride       = line_floats * (int32_t) sizeof (float);
            ch->user_bytes_per_element = (int16_t) sizeof (float);
            ch->user_data_type         = EXR_PIXEL_FLOAT;
            wired++;
            break;
        }
    }
    return wired;
}

static void copy_pixel (const dikiz_exr_decode_request* req, const float* src, float* dst)
{
    if (req->channel[0]) dst[0] = src[0];
    if (req->luminance)
    {
        dst[1] = dst[0];
        dst[2] = dst[0];
    }
    else
    {
        if (req->channel[1]) dst[1] = src[1];
        if (req->channel[2]) dst[2] = src[2];
    }
    if (req->channel[3]) dst[3] = src[3];
}

/* Runs one chunk through the pipeline into `buf`. */
static exr_result_t decode_chunk (exr_const_context_t ctxt, const dikiz_exr_decode_request* req,
                                  exr_decode_pipeline_t* dec, int* initialized,
                                  const exr_chunk_info_t* cinfo, float* buf, int32_t line_floats)
{
    exr_result_t rv;
    if (!*initialized)
    {
        rv = exr_decoding_initialize (ctxt, req->part, cinfo, dec);
        if (rv != EXR_ERR_SUCCESS) return rv;
        *initialized = 1;
    }
    else
    {
        rv = exr_decoding_update (ctxt, req->part, cinfo, dec);
        if (rv != EXR_ERR_SUCCESS) return rv;
    }
    if (wire_channels (dec, req, buf, line_floats) == 0) return EXR_ERR_SUCCESS;
    rv = exr_decoding_choose_default_routines (ctxt, req->part, dec);
    if (rv != EXR_ERR_SUCCESS) return rv;
    return exr_decoding_run (ctxt, req->part, dec);
}

/* Output rows are decoded in groups that share a chunk (scanlines) or a tile row. The groups are
 * visited coarse to fine (every 16th, then every 8th, ...), so a run that hits its time limit has
 * rows spread over the whole picture and fill_missing_rows can stretch them over the rest. */
typedef struct
{
    int32_t first; /* first output row */
    int32_t count;
    int32_t state; /* 0 not reached, 1 decoded, 2 damaged */
} dikiz_row_group;

/* Groups consecutive output rows by srcy / rows_per_unit. Returns the number of groups. */
static int32_t make_groups (const int32_t* srcy, int32_t out_height, int32_t rows_per_unit, dikiz_row_group* g)
{
    int32_t n = 0;
    for (int32_t oy = 0; oy < out_height; ++oy)
    {
        if (n > 0 && srcy[g[n - 1].first] / rows_per_unit == srcy[oy] / rows_per_unit)
            g[n - 1].count++;
        else
        {
            g[n].first = oy;
            g[n].count = 1;
            g[n].state = 0;
            n++;
        }
    }
    return n;
}

/* Copies the nearest decoded row into every row the time limit left out. */
static void fill_missing_rows (dikiz_exr_decode_request* req, const dikiz_row_group* g, int32_t n)
{
    const size_t row = (size_t) req->out_width * 4;
    for (int32_t i = 0; i < n; ++i)
    {
        if (g[i].state != 0) continue;
        int32_t before = i - 1, after = i + 1;
        while (before >= 0 && g[before].state != 1) before--;
        while (after < n && g[after].state != 1) after++;
        for (int32_t oy = g[i].first; oy < g[i].first + g[i].count; ++oy)
        {
            const int32_t up   = before >= 0 ? g[before].first + g[before].count - 1 : -1;
            const int32_t down = after < n ? g[after].first : -1;
            if (up < 0 && down < 0) return;
            const int32_t from = up < 0 ? down : down < 0 ? up : (oy - up <= down - oy ? up : down);
            memcpy (req->out + (size_t) oy * row, req->out + (size_t) from * row, row * sizeof (float));
        }
    }
}

static int out_of_time (dikiz_exr_decode_request* req, double start)
{
    if (req->max_seconds > 0 && dikiz_now () - start > req->max_seconds) req->timed_out = 1;
    return req->timed_out;
}

static exr_result_t decode_scanlines (exr_const_context_t ctxt, dikiz_exr_decode_request* req,
                                      exr_attr_box2i_t dw, int32_t* srcx, int32_t* srcy, double start)
{
    const int32_t w = dw.max.x - dw.min.x + 1;
    int32_t       spc = 1;
    exr_result_t  rv  = exr_get_scanlines_per_chunk (ctxt, req->part, &spc);
    if (rv != EXR_ERR_SUCCESS) return rv;
    if (spc < 1 || spc > 256) return EXR_ERR_CORRUPT_CHUNK;
    float*           buf = (float*) calloc ((size_t) w * (size_t) spc * 4, sizeof (float));
    dikiz_row_group* g   = (dikiz_row_group*) calloc ((size_t) req->out_height, sizeof (dikiz_row_group));
    if (!buf || !g)
    {
        free (buf);
        free (g);
        return EXR_ERR_OUT_OF_MEMORY;
    }
    const int32_t         n           = make_groups (srcy, req->out_height, spc, g);
    exr_decode_pipeline_t dec         = EXR_DECODE_PIPELINE_INITIALIZER;
    int                   initialized = 0;
    for (int32_t step = 16; step >= 1 && !req->timed_out; step /= 2)
    {
        for (int32_t i = 0; i < n; i += step)
        {
            if (g[i].state != 0) continue;
            if (out_of_time (req, start)) break;
            const int32_t    sy = srcy[g[i].first];
            exr_chunk_info_t cinfo;
            rv = exr_read_scanline_chunk_info (ctxt, req->part, dw.min.y + sy, &cinfo);
            int32_t c0 = 0, c1 = 0;
            if (rv == EXR_ERR_SUCCESS)
            {
                c0 = cinfo.start_y - dw.min.y;
                c1 = c0 + cinfo.height;
                if (c1 <= sy || c0 > sy || cinfo.height > spc || cinfo.width != w) rv = EXR_ERR_CORRUPT_CHUNK;
            }
            if (rv == EXR_ERR_SUCCESS)
                rv = decode_chunk (ctxt, req, &dec, &initialized, &cinfo, buf, w * 4);
            if (rv != EXR_ERR_SUCCESS)
            {
                req->chunks_failed++;
                g[i].state = 2;
                continue;
            }
            req->chunks_decoded++;
            g[i].state = 1;
            for (int32_t oy = g[i].first; oy < g[i].first + g[i].count; ++oy)
            {
                if (srcy[oy] < c0 || srcy[oy] >= c1) continue;
                const float* line = buf + (size_t) (srcy[oy] - c0) * (size_t) w * 4;
                float*       out  = req->out + (size_t) oy * (size_t) req->out_width * 4;
                for (int32_t ox = 0; ox < req->out_width; ++ox)
                    copy_pixel (req, line + (size_t) srcx[ox] * 4, out + (size_t) ox * 4);
            }
        }
    }
    if (req->timed_out) fill_missing_rows (req, g, n);
    if (initialized) exr_decoding_destroy (ctxt, &dec);
    free (buf);
    free (g);
    return EXR_ERR_SUCCESS;
}

static exr_result_t decode_tiles (exr_const_context_t ctxt, dikiz_exr_decode_request* req, double start)
{
    int32_t                levelsx = 1, levelsy = 1;
    uint32_t               txs = 0, tys = 0;
    exr_tile_level_mode_t  mode;
    exr_tile_round_mode_t  round;
    exr_result_t           rv = exr_get_tile_descriptor (ctxt, req->part, &txs, &tys, &mode, &round);
    if (rv != EXR_ERR_SUCCESS) return rv;
    rv = exr_get_tile_levels (ctxt, req->part, &levelsx, &levelsy);
    if (rv != EXR_ERR_SUCCESS) return rv;

    /* Smallest level that still covers the output (mipmap: lx == ly; ripmap: same index). */
    int32_t level = 0;
    if (mode != EXR_TILE_ONE_LEVEL)
    {
        int32_t maxl = levelsx < levelsy ? levelsx : levelsy;
        for (int32_t l = maxl - 1; l > 0; --l)
        {
            int32_t lw = 0, lh = 0;
            if (exr_get_level_sizes (ctxt, req->part, l, l, &lw, &lh) != EXR_ERR_SUCCESS) continue;
            if (lw >= req->out_width && lh >= req->out_height)
            {
                level = l;
                break;
            }
        }
    }
    req->level_used = level;
    int32_t lw = 0, lh = 0, tw = 0, th = 0, cx = 0, cy = 0;
    if ((rv = exr_get_level_sizes (ctxt, req->part, level, level, &lw, &lh)) != EXR_ERR_SUCCESS) return rv;
    if ((rv = exr_get_tile_sizes (ctxt, req->part, level, level, &tw, &th)) != EXR_ERR_SUCCESS) return rv;
    if ((rv = exr_get_tile_counts (ctxt, req->part, level, level, &cx, &cy)) != EXR_ERR_SUCCESS) return rv;
    if (lw <= 0 || lh <= 0 || tw <= 0 || th <= 0 || tw > 8192 || th > 8192) return EXR_ERR_CORRUPT_CHUNK;
    /* A tile is unpacked as a whole and then widened to four floats per pixel, up to 32 bytes together. */
    if ((int64_t) (tw < lw ? tw : lw) * (th < lh ? th : lh) > DIKIZ_MAX_TILE_PIXELS) return EXR_ERR_INVALID_ARGUMENT;

    int32_t*         sx  = (int32_t*) malloc ((size_t) req->out_width * sizeof (int32_t));
    int32_t*         sy  = (int32_t*) malloc ((size_t) req->out_height * sizeof (int32_t));
    float*           buf = (float*) calloc ((size_t) tw * (size_t) th * 4, sizeof (float));
    dikiz_row_group* g   = (dikiz_row_group*) calloc ((size_t) req->out_height, sizeof (dikiz_row_group));
    if (!sx || !sy || !buf || !g)
    {
        free (sx);
        free (sy);
        free (buf);
        free (g);
        return EXR_ERR_OUT_OF_MEMORY;
    }
    for (int32_t i = 0; i < req->out_width; ++i)
    {
        int64_t v = ((int64_t) i * 2 + 1) * lw / ((int64_t) req->out_width * 2);
        sx[i]     = (int32_t) (v < lw ? v : lw - 1);
    }
    for (int32_t i = 0; i < req->out_height; ++i)
    {
        int64_t v = ((int64_t) i * 2 + 1) * lh / ((int64_t) req->out_height * 2);
        sy[i]     = (int32_t) (v < lh ? v : lh - 1);
    }

    const int32_t         n           = make_groups (sy, req->out_height, th, g);
    exr_decode_pipeline_t dec         = EXR_DECODE_PIPELINE_INITIALIZER;
    int                   initialized = 0;
    for (int32_t step = 16; step >= 1 && !req->timed_out; step /= 2)
    {
        for (int32_t i = 0; i < n && !req->timed_out; i += step)
        {
            if (g[i].state != 0) continue;
            const int32_t ty = sy[g[i].first] / th, y0 = ty * th;
            if (ty >= cy) break;
            int32_t ox0 = 0;
            for (int32_t tx = 0; tx < cx; ++tx)
            {
                const int32_t x0 = tx * tw, x1 = x0 + tw;
                while (ox0 < req->out_width && sx[ox0] < x0) ox0++;
                if (ox0 >= req->out_width || sx[ox0] >= x1) continue;
                if (out_of_time (req, start)) break;
                exr_chunk_info_t cinfo;
                rv = exr_read_tile_chunk_info (ctxt, req->part, tx, ty, level, level, &cinfo);
                if (rv == EXR_ERR_SUCCESS && (cinfo.width > tw || cinfo.height > th)) rv = EXR_ERR_CORRUPT_CHUNK;
                if (rv == EXR_ERR_SUCCESS) rv = decode_chunk (ctxt, req, &dec, &initialized, &cinfo, buf, tw * 4);
                if (rv != EXR_ERR_SUCCESS)
                {
                    req->chunks_failed++;
                    continue;
                }
                req->chunks_decoded++;
                for (int32_t oy = g[i].first; oy < g[i].first + g[i].count && sy[oy] - y0 < cinfo.height; ++oy)
                {
                    const float* line = buf + (size_t) (sy[oy] - y0) * (size_t) tw * 4;
                    float*       out  = req->out + (size_t) oy * (size_t) req->out_width * 4;
                    for (int32_t ox = ox0; ox < req->out_width && sx[ox] < x1 && sx[ox] - x0 < cinfo.width; ++ox)
                        copy_pixel (req, line + (size_t) (sx[ox] - x0) * 4, out + (size_t) ox * 4);
                }
            }
            /* A tile row the limit cut in the middle counts as not reached. */
            if (!req->timed_out) g[i].state = 1;
        }
    }
    if (req->timed_out) fill_missing_rows (req, g, n);
    if (initialized) exr_decoding_destroy (ctxt, &dec);
    free (sx);
    free (sy);
    free (buf);
    free (g);
    return EXR_ERR_SUCCESS;
}

exr_result_t dikiz_exr_decode_rgba (exr_const_context_t ctxt, dikiz_exr_decode_request* req)
{
    if (!req || !req->out || req->out_width <= 0 || req->out_height <= 0) return EXR_ERR_INVALID_ARGUMENT;
    req->chunks_decoded = 0;
    req->chunks_failed  = 0;
    req->timed_out      = 0;
    req->level_used     = 0;
    const double     start = dikiz_now ();
    exr_storage_t    storage;
    exr_attr_box2i_t dw;
    exr_result_t     rv = exr_get_storage (ctxt, req->part, &storage);
    if (rv != EXR_ERR_SUCCESS) return rv;
    if (storage == EXR_STORAGE_DEEP_SCANLINE || storage == EXR_STORAGE_DEEP_TILED)
        return EXR_ERR_FEATURE_NOT_IMPLEMENTED;
    if (storage == EXR_STORAGE_TILED) return decode_tiles (ctxt, req, start);
    if (storage != EXR_STORAGE_SCANLINE) return EXR_ERR_FEATURE_NOT_IMPLEMENTED;

    if ((rv = exr_get_data_window (ctxt, req->part, &dw)) != EXR_ERR_SUCCESS) return rv;
    const int64_t w = (int64_t) dw.max.x - dw.min.x + 1, h = (int64_t) dw.max.y - dw.min.y + 1;
    if (w <= 0 || h <= 0 || w > 65536 || h > 65536) return EXR_ERR_CORRUPT_CHUNK;
    int32_t* sx = (int32_t*) malloc ((size_t) req->out_width * sizeof (int32_t));
    int32_t* sy = (int32_t*) malloc ((size_t) req->out_height * sizeof (int32_t));
    if (!sx || !sy)
    {
        free (sx);
        free (sy);
        return EXR_ERR_OUT_OF_MEMORY;
    }
    for (int32_t i = 0; i < req->out_width; ++i)
    {
        int64_t v = ((int64_t) i * 2 + 1) * w / ((int64_t) req->out_width * 2);
        sx[i]     = (int32_t) (v < w ? v : w - 1);
    }
    for (int32_t i = 0; i < req->out_height; ++i)
    {
        int64_t v = ((int64_t) i * 2 + 1) * h / ((int64_t) req->out_height * 2);
        sy[i]     = (int32_t) (v < h ? v : h - 1);
    }
    rv = decode_scanlines (ctxt, req, dw, sx, sy, start);
    free (sx);
    free (sy);
    return rv;
}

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
    int32_t            tile)
{
    exr_context_initializer_t init = EXR_DEFAULT_CONTEXT_INITIALIZER;
    init.error_handler_fn          = dikiz_exr_silent;
    exr_context_t ctxt;
    exr_result_t  rv = exr_start_write (&ctxt, path, EXR_WRITE_FILE_DIRECTLY, &init);
    if (rv != EXR_ERR_SUCCESS) return rv;
    for (int32_t p = 0; p < nparts && rv == EXR_ERR_SUCCESS; ++p)
    {
        int idx = 0;
        rv      = exr_add_part (ctxt, part_names ? part_names[p] : NULL, tile > 0 ? EXR_STORAGE_TILED : EXR_STORAGE_SCANLINE, &idx);
        if (rv == EXR_ERR_SUCCESS) rv = exr_initialize_required_attr_simple (ctxt, idx, width, height, comp);
        if (rv == EXR_ERR_SUCCESS && tile > 0)
            rv = exr_set_tile_descriptor (ctxt, idx, (uint32_t) tile, (uint32_t) tile, EXR_TILE_ONE_LEVEL, EXR_TILE_ROUND_DOWN);
        for (int32_t c = 0; c < nchannels && rv == EXR_ERR_SUCCESS; ++c)
            rv = exr_add_channel (ctxt, idx, channel_names[c], pixel_type, EXR_PERCEPTUALLY_LOGARITHMIC, 1, 1);
    }
    if (rv == EXR_ERR_SUCCESS) rv = exr_write_header (ctxt);
    for (int32_t p = 0; p < nparts && rv == EXR_ERR_SUCCESS; ++p)
    {
        int32_t spc = tile;
        if (tile <= 0) rv = exr_get_scanlines_per_chunk (ctxt, p, &spc);
        const int32_t columns = tile > 0 ? (width + tile - 1) / tile : 1;
        exr_encode_pipeline_t enc         = EXR_ENCODE_PIPELINE_INITIALIZER;
        int                   initialized = 0;
        for (int32_t k = 0; rv == EXR_ERR_SUCCESS && (k / columns) * spc < height; ++k)
        {
            const int32_t    x = tile > 0 ? (k % columns) * tile : 0, y = (k / columns) * spc;
            exr_chunk_info_t cinfo;
            rv = tile > 0 ? exr_write_tile_chunk_info (ctxt, p, k % columns, k / columns, 0, 0, &cinfo)
                          : exr_write_scanline_chunk_info (ctxt, p, y, &cinfo);
            if (rv != EXR_ERR_SUCCESS) break;
            if (!initialized)
            {
                rv          = exr_encoding_initialize (ctxt, p, &cinfo, &enc);
                initialized = (rv == EXR_ERR_SUCCESS);
            }
            else
                rv = exr_encoding_update (ctxt, p, &cinfo, &enc);
            if (rv != EXR_ERR_SUCCESS) break;
            for (int c = 0; c < enc.channel_count; ++c)
            {
                exr_coding_channel_info_t* ch = &enc.channels[c];
                int32_t                    src = -1;
                for (int32_t i = 0; i < nchannels; ++i)
                    if (strcmp (channel_names[i], ch->channel_name) == 0) src = i;
                if (src < 0)
                {
                    rv = EXR_ERR_INVALID_ARGUMENT;
                    break;
                }
                const float* plane = planes + ((size_t) p * (size_t) nchannels + (size_t) src) * (size_t) width * (size_t) height;
                ch->encode_from_ptr        = (const uint8_t*) (plane + (size_t) y * (size_t) width + (size_t) x);
                ch->user_pixel_stride      = (int32_t) sizeof (float);
                ch->user_line_stride       = width * (int32_t) sizeof (float);
                ch->user_bytes_per_element = (int16_t) sizeof (float);
                ch->user_data_type         = EXR_PIXEL_FLOAT;
            }
            if (rv == EXR_ERR_SUCCESS) rv = exr_encoding_choose_default_routines (ctxt, p, &enc);
            if (rv == EXR_ERR_SUCCESS) rv = exr_encoding_run (ctxt, p, &enc);
        }
        if (initialized) exr_encoding_destroy (ctxt, &enc);
    }
    exr_result_t frv = exr_finish (&ctxt);
    return rv != EXR_ERR_SUCCESS ? rv : frv;
}
