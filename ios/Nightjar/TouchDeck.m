#import "TouchDeck.h"
#import "TouchSkin.h"
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <math.h>
#include <stdio.h>

static const NSUInteger count = 24;
static NSArray<NSString *> *names(void) {
  return @[
    @"Left stick", @"Right stick",
    @"D-pad",      @"Face buttons",
    @"LB",         @"RB",
    @"LT",         @"RT",
    @"L3",         @"R3",
    @"View",       @"Menu",
    @"Home",       @"Touchpad click",
    @"WASD",       @"Pointer touchpad",
    @"A",          @"B",
    @"X",          @"Y",
    @"D-pad up",   @"D-pad down",
    @"D-pad left", @"D-pad right"
  ];
}
static UIColor *ruby(void) {
  return [UIColor colorWithRed:1 green:117 / 255.0 blue:150 / 255.0 alpha:1];
}
@class NJPadControl;
@interface NJTouchDeck ()
@property(nonatomic, strong) NSArray<NJPadControl *> *controls;
@property(nonatomic, strong) UIView *bar;
@property(nonatomic, weak) UIViewController *presenter;
@property(nonatomic) BOOL editing, landscape, hasOrientation, swapped;
@property(nonatomic) NSUInteger selected;
@property(nonatomic) CGFloat opacity, deadzone;
@property(nonatomic) BOOL floating, perGame;
@property(nonatomic, copy) NSString *beforeEdit;
@property(nonatomic, copy) NSDictionary *beforeOptions;
@property(nonatomic) BOOL beforePerGame;
- (void)reloadLayout;
- (void)refresh;
- (void)inspect:(NSUInteger)control;
- (void)stepBack:(BOOL)stepped;
@end
@interface NJPadControl : UIView
@property(nonatomic, weak) NJTouchDeck *deck;
@property(nonatomic) NSUInteger index;
@property(nonatomic) CGRect box;
@property(nonatomic, strong) CADisplayLink *animation;
@property(nonatomic, strong) UIPinchGestureRecognizer *pinch;
@property(nonatomic, strong) UILongPressGestureRecognizer *hold;
@property(nonatomic) CGPoint editStart;
@property(nonatomic) NjTouchBox editBox;
- (void)redraw;
- (void)stopAnimation;
@end

