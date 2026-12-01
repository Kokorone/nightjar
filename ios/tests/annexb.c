#include "../Nightjar/AnnexB.h"
#include <assert.h>

int main(void) {
    const uint8_t frame[] = {0,0,0,1,0x67,9,0,0,1,0x68,8,0,0,0,1,0x65,7};
    size_t prefix = 0;
    assert(nj_start_code(frame, sizeof(frame), 0, &prefix) == 0 && prefix == 4);
    assert(nj_start_code(frame, sizeof(frame), 4, &prefix) == 6 && prefix == 3);
    assert(nj_start_code(frame, sizeof(frame), 9, &prefix) == 11 && prefix == 4);
    assert(nj_start_code(frame, sizeof(frame), 15, &prefix) == sizeof(frame) && prefix == 0);
    // Truncated start codes and embedded zero bytes are not NAL boundaries.
    const uint8_t short_code[] = {0,0,0};
    assert(nj_start_code(short_code, sizeof(short_code), 0, &prefix) == sizeof(short_code));
    const uint8_t data[] = {0,0,2,1};
    assert(nj_start_code(data, sizeof(data), 0, &prefix) == sizeof(data));
    assert(nj_start_code(NULL, 0, 0, &prefix) == 0 && prefix == 0);
    return 0;
}
