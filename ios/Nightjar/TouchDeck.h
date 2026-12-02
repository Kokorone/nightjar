#import "Bridge.h"
#import <UIKit/UIKit.h>

// iOS adapter for Nightjar's PadLayout / PadSkin70, not a system virtual
// gamepad.
@interface NJTouchDeck : UIView <UIDocumentPickerDelegate>
@property(nonatomic) NjUi *shell;
@property(nonatomic, copy) NSString *profile;
@property(nonatomic) BOOL enabled;
@property(nonatomic, readonly) BOOL editing;
@property(nonatomic, readonly) BOOL autoHide;
@property(nonatomic, readonly) BOOL ownPlayer;
@property(nonatomic, copy) void (^changed)(void);
@property(nonatomic, copy) void (^inputChanged)(void);
- (void)setActive:(BOOL)active;
- (void)releaseInputs;
- (void)beginEditing:(UIViewController *)presenter;
- (void)finishEditing:(BOOL)save;
- (CGPoint)menuOrigin;
- (void)runSmokeWithPressedPreview:(BOOL)pressed;
@end
