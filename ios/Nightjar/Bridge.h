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

// The shared Nightjar launcher. All nj_ui_* calls belong to the main thread.
typedef struct NjUi NjUi;
typedef struct { float x,y,u,v; uint8_t color[4]; } NjUiVertex;
typedef struct {
    void *context;
    void (*texture)(void *,uint64_t,uint32_t,uint32_t,const uint8_t *,int32_t,int32_t);
    void (*free_texture)(void *,uint64_t);
    void (*mesh)(void *,uint64_t,const NjUiVertex *,size_t,const uint32_t *,size_t,float,float,float,float);
} NjUiCallbacks;
NjUi *nj_ui_new(const char *directory);
void nj_ui_event(NjUi *,const char *json);
char *nj_ui_frame(NjUi *,float width,float height,float scale,double time,NjUiCallbacks);
void nj_ui_free(NjUi *);
typedef struct { uint32_t buttons; uint8_t lt,rt; int16_t lx,ly,rx,ry; uint16_t number,mask; } NjUiPadReport;
NjUiPadReport nj_ui_pad(NjUi *,uint16_t index,uint16_t mask,const char *name,uint32_t buttons,uint8_t lt,uint8_t rt,int16_t lx,int16_t ly,int16_t rx,int16_t ry);
size_t nj_av1c(const uint8_t *,size_t,uint8_t *,size_t);
void nj_input(NjBridge *,const char *json);
