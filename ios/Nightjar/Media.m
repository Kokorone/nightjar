#import "Media.h"
#import "AnnexB.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <VideoToolbox/VideoToolbox.h>
#import <opus.h>
#import <opus_multistream.h>
#include <stdatomic.h>

// One producer (engine audio thread), one consumer (RemoteIO render thread).
// Keep the render callback allocation-free. Overflow discards new audio rather
// than letting the producer race the consumer's read cursor.
enum { NJ_RING = 16384, NJ_MAX_PACKET = 5760 };

@interface NJVideoView : UIView
@end
@implementation NJVideoView
+ (Class)layerClass {
  return [AVSampleBufferDisplayLayer class];
}
@end

@interface NJMedia () {
@public
  CMVideoFormatDescriptionRef _format;
  OpusMSDecoder *_opus;
  AudioComponentInstance _output;
  float _ring[NJ_RING * 12];
  float _decoded[NJ_MAX_PACKET * 12];
  _Atomic(uint64_t) _read;
  _Atomic(uint64_t) _write;
  uint32_t _samples;
  uint32_t _videoFormat;
  int _width, _height, _channels, _outputChannels;
  _Atomic(bool) _muted;
  _Atomic(bool) _microphoneWanted;
  OpusEncoder *_micEncoder;
}
@property(nonatomic, strong) NJVideoView *surface;
@property(nonatomic, strong) dispatch_queue_t videoQueue;
@property(nonatomic, strong) NSData *sps;
@property(nonatomic, strong) NSData *pps;
@property(nonatomic, strong) NSData *vps;
@property(nonatomic, strong) NSData *av1c;
@property(nonatomic, strong) AVSampleBufferDisplayLayer *displayLayer;
@property(nonatomic, strong) AVAudioEngine *microphone;
@property(nonatomic, strong) NSMutableData *microphonePCM;
@property(nonatomic, strong) NSDictionary *settings;
@property(nonatomic, strong) dispatch_queue_t microphoneQueue;
@end

