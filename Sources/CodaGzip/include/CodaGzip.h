#ifndef CODA_GZIP_H
#define CODA_GZIP_H

#include <stddef.h>
#include <stdint.h>

int coda_gzip_decompress(const uint8_t *input, size_t input_length,
                         uint8_t *output, size_t output_capacity,
                         size_t *output_length);
int coda_gzip_compress(const uint8_t *input, size_t input_length,
                       uint8_t *output, size_t output_capacity,
                       size_t *output_length);

#endif
