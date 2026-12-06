#include "CodaGzip.h"

#include <limits.h>
#include <string.h>
#include <zlib.h>

int coda_gzip_decompress(const uint8_t *input, size_t input_length,
                         uint8_t *output, size_t output_capacity,
                         size_t *output_length) {
    if (!input || !output || !output_length || input_length > UINT_MAX ||
        output_capacity > UINT_MAX) {
        return Z_STREAM_ERROR;
    }

    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    stream.next_in = (Bytef *)input;
    stream.avail_in = (uInt)input_length;
    stream.next_out = output;
    stream.avail_out = (uInt)output_capacity;

    int status = inflateInit2(&stream, MAX_WBITS + 16);
    if (status != Z_OK) {
        return status;
    }

    status = inflate(&stream, Z_FINISH);
    *output_length = (size_t)stream.total_out;
    if (status == Z_STREAM_END && stream.avail_in != 0) {
        status = Z_DATA_ERROR;
    }
    inflateEnd(&stream);
    return status == Z_STREAM_END ? Z_OK : status;
}

int coda_gzip_compress(const uint8_t *input, size_t input_length,
                       uint8_t *output, size_t output_capacity,
                       size_t *output_length) {
    if (!input || !output || !output_length || input_length > UINT_MAX ||
        output_capacity > UINT_MAX) {
        return Z_STREAM_ERROR;
    }

    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    stream.next_in = (Bytef *)input;
    stream.avail_in = (uInt)input_length;
    stream.next_out = output;
    stream.avail_out = (uInt)output_capacity;

    int status = deflateInit2(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED,
                              MAX_WBITS + 16, 8, Z_DEFAULT_STRATEGY);
    if (status != Z_OK) {
        return status;
    }

    status = deflate(&stream, Z_FINISH);
    *output_length = (size_t)stream.total_out;
    deflateEnd(&stream);
    return status == Z_STREAM_END ? Z_OK : status;
}
