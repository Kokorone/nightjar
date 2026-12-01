#import <MetalKit/MetalKit.h>
#import "Bridge.h"

@interface NJLauncherView : MTKView <MTKViewDelegate,UIKeyInput>
@property(nonatomic) NjUi *shell;
@property(nonatomic,copy) void (^actions)(NSDictionary *);
@property(nonatomic,copy) BOOL (^streamInput)(NSDictionary *);
- (void)send:(NSDictionary *)value;
@end
