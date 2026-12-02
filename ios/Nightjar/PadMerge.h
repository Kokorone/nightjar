#pragma once
#include "Bridge.h"
// Rebuilt each poll from all live sources, so releasing one source never erases
// another source's buttons. Keep the stronger complete stick vector.
static inline void nj_pad_merge(NjUiPadReport *a, NjUiPadReport b) {
  a->buttons |= b.buttons;
  if (b.lt > a->lt)
    a->lt = b.lt;
  if (b.rt > a->rt)
    a->rt = b.rt;
  if ((int64_t)b.lx * b.lx + (int64_t)b.ly * b.ly >
      (int64_t)a->lx * a->lx + (int64_t)a->ly * a->ly) {
    a->lx = b.lx;
    a->ly = b.ly;
  }
  if ((int64_t)b.rx * b.rx + (int64_t)b.ry * b.ry >
      (int64_t)a->rx * a->rx + (int64_t)a->ry * a->ry) {
    a->rx = b.rx;
    a->ry = b.ry;
  }
}