@implementation NJMedia
- (instancetype)init {
  if ((self = [super init])) {
    _surface = [NJVideoView new];
    _surface.backgroundColor = UIColor.blackColor;
    _displayLayer = (AVSampleBufferDisplayLayer *)_surface.layer;
    _displayLayer.videoGravity = AVLayerVideoGravityResizeAspect;
    _videoQueue =
        dispatch_queue_create("Nightjar.video", DISPATCH_QUEUE_SERIAL);
    atomic_init(&_read, 0);
    atomic_init(&_write, 0);
    atomic_init(&_muted, false);
    atomic_init(&_microphoneWanted, false);
    _microphoneQueue =
        dispatch_queue_create("Nightjar.microphone", DISPATCH_QUEUE_SERIAL);
  }
  return self;
}
- (UIView *)videoView {
  return self.surface;
}
- (AVSampleBufferDisplayLayer *)display {
  return self.displayLayer;
}
+ (uint32_t)supportedFormats {
  uint32_t formats = 1;
  if (VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC))
    formats |= 0x100 | 0x200;
  if (@available(iOS 16.0, *)) {
    if (VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1))
      formats |= 0x1000 | 0x2000;
  }
  return formats;
}
- (void)applySettings:(NSDictionary *)settings {
  self.settings = settings;
  [self setMuted:[settings[@"mute_audio"] boolValue]];
  dispatch_async(dispatch_get_main_queue(), ^{
    NSString *mode = [[settings[@"video_scaling"] description] lowercaseString];
    self.display.videoGravity =
        [mode isEqualToString:@"stretch"] ? AVLayerVideoGravityResize
        : [mode isEqualToString:@"fill"]  ? AVLayerVideoGravityResizeAspectFill
                                          : AVLayerVideoGravityResizeAspect;
    if ([self.display
            respondsToSelector:NSSelectorFromString(
                                   @"setWantsExtendedDynamicRangeContent:")])
      [self.display setValue:@([settings[@"hdr"] boolValue])
                      forKey:@"wantsExtendedDynamicRangeContent"];
  });
}
- (void)setMuted:(BOOL)muted {
  atomic_store(&_muted, muted);
}
- (int)setupVideo:(uint32_t)format width:(int)width height:(int)height {
  if (!(format & [NJMedia supportedFormats]) || width <= 0 || height <= 0)
    return -1;
  _videoFormat = format;
  _width = width;
  _height = height;
  dispatch_sync(self.videoQueue, ^{
    [self.display flushAndRemoveImage];
    if (self->_format) {
      CFRelease(self->_format);
      self->_format = NULL;
    }
    self.sps = nil;
    self.pps = nil;
    self.vps = nil;
    self.av1c = nil;
  });
  return 0;
}
- (int)video:(const uint8_t *)bytes length:(size_t)length {
  __block int result = 0;
  // Synchronous handoff bounds queued compressed frames and keeps the borrowed
  // Rust buffer alive. The layer's decoder consumes its own CMBlockBuffer copy.
  dispatch_sync(self.videoQueue, ^{
    @autoreleasepool {
      size_t prefix = 0;
      size_t at = nj_start_code(bytes, length, 0, &prefix);
      NSMutableData *avcc = [NSMutableData data];
      BOOL changed = NO;
      BOOL hevc = (self->_videoFormat & 0xF00) != 0;
      BOOL av1 = (self->_videoFormat & 0xF000) != 0;
      if (av1) {
        uint8_t config[65536];
        size_t configLength = nj_av1c(bytes, length, config, sizeof(config));
        if (configLength) {
          NSData *fresh = [NSData dataWithBytes:config length:configLength];
          if (![fresh isEqual:self.av1c]) {
            CMVideoFormatDescriptionRef desc = NULL;
            NSDictionary *ext = @{
              (__bridge NSString *)
              kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms :
                  @{@"av1C" : fresh}
            };
            OSStatus status = CMVideoFormatDescriptionCreate(
                NULL, kCMVideoCodecType_AV1, self->_width, self->_height,
                (__bridge CFDictionaryRef)ext, &desc);
            if (status) {
              result = -1;
              return;
            }
            [self.display flush];
            if (self->_format)
              CFRelease(self->_format);
            self->_format = desc;
            self.av1c = fresh;
          }
        }
        [avcc appendBytes:bytes length:length];
      }
      while (!av1 && at < length) {
        size_t start = at + prefix, nextPrefix = 0;
        size_t next = nj_start_code(bytes, length, start, &nextPrefix);
        size_t size = next - start;
        if (size) {
          uint8_t kind = hevc ? (bytes[start] >> 1) & 63 : bytes[start] & 31;
          NSData *nal = [NSData dataWithBytes:bytes + start length:size];
          if (hevc && kind == 32) {
            changed |= ![self.vps isEqual:nal];
            self.vps = nal;
          } else if (kind == (hevc ? 33 : 7)) {
            changed |= ![self.sps isEqual:nal];
            self.sps = nal;
          } else if (kind == (hevc ? 34 : 8)) {
            changed |= ![self.pps isEqual:nal];
            self.pps = nal;
          } else {
            uint32_t be = CFSwapInt32HostToBig((uint32_t)size);
            [avcc appendBytes:&be length:4];
            [avcc appendData:nal];
          }
        }
        at = next;
        prefix = nextPrefix;
      }
      if (changed && self.sps && self.pps && (!hevc || self.vps)) {
        const uint8_t *sets[] = {self.sps.bytes, self.pps.bytes};
        size_t sizes[] = {self.sps.length, self.pps.length};
        CMVideoFormatDescriptionRef fresh = NULL;
        OSStatus status;
        if (hevc) {
          const uint8_t *hevcSets[] = {self.vps.bytes, self.sps.bytes,
                                       self.pps.bytes};
          size_t hevcSizes[] = {self.vps.length, self.sps.length,
                                self.pps.length};
          status = CMVideoFormatDescriptionCreateFromHEVCParameterSets(
              NULL, 3, hevcSets, hevcSizes, 4, NULL, &fresh);
        } else
          status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
              NULL, 2, sets, sizes, 4, &fresh);
        if (status) {
          result = -1;
          return;
        }
        [self.display flush];
        if (self->_format)
          CFRelease(self->_format);
        self->_format = fresh;
      }
      if (!avcc.length)
        return;
      if (!self->_format) {
        result = -1;
        return;
      }
      if (self.display.status == AVQueuedSampleBufferRenderingStatusFailed) {
        [self.display flush];
        result = -1;
        return;
      }
      if (!self.display.readyForMoreMediaData) {
        [self.display flush];
        result = -1;
        return;
      }
      CMBlockBufferRef block = NULL;
      CMSampleBufferRef sample = NULL;
      OSStatus status = CMBlockBufferCreateWithMemoryBlock(
          NULL, NULL, avcc.length, kCFAllocatorDefault, NULL, 0, avcc.length, 0,
          &block);
      if (!status)
        status =
            CMBlockBufferReplaceDataBytes(avcc.bytes, block, 0, avcc.length);
      size_t size = avcc.length;
      if (!status)
        status = CMSampleBufferCreateReady(NULL, block, self->_format, 1, 0,
                                           NULL, 1, &size, &sample);
      if (!status) {
        CFArrayRef attachments =
            CMSampleBufferGetSampleAttachmentsArray(sample, true);
        CFMutableDictionaryRef attributes =
            (CFMutableDictionaryRef)CFArrayGetValueAtIndex(attachments, 0);
        CFDictionarySetValue(attributes,
                             kCMSampleAttachmentKey_DisplayImmediately,
                             kCFBooleanTrue);
        [self.display enqueueSampleBuffer:sample];
      } else {
        result = -1;
      }
      if (sample)
        CFRelease(sample);
      if (block)
        CFRelease(block);
    }
  });
  return result;
}