@implementation NJPadControl
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.opaque = NO;
    self.backgroundColor = UIColor.clearColor;
    self.multipleTouchEnabled = YES;
    self.pinch =
        [[UIPinchGestureRecognizer alloc] initWithTarget:self
                                                  action:@selector(resize:)];
    [self addGestureRecognizer:self.pinch];
    self.hold = [[UILongPressGestureRecognizer alloc]
        initWithTarget:self
                action:@selector(inspect:)];
    [self addGestureRecognizer:self.hold];
  }
  return self;
}
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)event {
  NjTouchBox b = nj_ui_touch_box(self.deck.shell, (uint32_t)self.index);
  CGFloat dx = self.box.size.width * (b.spec.reach - 1) / 2,
          dy = self.box.size.height * (b.spec.reach - 1) / 2;
  return CGRectContainsPoint(CGRectInset(self.box, -dx, -dy), p);
}
- (void)stopAnimation {
  [self.animation invalidate];
  self.animation = nil;
}
- (void)redraw {
  [self setNeedsDisplay];
  NjTouchVisual state = nj_ui_touch_visual(
      self.deck.shell, (uint32_t)self.index, CACurrentMediaTime());
  if (state.animating && !self.animation) {
    self.animation = [CADisplayLink displayLinkWithTarget:self
                                                 selector:@selector(animate:)];
    self.animation.preferredFramesPerSecond =
        self.window.screen.maximumFramesPerSecond ?: 60;
    [self.animation addToRunLoop:NSRunLoop.mainRunLoop
                         forMode:NSRunLoopCommonModes];
  }
}
- (void)animate:(CADisplayLink *)link {
  [self setNeedsDisplay];
  if (!nj_ui_touch_visual(self.deck.shell, (uint32_t)self.index,
                          CACurrentMediaTime())
           .animating)
    [self stopAnimation];
}
- (void)drawRect:(CGRect)rect {
  NJTouchDeck *deck = self.deck;
  if (!deck.shell)
    return;
  NjTouchVisual state = nj_ui_touch_visual(deck.shell, (uint32_t)self.index,
                                           CACurrentMediaTime());
  NjTouchBox b = nj_ui_touch_box(deck.shell, (uint32_t)self.index);
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGContextSaveGState(c);
  // PadControlView's resting alpha brightens when held; opacity zero stays
  // invisible.
  CGFloat alpha = b.spec.opacity / 100.0 * deck.opacity;
  CGFloat held = 0;
  for (int i = 0; i < 4; i++)
    held = MAX(held, state.press[i]);
  if (alpha > 0)
    CGContextSetAlpha(c,
                      alpha + (1 - alpha) * MAX(held, state.active ? .35 : 0));
  else
    CGContextSetAlpha(c, 0);
  nj_draw_touch_control(c, self.index, self.box, state,
                        nj_ui_touch_glyph(deck.shell, -1), deck.swapped,
                        deck.deadzone);
  CGContextRestoreGState(c);
  if (deck.editing && deck.selected == self.index) {
    CGContextSetStrokeColorWithColor(c, ruby().CGColor);
    CGContextSetLineWidth(c, 2);
    CGContextStrokeRect(c, self.box);
  }
}
- (void)inspect:(UILongPressGestureRecognizer *)gesture {
  if (gesture.state == UIGestureRecognizerStateBegan)
    [self.deck inspect:self.index];
}
- (void)resize:(UIPinchGestureRecognizer *)gesture {
  if (gesture.state == UIGestureRecognizerStateBegan) {
    self.deck.selected = self.index;
    self.editBox = nj_ui_touch_box(self.deck.shell, (uint32_t)self.index);
    [self.deck stepBack:YES];
  }
  if (gesture.state == UIGestureRecognizerStateChanged) {
    NjTouchSpec p = self.editBox.spec;
    p.width *= gesture.scale;
    p.height *= gesture.scale;
    nj_ui_touch_config(self.deck.shell, (uint32_t)self.index, p);
    [self.deck refresh];
  }
  if (gesture.state == UIGestureRecognizerStateEnded ||
      gesture.state == UIGestureRecognizerStateCancelled)
    [self.deck stepBack:NO];
}
- (void)touches:(NSSet<UITouch *> *)touches phase:(uint32_t)phase {
  if (self.deck.editing) {
    UITouch *touch = touches.anyObject;
    CGPoint p = [touch locationInView:self.deck];
    if (phase == 0) {
      self.deck.selected = self.index;
      self.editStart = p;
      self.editBox = nj_ui_touch_box(self.deck.shell, (uint32_t)self.index);
      [self.deck refresh];
    } else if (phase == 1) {
      NjTouchSpec spec = self.editBox.spec;
      spec.cx = (self.editBox.x + self.editBox.w / 2 + p.x - self.editStart.x) /
                MAX(1, self.deck.bounds.size.width);
      spec.cy = (self.editBox.y + self.editBox.h / 2 + p.y - self.editStart.y) /
                MAX(1, self.deck.bounds.size.height);
      nj_ui_touch_config(self.deck.shell, (uint32_t)self.index, spec);
      [self.deck stepBack:YES];
      [self.deck refresh];
    } else
      [self.deck stepBack:NO];
    return;
  }
  BOOL accepted = NO;
  for (UITouch *touch in touches) {
    CGPoint p = [touch locationInView:self];
    accepted |= nj_ui_touch_event(
        self.deck.shell, (uint32_t)self.index,
        (uint64_t)(uintptr_t)(__bridge void *)touch, phase,
        p.x - self.box.origin.x, p.y - self.box.origin.y, CACurrentMediaTime());
  }
  if (accepted) {
    [self redraw];
    if (self.deck.inputChanged)
      self.deck.inputChanged();
    if (phase == 0) {
      UISelectionFeedbackGenerator *feedback =
          [UISelectionFeedbackGenerator new];
      [feedback selectionChanged];
    }
  }
}
- (void)touchesBegan:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
  [self touches:t phase:0];
}
- (void)touchesMoved:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
  [self touches:t phase:1];
}
- (void)touchesEnded:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
  [self touches:t phase:2];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
  [self touches:t phase:3];
}
@end

