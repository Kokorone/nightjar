#import "Media.h"
#import "AnnexB.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <opus_multistream.h>
#include <stdatomic.h>

// One producer (engine audio thread), one consumer (RemoteIO render thread).
// Keep the render callback allocation-free. Overflow discards new audio rather
// than letting the producer race the consumer's read cursor.
enum { NJ_RING = 16384, NJ_MAX_PACKET = 5760 };

@interface NJVideoView : UIView
@end
@implementation NJVideoView
+ (Class)layerClass { return [AVSampleBufferDisplayLayer class]; }
@end

@interface NJMedia () {
@public
    CMVideoFormatDescriptionRef _format;
    OpusMSDecoder *_opus;
    AudioComponentInstance _output;
    float _ring[NJ_RING * 2];
    float _decoded[NJ_MAX_PACKET * 2];
    _Atomic(uint64_t) _read;
    _Atomic(uint64_t) _write;
    uint32_t _samples;
}
@property(nonatomic, strong) NJVideoView *surface;
@property(nonatomic, strong) dispatch_queue_t videoQueue;
@property(nonatomic, strong) NSData *sps;
@property(nonatomic, strong) NSData *pps;
@property(nonatomic, strong) AVSampleBufferDisplayLayer *displayLayer;
@end

@implementation NJMedia
- (instancetype)init {
    if ((self = [super init])) {
        _surface = [NJVideoView new];
        _surface.backgroundColor = UIColor.blackColor;
        _displayLayer = (AVSampleBufferDisplayLayer *)_surface.layer;
        _displayLayer.videoGravity = AVLayerVideoGravityResizeAspect;
        _videoQueue = dispatch_queue_create("Nightjar.video", DISPATCH_QUEUE_SERIAL);
        atomic_init(&_read, 0); atomic_init(&_write, 0);
    }
    return self;
}
- (UIView *)videoView { return self.surface; }
- (AVSampleBufferDisplayLayer *)display { return self.displayLayer; }
- (int)setupVideo:(uint32_t)format width:(int)width height:(int)height {
    if (format != 1 || width <= 0 || height <= 0) return -1;
    dispatch_sync(self.videoQueue, ^{
        [self.display flushAndRemoveImage];
        if (self->_format) { CFRelease(self->_format); self->_format = NULL; }
        self.sps = nil; self.pps = nil;
    });
    return 0;
}
- (int)video:(const uint8_t *)bytes length:(size_t)length {
    __block int result = 0;
    // Synchronous handoff bounds queued compressed frames and keeps the borrowed
    // Rust buffer alive. The layer's decoder consumes its own CMBlockBuffer copy.
    dispatch_sync(self.videoQueue, ^{ @autoreleasepool {
        size_t prefix = 0;
        size_t at = nj_start_code(bytes, length, 0, &prefix);
        NSMutableData *avcc = [NSMutableData data];
        BOOL changed = NO;
        while (at < length) {
            size_t start = at + prefix, nextPrefix = 0;
            size_t next = nj_start_code(bytes, length, start, &nextPrefix);
            size_t size = next - start;
            if (size) {
                uint8_t kind = bytes[start] & 31;
                NSData *nal = [NSData dataWithBytes:bytes + start length:size];
                if (kind == 7) { changed |= ![self.sps isEqual:nal]; self.sps = nal; }
                else if (kind == 8) { changed |= ![self.pps isEqual:nal]; self.pps = nal; }
                else {
                    uint32_t be = CFSwapInt32HostToBig((uint32_t)size);
                    [avcc appendBytes:&be length:4]; [avcc appendData:nal];
                }
            }
            at = next; prefix = nextPrefix;
        }
        if (changed && self.sps && self.pps) {
            const uint8_t *sets[] = {self.sps.bytes, self.pps.bytes};
            size_t sizes[] = {self.sps.length, self.pps.length};
            CMVideoFormatDescriptionRef fresh = NULL;
            OSStatus status = CMVideoFormatDescriptionCreateFromH264ParameterSets(NULL, 2, sets, sizes, 4, &fresh);
            if (status) { result = -1; return; }
            [self.display flush];
            if (self->_format) CFRelease(self->_format);
            self->_format = fresh;
        }
        if (!avcc.length) return;
        if (!self->_format) { result = -1; return; }
        if (self.display.status == AVQueuedSampleBufferRenderingStatusFailed) {
            [self.display flush]; result = -1; return;
        }
        if (!self.display.readyForMoreMediaData) {
            [self.display flush]; result = -1; return;
        }
        CMBlockBufferRef block = NULL;
        CMSampleBufferRef sample = NULL;
        OSStatus status = CMBlockBufferCreateWithMemoryBlock(NULL, NULL, avcc.length,
            kCFAllocatorDefault, NULL, 0, avcc.length, 0, &block);
        if (!status) status = CMBlockBufferReplaceDataBytes(avcc.bytes, block, 0, avcc.length);
        size_t size = avcc.length;
        if (!status) status = CMSampleBufferCreateReady(NULL, block, self->_format, 1, 0, NULL, 1, &size, &sample);
        if (!status) {
            CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, true);
            CFMutableDictionaryRef attributes = (CFMutableDictionaryRef)CFArrayGetValueAtIndex(attachments, 0);
            CFDictionarySetValue(attributes, kCMSampleAttachmentKey_DisplayImmediately, kCFBooleanTrue);
            [self.display enqueueSampleBuffer:sample];
        } else { result = -1; }
        if (sample) CFRelease(sample);
        if (block) CFRelease(block);
    }});
    return result;
}

