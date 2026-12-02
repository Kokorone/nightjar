#include "../Nightjar/PadMerge.h"
#include <assert.h>
int main(void) {
  NjUiPadReport physical = {
      .buttons = 0x4000, .lx = 10000, .ly = 10000, .lt = 30};
  NjUiPadReport touch = {.buttons = 0x1000, .lx = 32767, .lt = 255, .rt = 100};
  NjUiPadReport result = physical;
  nj_pad_merge(&result, touch);
  assert(result.buttons == 0x5000 && result.lx == 32767 && result.ly == 0 &&
         result.lt == 255);
  result = physical;
  nj_pad_merge(&result, (NjUiPadReport){0});
  assert(result.buttons == 0x4000 && result.lx == 10000 && result.ly == 10000 &&
         result.lt == 30);
  result = (NjUiPadReport){.rx = -32768, .ry = -32768};
  nj_pad_merge(&result, (NjUiPadReport){.rx = 32767, .ry = 32767});
  assert(result.rx == -32768 && result.ry == -32768);
}