@implementation NJTouchDeck
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.opaque = NO;
    self.backgroundColor = UIColor.clearColor;
    self.hidden = YES;
    self.multipleTouchEnabled = YES;
    _selected = NSNotFound;
    _enabled = [NSUserDefaults.standardUserDefaults
        boolForKey:@"Nightjar.touch.enabled"];
    NSMutableArray *controls = [NSMutableArray array];
    for (NSUInteger i = 0; i < count; i++) {
      NJPadControl *v = [[NJPadControl alloc] initWithFrame:CGRectZero];
      v.deck = self;
      v.index = i;
      v.accessibilityLabel = names()[i];
      v.isAccessibilityElement = YES;
      [self addSubview:v];
      [controls addObject:v];
    }
    _controls = controls;
    [self readOptions];
  }
  return self;
}
- (NSString *)keyForGame:(BOOL)game {
  return [NSString
      stringWithFormat:@"Nightjar.touch.v1.%@.%@",
                       self.landscape ? @"landscape" : @"portrait",
                       game && self.profile.length ? self.profile : @"global"];
}
- (NSString *)currentLayout {
  char *p = nj_ui_touch_save(self.shell);
  NSString *text = p ? [NSString stringWithUTF8String:p] : @"v1";
  nj_string_free(p);
  return text;
}
- (void)readOptions {
  NSDictionary *o = [NSUserDefaults.standardUserDefaults
                        dictionaryForKey:@"Nightjar.touch.options"]
                        ?: @{};
  self.opacity = o[@"opacity"] ? [o[@"opacity"] doubleValue] : .9;
  self.deadzone = o[@"deadzone"] ? [o[@"deadzone"] doubleValue] : .08;
  self.floating = o[@"floating"] ? [o[@"floating"] boolValue] : YES;
  nj_ui_touch_options(self.shell, self.floating, self.deadzone);
}
- (BOOL)autoHide {
  id v = [NSUserDefaults.standardUserDefaults
      dictionaryForKey:@"Nightjar.touch.options"][@"autoHide"];
  return v ? [v boolValue] : YES;
}
- (BOOL)ownPlayer {
  return [[NSUserDefaults.standardUserDefaults
      dictionaryForKey:@"Nightjar.touch.options"][@"ownPlayer"] boolValue];
}
- (void)setOption:(NSString *)key value:(id)value {
  NSMutableDictionary *o =
      [[NSUserDefaults.standardUserDefaults
          dictionaryForKey:@"Nightjar.touch.options"] mutableCopy]
          ?: [NSMutableDictionary dictionary];
  o[key] = value;
  [NSUserDefaults.standardUserDefaults setObject:o
                                          forKey:@"Nightjar.touch.options"];
  [self readOptions];
  [self refresh];
  if (self.changed)
    self.changed();
}
- (void)setShell:(NjUi *)shell {
  _shell = shell;
  [self reloadLayout];
  [self readOptions];
}
- (void)setProfile:(NSString *)profile {
  if ([_profile isEqual:profile])
    return;
  if (self.editing)
    [self finishEditing:NO];
  _profile = [profile copy];
  [self reloadLayout];
}
- (void)reloadLayout {
  if (!self.shell)
    return;
  NSString *text =
      [NSUserDefaults.standardUserDefaults stringForKey:[self keyForGame:YES]];
  self.perGame = self.profile.length && text != nil;
  if (!text)
    text =
        [NSUserDefaults.standardUserDefaults stringForKey:[self keyForGame:NO]];
  if (!nj_ui_touch_load(self.shell, (text ?: @"v1").UTF8String))
    nj_ui_touch_load(self.shell, "v1");
  [self refresh];
}
- (void)setEnabled:(BOOL)enabled {
  _enabled = enabled;
  [NSUserDefaults.standardUserDefaults setBool:enabled
                                        forKey:@"Nightjar.touch.enabled"];
  if (!enabled)
    [self releaseInputs];
  if (self.changed)
    self.changed();
}
- (void)setActive:(BOOL)active {
  if (self.hidden == !active)
    return;
  self.hidden = !active;
  if (!active)
    [self releaseInputs];
  [self refresh];
  if (self.changed)
    self.changed();
}
- (void)releaseInputs {
  nj_ui_touch_release(self.shell);
  for (NJPadControl *v in self.controls) {
    [v stopAnimation];
    [v setNeedsDisplay];
  }
  if (self.inputChanged)
    self.inputChanged();
}
- (void)layoutSubviews {
  [super layoutSubviews];
  BOOL orientation = self.bounds.size.width > self.bounds.size.height;
  if (!self.hasOrientation || orientation != self.landscape) {
    if (self.editing)
      [self finishEditing:NO];
    self.landscape = orientation;
    self.hasOrientation = YES;
    [self reloadLayout];
  }
  nj_ui_touch_resize(self.shell, self.bounds.size.width,
                     self.bounds.size.height);
  for (NJPadControl *v in self.controls) {
    NjTouchBox b = nj_ui_touch_box(self.shell, (uint32_t)v.index);
    CGFloat margin = MAX(17, v.index < 2 ? MIN(b.w, b.h) * .2 + 2 : 0);
    margin = MAX(margin, MAX(b.w, b.h) * (b.spec.reach - 1) / 2);
    v.frame = CGRectMake(b.x - margin, b.y - margin, b.w + margin * 2,
                         b.h + margin * 2);
    v.box = CGRectMake(margin, margin, b.w, b.h);
    v.hidden = b.spec.hidden != 0;
    v.pinch.enabled = v.hold.enabled = self.editing;
    [v setNeedsDisplay];
  }
  CGFloat width = MIN(self.bounds.size.width - 24, 430);
  self.bar.frame =
      CGRectMake((self.bounds.size.width - width) / 2,
                 MAX(8, self.bounds.size.height * .43 - 30), width, 76);
}
- (void)refresh {
  self.swapped = [[self currentLayout] containsString:@"|faces=swapped"];
  [self setNeedsLayout];
  for (NJPadControl *v in self.controls)
    [v setNeedsDisplay];
}
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e {
  if (self.editing)
    return YES;
  for (NJPadControl *v in self.controls)
    if (!v.hidden && [v pointInside:[v convertPoint:p fromView:self]
                          withEvent:e])
      return YES;
  return NO;
}
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
  if (self.hidden || !self.userInteractionEnabled)
    return nil;
  if (self.editing && CGRectContainsPoint(self.bar.frame, p))
    return [self.bar hitTest:[self.bar convertPoint:p fromView:self]
                   withEvent:e];
  NJPadControl *best = nil;
  CGFloat distance = CGFLOAT_MAX;
  for (NJPadControl *v in self.controls.reverseObjectEnumerator) {
    if (v.hidden)
      continue;
    CGPoint local = [v convertPoint:p fromView:self];
    if (![v pointInside:local withEvent:e])
      continue;
    if (CGRectContainsPoint(v.box, local))
      return v;
    CGFloat d =
        hypot((local.x - CGRectGetMidX(v.box)) / MAX(1, v.box.size.width),
              (local.y - CGRectGetMidY(v.box)) / MAX(1, v.box.size.height));
    if (d < distance) {
      distance = d;
      best = v;
    }
  }
  if (best)
    return best;
  return self.editing ? self : nil;
}
- (CGPoint)menuOrigin {
  NjTouchBox b = nj_ui_touch_box(self.shell, 13);
  return CGPointMake(self.bounds.size.width / 2 + 8,
                     MIN(self.bounds.size.height - 48, b.y + b.h + 12));
}
- (void)stepBack:(BOOL)stepped {
  self.bar.alpha = stepped ? .3 : 1;
}
- (UIButton *)button:(NSString *)title action:(SEL)action {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  [b setTitle:title forState:UIControlStateNormal];
  b.tintColor = ruby();
  b.titleLabel.font = [UIFont fontWithName:@"FigtreeLight-SemiBold" size:15]
                          ?: [UIFont systemFontOfSize:15
                                               weight:UIFontWeightSemibold];
  [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
  return b;
}
- (void)beginEditing:(UIViewController *)presenter {
  if (self.editing || !self.shell)
    return;
  self.presenter = presenter;
  self.beforeEdit = [self currentLayout];
  self.beforePerGame = self.perGame;
  self.beforeOptions = [NSUserDefaults.standardUserDefaults
                           dictionaryForKey:@"Nightjar.touch.options"]
                           ?: @{};
  self.editing = YES;
  self.selected = NSNotFound;
  [self releaseInputs];
  self.hidden = NO;
  self.bar = [UIView new];
  self.bar.backgroundColor = [UIColor colorWithRed:11 / 255.0
                                             green:13 / 255.0
                                              blue:18 / 255.0
                                             alpha:.96];
  self.bar.layer.cornerRadius = 16;
  self.bar.layer.borderWidth = 1;
  self.bar.layer.borderColor = [UIColor colorWithWhite:1 alpha:.25].CGColor;
  UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[
    [self button:@"Cancel" action:@selector(cancel)],
    [self button:@"Controls…" action:@selector(chooseControl)],
    [self button:@"Layout…" action:@selector(layoutMenu)],
    [self button:@"Done" action:@selector(done)]
  ]];
  row.distribution = UIStackViewDistributionFillEqually;
  row.frame = CGRectMake(4, 0, MIN(self.bounds.size.width - 24, 430) - 8, 44);
  row.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [self.bar addSubview:row];
  UILabel *hint = [UILabel new];
  hint.text = @"Drag to move · pinch to resize · hold for settings";
  hint.font = [UIFont systemFontOfSize:11];
  hint.textColor = [UIColor colorWithWhite:.85 alpha:1];
  hint.textAlignment = NSTextAlignmentCenter;
  hint.frame = CGRectMake(4, 45, row.frame.size.width, 25);
  hint.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [self.bar addSubview:hint];
  [self addSubview:self.bar];
  [self refresh];
  if (self.changed)
    self.changed();
}
- (void)finishEditing:(BOOL)save {
  if (!self.editing)
    return;
  [self releaseInputs];
  if (save) {
    [NSUserDefaults.standardUserDefaults
        setObject:[self currentLayout]
           forKey:[self keyForGame:self.perGame]];
    if (!self.perGame && self.profile.length)
      [NSUserDefaults.standardUserDefaults
          removeObjectForKey:[self keyForGame:YES]];
  } else {
    nj_ui_touch_load(self.shell, self.beforeEdit.UTF8String);
    self.perGame = self.beforePerGame;
    [NSUserDefaults.standardUserDefaults setObject:self.beforeOptions
                                            forKey:@"Nightjar.touch.options"];
    [self readOptions];
  }
  self.editing = NO;
  [self.bar removeFromSuperview];
  self.bar = nil;
  [self refresh];
  if (self.changed)
    self.changed();
}
- (void)cancel {
  [self finishEditing:NO];
}
- (void)done {
  [self finishEditing:YES];
}
- (UIAlertController *)sheet:(NSString *)title {
  return [UIAlertController
      alertControllerWithTitle:title
                       message:nil
                preferredStyle:UIAlertControllerStyleActionSheet];
}
- (void)show:(UIViewController *)screen {
  UIViewController *current = self.presenter.presentedViewController;
  if (current)
    [current dismissViewControllerAnimated:YES
                                completion:^{
                                  [self.presenter presentViewController:screen
                                                               animated:YES
                                                             completion:nil];
                                }];
  else
    [self.presenter presentViewController:screen animated:YES completion:nil];
}
- (void)present:(UIAlertController *)sheet {
  sheet.popoverPresentationController.sourceView = self.bar ?: self;
  sheet.popoverPresentationController.sourceRect =
      self.bar ? self.bar.bounds
               : CGRectMake(self.bounds.size.width / 2,
                            self.bounds.size.height / 2, 1, 1);
  [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel"
                                            style:UIAlertActionStyleCancel
                                          handler:nil]];
  [self show:sheet];
}
- (void)chooseControl {
  UIAlertController *sheet = [self sheet:@"Controls"];
  for (NSUInteger i = 0; i < count; i++) {
    if (i == 14 || i == 15)
      continue;
    BOOL hidden = nj_ui_touch_box(self.shell, (uint32_t)i).spec.hidden;
    NSString *title = [NSString
        stringWithFormat:@"%@%@", hidden ? @"Show " : @"", names()[i]];
    [sheet
        addAction:[UIAlertAction
                      actionWithTitle:title
                                style:UIAlertActionStyleDefault
                              handler:^(UIAlertAction *a) {
                                if (hidden) {
                                  NjTouchSpec p =
                                      nj_ui_touch_box(self.shell, (uint32_t)i)
                                          .spec;
                                  p.hidden = 0;
                                  nj_ui_touch_config(self.shell, (uint32_t)i,
                                                     p);
                                  if (i >= 16 && i <= 19) {
                                    NjTouchSpec parent =
                                        nj_ui_touch_box(self.shell, 3).spec;
                                    parent.hidden = 1;
                                    nj_ui_touch_config(self.shell, 3, parent);
                                  }
                                  if (i >= 20) {
                                    NjTouchSpec parent =
                                        nj_ui_touch_box(self.shell, 2).spec;
                                    parent.hidden = 1;
                                    nj_ui_touch_config(self.shell, 2, parent);
                                  }
                                }
                                self.selected = i;
                                [self refresh];
                                dispatch_async(dispatch_get_main_queue(), ^{
                                  [self inspect:i];
                                });
                              }]];
  }
  [self present:sheet];
}
- (void)number:(NSString *)title
         value:(CGFloat)value
       changed:(void (^)(CGFloat))changed {
  UIAlertController *alert =
      [UIAlertController alertControllerWithTitle:title
                                          message:nil
                                   preferredStyle:UIAlertControllerStyleAlert];
  [alert addTextFieldWithConfigurationHandler:^(UITextField *f) {
    f.keyboardType = UIKeyboardTypeDecimalPad;
    f.text = [NSString stringWithFormat:@"%.1f", value];
  }];
  [alert addAction:[UIAlertAction actionWithTitle:@"Cancel"
                                            style:UIAlertActionStyleCancel
                                          handler:nil]];
  [alert addAction:[UIAlertAction
                       actionWithTitle:@"Apply"
                                 style:UIAlertActionStyleDefault
                               handler:^(UIAlertAction *a) {
                                 NSScanner *scan = [NSScanner
                                     scannerWithString:alert.textFields
                                                           .firstObject.text];
                                 double v;
                                 if ([scan scanDouble:&v] && scan.isAtEnd &&
                                     isfinite(v)) {
                                   changed(v);
                                   [self refresh];
                                 }
                               }]];
  [self show:alert];
}
- (void)inspect:(NSUInteger)i {
  self.selected = i;
  [self refresh];
  UIAlertController *sheet = [self sheet:names()[i]];
  for (NSUInteger property = 0; property < 4; property++) {
    NSString *title =
        @[ @"Width (%)", @"Height (%)", @"Opacity (%)",
           @"Touch area (%)" ][property];
    [sheet addAction:[UIAlertAction
                         actionWithTitle:title
                                   style:UIAlertActionStyleDefault
                                 handler:^(UIAlertAction *a) {
                                   NjTouchSpec p =
                                       nj_ui_touch_box(self.shell, (uint32_t)i)
                                           .spec;
                                   CGFloat value =
                                       property == 0   ? p.width * 100
                                       : property == 1 ? p.height * 100
                                       : property == 2 ? p.opacity
                                                       : p.reach * 100;
                                   dispatch_async(dispatch_get_main_queue(), ^{
                                     [self number:title
                                            value:value
                                          changed:^(CGFloat value) {
                                            NjTouchSpec q =
                                                nj_ui_touch_box(self.shell,
                                                                (uint32_t)i)
                                                    .spec;
                                            if (property == 0)
                                              q.width = value / 100;
                                            else if (property == 1)
                                              q.height = value / 100;
                                            else if (property == 2)
                                              q.opacity = value;
                                            else
                                              q.reach = value / 100;
                                            nj_ui_touch_config(self.shell,
                                                               (uint32_t)i, q);
                                          }];
                                   });
                                 }]];
  }

  [sheet addAction:[UIAlertAction
                       actionWithTitle:@"Reset this control"
                                 style:UIAlertActionStyleDefault
                               handler:^(UIAlertAction *a) {
                                 nj_ui_touch_config(
                                     self.shell, (uint32_t)i,
                                     (NjTouchSpec){NAN, NAN, 1, 1, 100, 1, 0});
                                 [self refresh];
                               }]];
  [sheet
      addAction:[UIAlertAction
                    actionWithTitle:@"Hide"
                              style:UIAlertActionStyleDestructive
                            handler:^(UIAlertAction *a) {
                              NjTouchSpec p =
                                  nj_ui_touch_box(self.shell, (uint32_t)i).spec;
                              p.hidden = 1;
                              nj_ui_touch_config(self.shell, (uint32_t)i, p);
                              [self refresh];
                            }]];
  [self present:sheet];
}
- (void)layoutMenu {
  UIAlertController *sheet = [self sheet:@"Controller layout"];
  [sheet
      addAction:[UIAlertAction actionWithTitle:@"Default layout"
                                         style:UIAlertActionStyleDefault
                                       handler:^(UIAlertAction *a) {
                                         nj_ui_touch_preset(self.shell, false);
                                         [self refresh];
                                       }]];
  [sheet
      addAction:[UIAlertAction actionWithTitle:@"Minimal layout"
                                         style:UIAlertActionStyleDefault
                                       handler:^(UIAlertAction *a) {
                                         nj_ui_touch_preset(self.shell, true);
                                         [self refresh];
                                       }]];
  for (int i = 0; i < 3; i++)
    [sheet addAction:[UIAlertAction actionWithTitle:@[
             @"Xbox glyphs", @"PlayStation glyphs", @"Nintendo glyphs"
           ][i]
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
                                              nj_ui_touch_glyph(self.shell, i);
                                              [self refresh];
                                            }]];
  [sheet addAction:[UIAlertAction
                       actionWithTitle:self.floating ? @"Use fixed sticks"
                                                     : @"Use floating sticks"
                                 style:UIAlertActionStyleDefault
                               handler:^(UIAlertAction *a) {
                                 [self setOption:@"floating"
                                           value:@(!self.floating)];
                               }]];
  [sheet addAction:[UIAlertAction
                       actionWithTitle:@"Stick deadzone (%)"
                                 style:UIAlertActionStyleDefault
                               handler:^(UIAlertAction *a) {
                                 dispatch_async(dispatch_get_main_queue(), ^{
                                   [self number:@"Stick deadzone (0–30%)"
                                          value:self.deadzone * 100
                                        changed:^(CGFloat v) {
                                          [self setOption:@"deadzone"
                                                    value:@(MAX(0, MIN(30, v)) /
                                                            100)];
                                        }];
                                 });
                               }]];
  [sheet addAction:[UIAlertAction
                       actionWithTitle:@"All controls opacity (%)"
                                 style:UIAlertActionStyleDefault
                               handler:^(UIAlertAction *a) {
                                 dispatch_async(dispatch_get_main_queue(), ^{
                                   [self number:@"All controls opacity (0–100%)"
                                          value:self.opacity * 100
                                        changed:^(CGFloat v) {
                                          [self
                                              setOption:@"opacity"
                                                  value:@(MAX(0, MIN(100, v)) /
                                                          100)];
                                        }];
                                 });
                               }]];
  if (self.profile.length)
    [sheet
        addAction:[UIAlertAction
                      actionWithTitle:self.perGame ? @"Save for all games"
                                                   : @"Save only for this game"
                                style:UIAlertActionStyleDefault
                              handler:^(UIAlertAction *a) {
                                self.perGame = !self.perGame;
                              }]];
  [sheet addAction:[UIAlertAction
                       actionWithTitle:
                           self.autoHide
                               ? @"Keep visible with a physical controller"
                               : @"Hide with a physical controller"
                                 style:UIAlertActionStyleDefault
                               handler:^(UIAlertAction *a) {
                                 [self setOption:@"autoHide"
                                           value:@(!self.autoHide)];
                               }]];
  [sheet addAction:[UIAlertAction
                       actionWithTitle:self.ownPlayer ? @"Share player 1"
                                                      : @"Use a separate player"
                                 style:UIAlertActionStyleDefault
                               handler:^(UIAlertAction *a) {
                                 [self setOption:@"ownPlayer"
                                           value:@(!self.ownPlayer)];
                               }]];
  [sheet addAction:
             [UIAlertAction
                 actionWithTitle:@"Export layout"
                           style:UIAlertActionStyleDefault
                         handler:^(UIAlertAction *a) {
                           NSString *text = [self currentLayout];
                           NSURL *file = [NSURL
                               fileURLWithPath:
                                   [NSTemporaryDirectory()
                                       stringByAppendingPathComponent:
                                           [NSString
                                               stringWithFormat:
                                                   @"Nightjar-%@.nightjar-pad",
                                                   NSUUID.UUID.UUIDString]]];
                           if (![text writeToURL:file
                                      atomically:YES
                                        encoding:NSUTF8StringEncoding
                                           error:nil])
                             return;
                           dispatch_async(dispatch_get_main_queue(), ^{
                             UIActivityViewController *share =
                                 [[UIActivityViewController alloc]
                                     initWithActivityItems:@[ file ]
                                     applicationActivities:nil];
                             share.popoverPresentationController.sourceView =
                                 self.bar;
                             share.completionWithItemsHandler =
                                 ^(UIActivityType activity, BOOL completed,
                                   NSArray *items, NSError *error) {
                                   [NSFileManager.defaultManager
                                       removeItemAtURL:file
                                                 error:nil];
                                 };
                             [self show:share];
                           });
                         }]];
  [sheet addAction:[UIAlertAction
                       actionWithTitle:@"Import layout"
                                 style:UIAlertActionStyleDefault
                               handler:^(UIAlertAction *a) {
                                 dispatch_async(dispatch_get_main_queue(), ^{
                                   UIDocumentPickerViewController *picker =
                                       [[UIDocumentPickerViewController alloc]
                                           initForOpeningContentTypes:@[
                                             UTTypePlainText, UTTypeData
                                           ]
                                                               asCopy:YES];
                                   picker.delegate = self;
                                   [self show:picker];
                                 });
                               }]];
  [self present:sheet];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
  NSURL *url = urls.firstObject;
  if (!url)
    return;
  BOOL access = [url startAccessingSecurityScopedResource];
  NSNumber *size = nil;
  [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
  NSString *text = size && size.unsignedLongLongValue > 0 &&
                           size.unsignedLongLongValue <= 65536
                       ? [NSString stringWithContentsOfURL:url
                                                  encoding:NSUTF8StringEncoding
                                                     error:nil]
                       : nil;
  if (access)
    [url stopAccessingSecurityScopedResource];
  if (text &&
      nj_ui_touch_load(
          self.shell, [text stringByTrimmingCharactersInSet:
                                NSCharacterSet.whitespaceAndNewlineCharacterSet]
                          .UTF8String)) {
    [self refresh];
    return;
  }
  UIAlertController *alert = [UIAlertController
      alertControllerWithTitle:@"Layout could not be imported"
                       message:
                           @"Choose a Nightjar PadLayout v1/v2 text layout, up "
                           @"to 64 KiB. Keyboard, pointer-touchpad and Steam "
                           @"Controller extensions are not available in this "
                           @"iOS adapter yet."
                preferredStyle:UIAlertControllerStyleAlert];
  [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                            style:UIAlertActionStyleDefault
                                          handler:nil]];
  [self show:alert];
}
- (void)runSmokeWithPressedPreview:(BOOL)pressed {
  [self layoutIfNeeded];
  CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
  NjTouchBox f = nj_ui_touch_box(self.shell, 3),
             s = nj_ui_touch_box(self.shell, 0);
  nj_ui_touch_release(self.shell);
  nj_ui_touch_event(self.shell, 0, 1, 0, s.w / 2, s.h / 2, 1);
  nj_ui_touch_event(self.shell, 0, 1, 1, s.w * .8, s.h / 2, 1.1);
  nj_ui_touch_event(self.shell, 3, 2, 0, f.w * .5, f.h * .78, 1.1);
  nj_ui_touch_event(self.shell, 6, 3, 0, 30, 24, 1.1);
  NjUiPadReport report = nj_ui_touch_report(self.shell);
  BOOL valid = [UIFont fontWithName:@"FigtreeLight-SemiBold" size:16] != nil &&
               (report.buttons & 0x1000) && report.lt == 255 &&
               report.lx > 30000;
  nj_ui_touch_event(self.shell, 3, 2, 2, f.w * .5, f.h * .78, 1.2);
  report = nj_ui_touch_report(self.shell);
  valid &= !(report.buttons & 0x1000) && report.lt == 255 && report.lx > 30000;
  nj_ui_touch_release(self.shell);
  report = nj_ui_touch_report(self.shell);
  valid &= !report.buttons && !report.lt && !report.lx;
  NSString *original = [self currentLayout];
  NjTouchSpec spec = s.spec;
  spec.cx = .25;
  spec.cy = .7;
  spec.opacity = 65;
  nj_ui_touch_config(self.shell, 0, spec);
  NSString *edited = [self currentLayout];
  valid &= nj_ui_touch_load(self.shell, edited.UTF8String);
  NjTouchSpec restored = nj_ui_touch_box(self.shell, 0).spec;
  valid &= fabs(restored.cx - .25) < .001 && restored.opacity == 65;
  nj_ui_touch_load(self.shell, original.UTF8String);
  // Exercise the real editor transaction, not just its wire codec.
  [self beginEditing:self.window.rootViewController];
  nj_ui_touch_config(self.shell, 0, spec);
  [self finishEditing:NO];
  valid &= [[self currentLayout] isEqualToString:original];
  [self beginEditing:self.window.rootViewController];
  nj_ui_touch_config(self.shell, 0, spec);
  NSString *saved = [self currentLayout];
  [self finishEditing:YES];
  [self reloadLayout];
  valid &= [[self currentLayout] isEqualToString:saved];
  [NSUserDefaults.standardUserDefaults setObject:original
                                          forKey:[self keyForGame:NO]];
  [self reloadLayout];
  if (pressed) {
    nj_ui_touch_event(self.shell, 0, 4, 0, s.w / 2, s.h / 2,
                      CACurrentMediaTime());
    nj_ui_touch_event(self.shell, 0, 4, 1, s.w * .8, s.h / 2,
                      CACurrentMediaTime());
    nj_ui_touch_event(self.shell, 3, 5, 0, f.w * .64, f.h * .64,
                      CACurrentMediaTime());
    nj_ui_touch_event(self.shell, 6, 6, 0, 30, 24, CACurrentMediaTime());
  }
  [self refresh];
  fprintf(stderr,
          "NJ_TOUCH_SMOKE passed=%d multi=1 release=1 layout_roundtrip=1 "
          "editor_save_cancel=1 figtree=1 width=%.0f height=%.0f\n",
          valid, w, h);
  fflush(stderr);
}
@end
