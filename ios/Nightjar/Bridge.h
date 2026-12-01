#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct NjBridge NjBridge;
// Callbacks are synchronous, may run on engine threads, and must not reenter
// nj_request. All byte/string pointers are borrowed for the callback only.
typedef struct {
    void *context;
    int32_t (*video_setup)(void *, uint32_t, int32_t, int32_t);
    int32_t (*video_frame)(void *, const uint8_t *, size_t);
    int32_t (*audio_setup)(void *, uint32_t, uint8_t, uint8_t, uint8_t, const uint8_t *, uint32_t);
    void (*audio_packet)(void *, const uint8_t *, size_t);
    void (*media_stop)(void *);
    void (*event)(void *, const char *);
} NjCallbacks;

NjBridge *nj_new(NjCallbacks callbacks);
// Requests must be serialized by the caller. JSON replies are {ok, value/error}.
char *nj_request(NjBridge *, const char *json);
void nj_string_free(char *);
// May run concurrently with nj_request; interrupts HTTP/pairing/start.
void nj_cancel(NjBridge *);
void nj_mouse(NjBridge *, int16_t dx, int16_t dy);
void nj_button(NjBridge *, uint8_t button, bool down);
void nj_controller(NjBridge *, uint16_t number, uint16_t mask, uint32_t buttons,
                   uint8_t lt, uint8_t rt, int16_t lx, int16_t ly, int16_t rx, int16_t ry);
// Only after all requests/callbacks/input calls have finished.
void nj_free(NjBridge *);
