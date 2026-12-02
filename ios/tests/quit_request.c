#include "../Nightjar/QuitRequest.h"
#include <assert.h>
int main(void) {
  NJQuitRequest q = {0};
  assert(!nj_quit_hold_termination(&q));
  assert(!nj_quit_begin(&q, false, false, false));
  assert(!nj_quit_begin(&q, true, true, false));
  assert(nj_quit_begin(&q, true, false, false));
  assert(!nj_quit_begin(&q, true, false, true));
  // The game exits before /cancel replies. Do not invoke stopThen/nj_cancel.
  assert(nj_quit_hold_termination(&q) && q.pending);
  assert(nj_quit_finish(&q) && !q.pending && !q.priorUserStopped);
  assert(!nj_quit_hold_termination(&q));
  assert(nj_quit_begin(&q, true, false, true));
  assert(!nj_quit_finish(&q) && q.priorUserStopped);
}
