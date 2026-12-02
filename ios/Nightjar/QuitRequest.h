#pragma once
#include <stdbool.h>

// Main-thread lifetime of an intentional quit. Stream termination can precede
// the host's HTTP reply; cleanup must not cancel that still-pending request.
typedef struct {
  bool pending, terminated, priorUserStopped;
} NJQuitRequest;
static inline bool nj_quit_begin(NJQuitRequest *q, bool running, bool stopping,
                                 bool userStopped) {
  if (!running || stopping || q->pending)
    return false;
  *q = (NJQuitRequest){true, false, userStopped};
  return true;
}
static inline bool nj_quit_hold_termination(NJQuitRequest *q) {
  if (!q->pending)
    return false;
  q->terminated = true;
  return true;
}
static inline bool nj_quit_finish(NJQuitRequest *q) {
  bool terminated = q->terminated;
  q->pending = false;
  return terminated;
}