static OSStatus render(void *context, AudioUnitRenderActionFlags *flags,
    const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *buffers) {
    NJMedia *self = (__bridge NJMedia *)context;
    uint64_t read = atomic_load_explicit(&self->_read, memory_order_relaxed);
    uint64_t write = atomic_load_explicit(&self->_write, memory_order_acquire);
    UInt32 count = (UInt32)MIN((uint64_t)frames, write - read);
    // RemoteIO is configured for one interleaved stereo float buffer.
    for (UInt32 b = 0; b < buffers->mNumberBuffers; b++) {
        memset(buffers->mBuffers[b].mData, 0, buffers->mBuffers[b].mDataByteSize);
    }
    if (buffers->mNumberBuffers && buffers->mBuffers[0].mData) {
        float *out = buffers->mBuffers[0].mData;
        for (UInt32 i = 0; i < count; i++) {
            out[i * 2] = self->_ring[((read + i) % NJ_RING) * 2];
            out[i * 2 + 1] = self->_ring[((read + i) % NJ_RING) * 2 + 1];
        }
    }
    atomic_store_explicit(&self->_read, read + count, memory_order_release);
    return noErr;
}
- (int)setupAudio:(uint32_t)rate channels:(uint8_t)channels streams:(uint8_t)streams
          coupled:(uint8_t)coupled mapping:(const uint8_t *)mapping samples:(uint32_t)samples {
    if (rate != 48000 || channels != 2 || samples == 0 || samples > NJ_MAX_PACKET) return -1;
    int error = 0;
    _opus = opus_multistream_decoder_create(rate, channels, streams, coupled, mapping, &error);
    if (!_opus || error) return -1;
    _samples = samples;
    NSError *failure = nil;
    AVAudioSession *session = AVAudioSession.sharedInstance;
    if (![session setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeDefault options:0 error:&failure]
        || ![session setActive:YES error:&failure]) return -1;
    [session setPreferredSampleRate:48000 error:nil];
    [session setPreferredIOBufferDuration:0.005 error:nil];
    AudioComponentDescription desc = { kAudioUnitType_Output, kAudioUnitSubType_RemoteIO,
        kAudioUnitManufacturer_Apple, 0, 0 };
    AudioComponent component = AudioComponentFindNext(NULL, &desc);
    if (!component || AudioComponentInstanceNew(component, &_output)) return -1;
    AudioStreamBasicDescription format = { 48000, kAudioFormatLinearPCM,
        kAudioFormatFlagsNativeFloatPacked, 8, 1, 8, 2, 32, 0 };
    AURenderCallbackStruct callback = { render, (__bridge void *)self };
    OSStatus status = AudioUnitSetProperty(_output, kAudioUnitProperty_StreamFormat,
        kAudioUnitScope_Input, 0, &format, sizeof(format));
    if (!status) status = AudioUnitSetProperty(_output, kAudioUnitProperty_SetRenderCallback,
        kAudioUnitScope_Input, 0, &callback, sizeof(callback));
    if (!status) status = AudioUnitInitialize(_output);
    if (!status) status = AudioOutputUnitStart(_output);
    return status ? -1 : 0;
}
- (void)audio:(const uint8_t *)bytes length:(size_t)length {
    if (!_opus) return;
    int frames = opus_multistream_decode_float(_opus, length ? bytes : NULL, (opus_int32)length,
        _decoded, length ? NJ_MAX_PACKET : (int)_samples, 0);
    if (frames <= 0) return;
    uint64_t write = atomic_load_explicit(&_write, memory_order_relaxed);
    uint64_t read = atomic_load_explicit(&_read, memory_order_acquire);
    // Bound queued audio to 100ms; do not accumulate a delayed soundtrack.
    if (write - read + frames > 4800) return;
    for (int i = 0; i < frames; i++) {
        _ring[((write + i) % NJ_RING) * 2] = _decoded[i * 2];
        _ring[((write + i) % NJ_RING) * 2 + 1] = _decoded[i * 2 + 1];
    }
    atomic_store_explicit(&_write, write + frames, memory_order_release);
}
- (void)stop {
    // Caller stops/joins the engine threads before releasing any media objects.
    if (_output) {
        AudioOutputUnitStop(_output); AudioUnitUninitialize(_output);
        AudioComponentInstanceDispose(_output); _output = NULL;
    }
    if (_opus) { opus_multistream_decoder_destroy(_opus); _opus = NULL; }
    atomic_store(&_read, 0); atomic_store(&_write, 0);
    dispatch_sync(self.videoQueue, ^{
        [self.display flushAndRemoveImage];
        if (self->_format) { CFRelease(self->_format); self->_format = NULL; }
        self.sps = nil; self.pps = nil;
    });
    [AVAudioSession.sharedInstance setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];
}
@end
