#pragma once
#include <stddef.h>
#include <stdint.h>
// Finds a 3/4-byte Annex B start code. Returns size if none exists.
static inline size_t nj_start_code(const uint8_t *data, size_t size, size_t from, size_t *prefix) {
    for (size_t i = from; i + 2 < size; i++) {
        if (data[i] || data[i + 1]) continue;
        if (data[i + 2] == 1) { *prefix = 3; return i; }
        if (i + 3 < size && !data[i + 2] && data[i + 3] == 1) { *prefix = 4; return i; }
    }
    *prefix = 0; return size;
}
