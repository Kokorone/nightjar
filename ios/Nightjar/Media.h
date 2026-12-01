#import <UIKit/UIKit.h>
#import "Bridge.h"

@interface NJMedia : NSObject
@property(nonatomic, strong, readonly) UIView *videoView;
@property(nonatomic,copy) void (^microphonePacket)(NSData *);
+ (uint32_t)supportedFormats;
- (void)applySettings:(NSDictionary *)settings;
- (void)setMuted:(BOOL)muted;
- (void)setMicrophoneEnabled:(BOOL)enabled;
- (int)setupVideo:(uint32_t)format width:(int)width height:(int)height;
- (int)video:(const uint8_t *)bytes length:(size_t)length;
- (int)setupAudio:(uint32_t)rate channels:(uint8_t)channels streams:(uint8_t)streams
          coupled:(uint8_t)coupled mapping:(const uint8_t *)mapping samples:(uint32_t)samples;
- (void)audio:(const uint8_t *)bytes length:(size_t)length;
- (void)stop;
@end
