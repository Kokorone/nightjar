#import "LauncherView.h"
#import <QuartzCore/QuartzCore.h>
#include <stdio.h>

// Each slot is reused only after its command buffer has finished on the GPU.
@interface NJUIBuffers : NSObject
@property(nonatomic, strong) id<MTLBuffer> vertices;
@property(nonatomic, strong) id<MTLBuffer> indices;
@end
@implementation NJUIBuffers
@end

typedef struct {
  NSUInteger vertexOffset, indexOffset, indexCount;
  float x, y, right, bottom;
} NJUIDraw;

@interface NJLauncherView () {
@public
  id<MTLCommandQueue> _queue;
  id<MTLRenderPipelineState> _pipeline;
  NSMutableData *_vertices, *_indices, *_draws;
  NSMutableArray<id<MTLTexture>> *_drawTextures;
  NSArray<NJUIBuffers *> *_buffers;
  dispatch_semaphore_t _available;
  NSUInteger _nextBuffer, _bufferAllocations;
  BOOL _diagnostics;
  NSUInteger _frameCount, _lastAllocations;
  CFTimeInterval _cpuTime;
  NSMutableDictionary<NSNumber *, id<MTLTexture>> *_textures;
  id<MTLTexture> _white;
  NSMutableSet<UITouch *> *_fingers;
  NSUInteger _gestureFingers;
}
@end

static void uiTexture(void *context, uint64_t key, uint32_t w, uint32_t h,
                      const uint8_t *bytes, int32_t x, int32_t y) {
  NJLauncherView *v = (__bridge NJLauncherView *)context;
  id<MTLTexture> texture = v->_textures[@(key)];
  if (x < 0 || !texture) {
    MTLTextureDescriptor *desc = [MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                     width:w
                                    height:h
                                 mipmapped:NO];
    desc.usage = MTLTextureUsageShaderRead;
    desc.storageMode = MTLStorageModeShared;
    texture = [v.device newTextureWithDescriptor:desc];
    v->_textures[@(key)] = texture;
    x = 0;
    y = 0;
  }
  if (x + w <= texture.width && y + h <= texture.height)
    [texture replaceRegion:MTLRegionMake2D(x, y, w, h)
               mipmapLevel:0
                 withBytes:bytes
               bytesPerRow:w * 4];
}
static void uiFreeTexture(void *context, uint64_t key) {
  NJLauncherView *v = (__bridge NJLauncherView *)context;
  [v->_textures removeObjectForKey:@(key)];
}
static void uiMesh(void *context, uint64_t key, const NjUiVertex *vertices,
                   size_t nv, const uint32_t *indices, size_t ni, float x,
                   float y, float right, float bottom) {
  NJLauncherView *v = (__bridge NJLauncherView *)context;
  if (!nv || !ni)
    return;
  NJUIDraw draw = {
      v->_vertices.length, v->_indices.length, ni, x, y, right, bottom};
  [v->_vertices appendBytes:vertices length:nv * sizeof(NjUiVertex)];
  [v->_indices appendBytes:indices length:ni * sizeof(uint32_t)];
  [v->_draws appendBytes:&draw length:sizeof(draw)];
  // Retain through submission even if egui frees a texture after this callback.
  [v->_drawTextures addObject:v->_textures[@(key)] ?: v->_white];
}