static OSStatus render(void *context, AudioUnitRenderActionFlags *flags,
                       const AudioTimeStamp *time, UInt32 bus, UInt32 frames,
                       AudioBufferList *buffers) {
  NJMedia *self = (__bridge NJMedia *)context;
  uint64_t read = atomic_load_explicit(&self->_read, memory_order_relaxed);
  uint64_t write = atomic_load_explicit(&self->_write, memory_order_acquire);
  UInt32 count = (UInt32)MIN((uint64_t)frames, write - read);
  // RemoteIO is configured for one interleaved stereo float buffer.
  for (UInt32 b = 0; b < buffers->mNumberBuffers; b++) {
    memset(buffers->mBuffers[b].mData, 0, buffers->mBuffers[b].mDataByteSize);
  }
  if (!atomic_load(&self->_muted) && buffers->mNumberBuffers &&
      buffers->mBuffers[0].mData) {
    float *out = buffers->mBuffers[0].mData;
    for (UInt32 i = 0; i < count; i++) {
      for (int ch = 0; ch < self->_outputChannels; ch++)
        out[i * self->_outputChannels + ch] =
            self->_ring[((read + i) % NJ_RING) * self->_outputChannels + ch];
    }
  }
  atomic_store_explicit(&self->_read, read + count, memory_order_release);
  return noErr;
}
- (int)setupAudio:(uint32_t)rate
         channels:(uint8_t)channels
          streams:(uint8_t)streams
          coupled:(uint8_t)coupled
          mapping:(const uint8_t *)mapping
          samples:(uint32_t)samples {
  if (rate != 48000 || channels < 2 || channels > 12 || samples == 0 ||
      samples > NJ_MAX_PACKET)
    return -1;
  _channels = channels;
  int error = 0;
  _opus = opus_multistream_decoder_create(rate, channels, streams, coupled,
                                          mapping, &error);
  if (!_opus || error)
    return -1;
  _samples = samples;
  NSError *failure = nil;
  AVAudioSession *session = AVAudioSession.sharedInstance;
  if (![session setCategory:AVAudioSessionCategoryPlayback
                       mode:AVAudioSessionModeDefault
                    options:0
                      error:&failure] ||
      ![session setActive:YES error:&failure])
    return -1;
  [session setPreferredSampleRate:48000 error:nil];
  [session setPreferredIOBufferDuration:0.005 error:nil];
  AudioComponentDescription desc = {kAudioUnitType_Output,
                                    kAudioUnitSubType_RemoteIO,
                                    kAudioUnitManufacturer_Apple, 0, 0};
  AudioComponent component = AudioComponentFindNext(NULL, &desc);
  if (!component || AudioComponentInstanceNew(component, &_output))
    return -1;
  _outputChannels =
      session.maximumOutputNumberOfChannels >= channels ? channels : 2;
  [session setPreferredOutputNumberOfChannels:_outputChannels error:nil];
  AudioStreamBasicDescription format = {48000,
                                        kAudioFormatLinearPCM,
                                        kAudioFormatFlagsNativeFloatPacked,
                                        (UInt32)(_outputChannels * 4),
                                        1,
                                        (UInt32)(_outputChannels * 4),
                                        (UInt32)_outputChannels,
                                        32,
                                        0};
  AURenderCallbackStruct callback = {render, (__bridge void *)self};
  OSStatus status =
      AudioUnitSetProperty(_output, kAudioUnitProperty_StreamFormat,
                           kAudioUnitScope_Input, 0, &format, sizeof(format));
  if (!status)
    status = AudioUnitSetProperty(_output, kAudioUnitProperty_SetRenderCallback,
                                  kAudioUnitScope_Input, 0, &callback,
                                  sizeof(callback));
  if (!status)
    status = AudioUnitInitialize(_output);
  if (!status)
    status = AudioOutputUnitStart(_output);
  return status ? -1 : 0;
}
- (void)audio:(const uint8_t *)bytes length:(size_t)length {
  if (!_opus)
    return;
  int frames = opus_multistream_decode_float(
      _opus, length ? bytes : NULL, (opus_int32)length, _decoded,
      length ? NJ_MAX_PACKET : (int)_samples, 0);
  if (frames <= 0)
    return;
  uint64_t write = atomic_load_explicit(&_write, memory_order_relaxed);
  uint64_t read = atomic_load_explicit(&_read, memory_order_acquire);
  // Bound queued audio to 100ms; do not accumulate a delayed soundtrack.
  if (write - read + frames > 4800)
    return;
  for (int i = 0; i < frames; i++) {
    if (_outputChannels == _channels) {
      for (int ch = 0; ch < _channels; ch++)
        _ring[((write + i) % NJ_RING) * _outputChannels + ch] =
            _decoded[i * _channels + ch];
    } else {
      float *p = &_decoded[i * _channels];
      float left = p[0], right = p[1];
      if (_channels >= 6) {
        left += p[2] * 0.707f + p[3] * 0.25f + p[4] * 0.5f;
        right += p[2] * 0.707f + p[3] * 0.25f + p[5] * 0.5f;
      }
      if (_channels >= 8) {
        left += p[6] * 0.5f;
        right += p[7] * 0.5f;
      }
      _ring[((write + i) % NJ_RING) * 2] = left * 0.65f;
      _ring[((write + i) % NJ_RING) * 2 + 1] = right * 0.65f;
    }
  }
  atomic_store_explicit(&_write, write + frames, memory_order_release);
}
- (void)setMicrophoneEnabled:(BOOL)enabled {
  atomic_store(&_microphoneWanted, enabled);
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!atomic_load(&self->_microphoneWanted)) {
      if (self.microphone) {
        [self.microphone.inputNode removeTapOnBus:0];
        [self.microphone stop];
        self.microphone = nil;
      }
      dispatch_sync(self.microphoneQueue, ^{
        if (self->_micEncoder) {
          opus_encoder_destroy(self->_micEncoder);
          self->_micEncoder = NULL;
        }
        self.microphonePCM = nil;
      });
      return;
    }
    [AVAudioSession.sharedInstance requestRecordPermission:^(BOOL granted) {
      dispatch_async(dispatch_get_main_queue(), ^{
        if (!granted || !atomic_load(&self->_microphoneWanted) ||
            self.microphone)
          return;
        NSError *error = nil;
        [AVAudioSession.sharedInstance
            setCategory:AVAudioSessionCategoryPlayAndRecord
                   mode:AVAudioSessionModeVideoChat
                options:AVAudioSessionCategoryOptionDefaultToSpeaker |
                        AVAudioSessionCategoryOptionAllowBluetooth
                  error:&error];
        AVAudioEngine *engine = [AVAudioEngine new];
        AVAudioInputNode *input = engine.inputNode;
        AVAudioFormat *source = [input outputFormatForBus:0];
        AVAudioFormat *destination =
            [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                             sampleRate:48000
                                               channels:1
                                            interleaved:NO];
        AVAudioConverter *converter =
            [[AVAudioConverter alloc] initFromFormat:source
                                            toFormat:destination];
        if (!converter || source.sampleRate <= 0)
          return;
        dispatch_sync(self.microphoneQueue, ^{
          int status = 0;
          self->_micEncoder =
              opus_encoder_create(48000, 1, OPUS_APPLICATION_VOIP, &status);
          self.microphonePCM = [NSMutableData data];
          if (self->_micEncoder) {
            opus_encoder_ctl(self->_micEncoder, OPUS_SET_BITRATE(64000));
          }
        });
        [input
            installTapOnBus:0
                 bufferSize:1024
                     format:source
                      block:^(AVAudioPCMBuffer *buffer, AVAudioTime *time) {
                        if (!atomic_load(&self->_microphoneWanted))
                          return;
                        AVAudioFrameCount frames =
                            (AVAudioFrameCount)ceil(buffer.frameLength *
                                                    48000.0 /
                                                    source.sampleRate) +
                            64;
                        AVAudioPCMBuffer *pcm = [[AVAudioPCMBuffer alloc]
                            initWithPCMFormat:destination
                                frameCapacity:frames];
                        __block BOOL supplied = NO;
                        NSError *failure = nil;
                        [converter
                               convertToBuffer:pcm
                                         error:&failure
                            withInputFromBlock:^AVAudioBuffer *(
                                AVAudioPacketCount count,
                                AVAudioConverterInputStatus *status) {
                              if (supplied) {
                                *status = AVAudioConverterInputStatus_NoDataNow;
                                return nil;
                              }
                              supplied = YES;
                              *status = AVAudioConverterInputStatus_HaveData;
                              return buffer;
                            }];
                        if (failure || !pcm.frameLength)
                          return;
                        NSData *data = [NSData
                            dataWithBytes:pcm.floatChannelData[0]
                                   length:pcm.frameLength * sizeof(float)];
                        dispatch_async(self.microphoneQueue, ^{
                          if (!atomic_load(&self->_microphoneWanted) ||
                              !self->_micEncoder)
                            return;
                          [self.microphonePCM appendData:data];
                          while (self.microphonePCM.length >=
                                 960 * sizeof(float)) {
                            uint8_t packet[4096];
                            int size = opus_encode_float(
                                self->_micEncoder, self.microphonePCM.bytes,
                                960, packet, sizeof(packet));
                            if (size > 0 && self.microphonePacket)
                              self.microphonePacket(
                                  [NSData dataWithBytes:packet length:size]);
                            [self.microphonePCM
                                replaceBytesInRange:NSMakeRange(
                                                        0, 960 * sizeof(float))
                                          withBytes:NULL
                                             length:0];
                          }
                        });
                      }];
        [engine prepare];
        if ([engine startAndReturnError:&error])
          self.microphone = engine;
      });
    }];
  });
}
- (void)stop {
  [self setMicrophoneEnabled:NO];
  // Caller stops/joins the engine threads before releasing any media objects.
  if (_output) {
    AudioOutputUnitStop(_output);
    AudioUnitUninitialize(_output);
    AudioComponentInstanceDispose(_output);
    _output = NULL;
  }
  if (_opus) {
    opus_multistream_decoder_destroy(_opus);
    _opus = NULL;
  }
  atomic_store(&_read, 0);
  atomic_store(&_write, 0);
  dispatch_sync(self.videoQueue, ^{
    [self.display flushAndRemoveImage];
    if (self->_format) {
      CFRelease(self->_format);
      self->_format = NULL;
    }
    self.sps = nil;
    self.pps = nil;
    self.vps = nil;
    self.av1c = nil;
  });
  [AVAudioSession.sharedInstance
        setActive:NO
      withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation
            error:nil];
}
@end