@implementation NJLauncherView
- (instancetype)initWithFrame:(CGRect)frame device:(id<MTLDevice>)device {
  if ((self = [super initWithFrame:frame device:device])) {
    self.opaque = NO;
    self.backgroundColor = UIColor.clearColor;
    self.clearColor = MTLClearColorMake(0, 0, 0, 0);
    self.colorPixelFormat = MTLPixelFormatBGRA8Unorm;
    self.framebufferOnly = YES;
    self.preferredFramesPerSecond = 60;
    self.delegate = self;
    self.multipleTouchEnabled = YES;
    _queue = [device newCommandQueue];
    _textures = [NSMutableDictionary dictionary];
    _vertices = [NSMutableData data];
    _indices = [NSMutableData data];
    _draws = [NSMutableData data];
    _drawTextures = [NSMutableArray array];
    _buffers = @[ [NJUIBuffers new], [NJUIBuffers new], [NJUIBuffers new] ];
    _available = dispatch_semaphore_create(_buffers.count);
    _diagnostics = [NSProcessInfo.processInfo.arguments
        containsObject:@"--ui-diagnostics"];
    _fingers = [NSMutableSet set];
    NSString *source =
        @"#include <metal_stdlib>\nusing namespace metal;\nstruct "
        @"V{packed_float2 p;packed_float2 uv;uchar4 c;};struct O{float4 "
        @"p[[position]];float2 uv;float4 c;};vertex O vertex_main(uint "
        @"i[[vertex_id]],const device V *v[[buffer(0)]],constant float2 "
        @"&s[[buffer(1)]]){O "
        @"o;o.p=float4(float2(v[i].p)/"
        @"s*float2(2,-2)+float2(-1,1),0,1);o.uv=v[i].uv;o.c=float4(v[i].c)/"
        @"255.0;return o;}fragment float4 fragment_main(O "
        @"i[[stage_in]],texture2d<float> t[[texture(0)]]){constexpr sampler "
        @"s(filter::linear,address::clamp_to_edge);return "
        @"i.c*t.sample(s,i.uv);}";
    NSError *error = nil;
    id<MTLLibrary> library = [device newLibraryWithSource:source
                                                  options:nil
                                                    error:&error];
    MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
    desc.vertexFunction = [library newFunctionWithName:@"vertex_main"];
    desc.fragmentFunction = [library newFunctionWithName:@"fragment_main"];
    desc.colorAttachments[0].pixelFormat = self.colorPixelFormat;
    desc.colorAttachments[0].blendingEnabled = YES;
    desc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
    desc.colorAttachments[0].destinationRGBBlendFactor =
        MTLBlendFactorOneMinusSourceAlpha;
    desc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
    desc.colorAttachments[0].destinationAlphaBlendFactor =
        MTLBlendFactorOneMinusSourceAlpha;
    _pipeline = [device newRenderPipelineStateWithDescriptor:desc error:&error];
    NSAssert(_pipeline, @"Metal launcher pipeline: %@", error);
    uint8_t white[] = {255, 255, 255, 255};
    uiTexture((__bridge void *)self, UINT64_MAX, 1, 1, white, -1, -1);
    _white = _textures[@(UINT64_MAX)];
  }
  return self;
}
- (void)didMoveToWindow {
  [super didMoveToWindow];
  // MTKView follows the display refresh; ProMotion is enabled in Info.plist.
  if (self.window)
    self.preferredFramesPerSecond =
        MAX(1, self.window.screen.maximumFramesPerSecond);
}
- (id<MTLBuffer>)buffer:(id<MTLBuffer>)buffer capacity:(NSUInteger)bytes {
  if (buffer.length >= bytes)
    return buffer;
  NSUInteger capacity = MAX((NSUInteger)65536, buffer.length);
  while (capacity < bytes)
    capacity *= 2;
  id<MTLBuffer> grown =
      [self.device newBufferWithLength:capacity
                               options:MTLResourceStorageModeShared];
  if (grown)
    _bufferAllocations++;
  return grown;
}
- (void)send:(NSDictionary *)value {
  if (!self.shell)
    return;
  NSData *bytes = [NSJSONSerialization dataWithJSONObject:value
                                                  options:0
                                                    error:nil];
  NSString *json = [[NSString alloc] initWithData:bytes
                                         encoding:NSUTF8StringEncoding];
  nj_ui_event(self.shell, json.UTF8String);
}
- (void)drawInMTKView:(MTKView *)view {
  if (!self.shell || !self.window ||
      dispatch_semaphore_wait(_available, DISPATCH_TIME_NOW) != 0)
    return;
  CFTimeInterval started = _diagnostics ? CACurrentMediaTime() : 0;
  _vertices.length = _indices.length = _draws.length = 0;
  [_drawTextures removeAllObjects];
  NjUiCallbacks callbacks = {(__bridge void *)self, uiTexture, uiFreeTexture,
                             uiMesh};
  char *raw =
      nj_ui_frame(self.shell, self.bounds.size.width, self.bounds.size.height,
                  self.drawableSize.width / MAX(1, self.bounds.size.width),
                  CACurrentMediaTime(), callbacks);
  NSDictionary *reply = [NSJSONSerialization
      JSONObjectWithData:[NSData dataWithBytes:raw length:strlen(raw)]
                 options:0
                   error:nil];
  nj_string_free(raw);
  NJUIBuffers *slot = _buffers[_nextBuffer];
  slot.vertices = [self buffer:slot.vertices capacity:_vertices.length];
  slot.indices = [self buffer:slot.indices capacity:_indices.length];
  BOOL uploaded = (!_vertices.length || slot.vertices) &&
                  (!_indices.length || slot.indices);
  if (uploaded) {
    if (_vertices.length)
      memcpy(slot.vertices.contents, _vertices.bytes, _vertices.length);
    if (_indices.length)
      memcpy(slot.indices.contents, _indices.bytes, _indices.length);
  }
  // Do CPU layout/tessellation before acquiring a scarce drawable.
  MTLRenderPassDescriptor *pass =
      uploaded ? self.currentRenderPassDescriptor : nil;
  id<CAMetalDrawable> drawable = pass ? self.currentDrawable : nil;
  id<MTLCommandBuffer> buffer = drawable ? [_queue commandBuffer] : nil;
  id<MTLRenderCommandEncoder> encoder =
      [buffer renderCommandEncoderWithDescriptor:pass];
  if (encoder) {
    [encoder setRenderPipelineState:_pipeline];
    float size[2] = {self.bounds.size.width, self.bounds.size.height};
    [encoder setVertexBytes:size length:sizeof(size) atIndex:1];
    CGFloat scale = self.drawableSize.width / MAX(1, self.bounds.size.width);
    const NJUIDraw *draws = _draws.bytes;
    for (NSUInteger i = 0; i < _drawTextures.count; i++) {
      NJUIDraw d = draws[i];
      NSUInteger sx = MAX(0, MIN(self.drawableSize.width, floor(d.x * scale)));
      NSUInteger sy = MAX(0, MIN(self.drawableSize.height, floor(d.y * scale)));
      NSUInteger ex =
          MAX(0, MIN(self.drawableSize.width, ceil(d.right * scale)));
      NSUInteger ey =
          MAX(0, MIN(self.drawableSize.height, ceil(d.bottom * scale)));
      if (ex <= sx || ey <= sy)
        continue;
      [encoder setScissorRect:(MTLScissorRect){sx, sy, ex - sx, ey - sy}];
      [encoder setVertexBuffer:slot.vertices offset:d.vertexOffset atIndex:0];
      [encoder setFragmentTexture:_drawTextures[i] atIndex:0];
      [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle
                          indexCount:d.indexCount
                           indexType:MTLIndexTypeUInt32
                         indexBuffer:slot.indices
                   indexBufferOffset:d.indexOffset];
    }
    [encoder endEncoding];
    dispatch_semaphore_t available = _available;
    [buffer addCompletedHandler:^(id<MTLCommandBuffer> completed) {
      dispatch_semaphore_signal(available);
    }];
    [buffer presentDrawable:drawable];
    [buffer commit];
    _nextBuffer = (_nextBuffer + 1) % _buffers.count;
    if (_diagnostics) {
      _frameCount++;
      _cpuTime += CACurrentMediaTime() - started;
      if (_frameCount % 30 == 0) {
        fprintf(stderr,
                "NJUI_DIAGNOSTICS frames=%lu buffers=%lu growths=%lu "
                "cpu_ms=%.2f requested_fps=%ld meshes=%lu\n",
                (unsigned long)_frameCount, (unsigned long)_bufferAllocations,
                (unsigned long)(_bufferAllocations - _lastAllocations),
                _cpuTime * 1000 / 30, (long)self.preferredFramesPerSecond,
                (unsigned long)_drawTextures.count);
        fflush(stderr);
        _lastAllocations = _bufferAllocations;
        _cpuTime = 0;
      }
    }
  } else {
    dispatch_semaphore_signal(_available);
  }
  if (self.actions)
    self.actions(reply[@"value"] ?: @{});
  BOOL keyboard = [reply[@"value"][@"keyboard"] boolValue];
  if (keyboard && !self.isFirstResponder)
    [self becomeFirstResponder];
  else if (!keyboard && self.isFirstResponder)
    [self resignFirstResponder];
}
- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {
}
- (BOOL)canBecomeFirstResponder {
  return YES;
}
- (BOOL)hasText {
  return YES;
}
- (void)insertText:(NSString *)text {
  if ([text isEqual:@"\n"]) {
    [self send:@{@"type" : @"key", @"key" : @"enter"}];
    return;
  }
  [self send:@{@"type" : @"text", @"text" : text}];
}
- (void)deleteBackward {
  [self send:@{@"type" : @"key", @"key" : @"backspace"}];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (!_fingers.count)
    _gestureFingers = 0;
  [_fingers unionSet:touches];
  _gestureFingers = MAX(_gestureFingers, _fingers.count);
  [self touch:touches phase:@"start" down:@YES];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [self touch:touches phase:@"move" down:nil];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [_fingers minusSet:touches];
  if (_fingers.count)
    return;
  [self touch:touches phase:@"end" down:@NO];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches
               withEvent:(UIEvent *)event {
  [_fingers minusSet:touches];
  if (_fingers.count)
    return;
  [self touch:touches phase:@"cancel" down:@NO];
}
- (void)touch:(NSSet<UITouch *> *)touches
        phase:(NSString *)phase
         down:(NSNumber *)down {
  UITouch *touch = touches.anyObject;
  CGPoint p = [touch locationInView:self];
  CGPoint previous = [touch previousLocationInView:self];
  NSMutableDictionary *value = [@{
    @"type" : @"pointer",
    @"x" : @(p.x),
    @"y" : @(p.y),
    @"dx" : @(p.x - previous.x),
    @"dy" : @(p.y - previous.y),
    @"phase" : phase,
    @"count" : @(_gestureFingers)
  } mutableCopy];
  if (down)
    value[@"down"] = down;
  if (self.streamInput && self.streamInput(value))
    return;
  [self send:value];
}
@end
