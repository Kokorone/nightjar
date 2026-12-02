#import "ShellController.h"
#import "Keyboard.h"
#import "LauncherView.h"
#import "Media.h"
#import "PadMerge.h"
#import "QuitRequest.h"
#import "TouchDeck.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreHaptics/CoreHaptics.h>
#import <GameController/GameController.h>
#include <TargetConditionals.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <stdatomic.h>
#include <stdio.h>
#include <sys/socket.h>
#include <unistd.h>

@interface NJRootController () <NSNetServiceBrowserDelegate,
                                NSNetServiceDelegate, UIDocumentPickerDelegate,
                                UITextFieldDelegate> {
  _Atomic(bool) _cancelRequested;
  NJQuitRequest _quitRequest;
}
@property(nonatomic) NjBridge *bridge;
@property(nonatomic, strong) NJMedia *media;
@property(nonatomic, strong) NJLauncherView *launcher;
@property(nonatomic, strong) dispatch_queue_t worker;
@property(nonatomic, strong) NSNetServiceBrowser *browser;
@property(nonatomic, strong) NSMutableArray *services;
@property(nonatomic, strong) NSDictionary *launchPlan;
@property(nonatomic, strong) UIButton *menu;
@property(nonatomic, strong) UILabel *status;
@property(nonatomic, strong) UITextField *keyboard;
@property(nonatomic, strong) NJTouchDeck *touchDeck;
@property(nonatomic) BOOL physicalConnected;
@property(nonatomic) uint16_t sentControllerMask;
#if TARGET_OS_SIMULATOR
@property(nonatomic) BOOL controllerSmokeStarted;
#endif
@property(nonatomic, strong) CADisplayLink *controllers;
@property(nonatomic, strong) NSTimer *statistics;
@property(nonatomic, copy) NSString *directory;
@property(nonatomic, copy) NSString *downloads;
@property(nonatomic) BOOL running;
@property(nonatomic) BOOL menuOpen;
@property(nonatomic) BOOL stopping;
@property(nonatomic) BOOL userStopped;
@property(nonatomic) NSUInteger attempts;
@property(nonatomic) uint32_t lastButtons;
@property(nonatomic) uint64_t lastFrames;
@property(nonatomic) CFTimeInterval lastStatsTime;
@property(nonatomic) CFTimeInterval touchTime;
@property(nonatomic) CGFloat touchDistance;
@property(nonatomic) uint64_t uploadHost;
@property(nonatomic, strong)
    NSMutableDictionary<NSNumber *, CHHapticEngine *> *hapticEngines;
@property(nonatomic, strong)
    NSMutableDictionary<NSNumber *, id<CHHapticPatternPlayer>> *hapticPlayers;
- (void)handleEngine:(NSDictionary *)event;
- (void)syncTouchControls;

@end

static NJRootController *root(void *c) {
  return (__bridge NJRootController *)c;
}
static int32_t setupVideo(void *c, uint32_t f, int32_t w, int32_t h) {
  return [root(c).media setupVideo:f width:w height:h];
}
static int32_t submitVideo(void *c, const uint8_t *p, size_t n) {
  return [root(c).media video:p length:n];
}
static int32_t setupAudio(void *c, uint32_t rate, uint8_t ch, uint8_t streams,
                          uint8_t coupled, const uint8_t *map,
                          uint32_t samples) {
  return [root(c).media setupAudio:rate
                          channels:ch
                           streams:streams
                           coupled:coupled
                           mapping:map
                           samples:samples];
}
static void submitAudio(void *c, const uint8_t *p, size_t n) {
  [root(c).media audio:p length:n];
}
static void stopMedia(void *c) { [root(c).media stop]; }
static void engineEvent(void *c, const char *text) {
  NSDictionary *e = [NSJSONSerialization
      JSONObjectWithData:[[NSString stringWithUTF8String:text]
                             dataUsingEncoding:NSUTF8StringEncoding]
                 options:0
                   error:nil];
  dispatch_async(dispatch_get_main_queue(), ^{
    [root(c) handleEngine:e];
  });
}

@implementation NJRootController
- (BOOL)prefersStatusBarHidden {
  return YES;
}
#if TARGET_OS_SIMULATOR
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
  return self.controllerSmokeStarted ? UIInterfaceOrientationMaskLandscapeRight
                                     : [super supportedInterfaceOrientations];
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  NSArray *args = NSProcessInfo.processInfo.arguments;
  if (!self.controllerSmokeStarted &&
      [args containsObject:@"--test-touch-controls"]) {
    self.controllerSmokeStarted = YES;
    [self setNeedsUpdateOfSupportedInterfaceOrientations];
    UIWindowScene *scene = self.view.window.windowScene;
    [scene
        requestGeometryUpdateWithPreferences:
            [[UIWindowSceneGeometryPreferencesIOS alloc]
                initWithInterfaceOrientations:
                    UIInterfaceOrientationMaskLandscapeRight]
                                errorHandler:^(NSError *error) {
                                  NSLog(@"Touch preview rotation: %@", error);
                                }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{
                     [self tryTouchSmoke:0];
                   });
  }
}
- (void)tryTouchSmoke:(NSUInteger)attempt {
  if (self.view.bounds.size.width <= self.view.bounds.size.height) {
    if (attempt >= 24) {
      fprintf(stderr, "NJ_TOUCH_SMOKE passed=0 rotation_failed=1\n");
      fflush(stderr);
      return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2),
                   dispatch_get_main_queue(), ^{
                     [self tryTouchSmoke:attempt + 1];
                   });
    return;
  }
  [self.launcher send:@{@"type" : @"stream", @"running" : @YES}];
  [self.touchDeck setActive:YES];
  [self.view layoutIfNeeded];
  [self.touchDeck layoutIfNeeded];
  [self actions:@{
    @"menu" : @NO,
    @"actions" : @[ @{@"action" : @"edit_touch_controls"} ]
  }];
  BOOL editor = self.touchDeck.editing;
  [self.touchDeck finishEditing:NO];
  if (!editor) {
    fprintf(stderr, "NJ_TOUCH_SMOKE passed=0 editor_route=0\n");
    fflush(stderr);
    return;
  }
  [self.touchDeck
      runSmokeWithPressedPreview:[NSProcessInfo.processInfo.arguments
                                     containsObject:@"--pressed-preview"]];
}
#endif
- (BOOL)prefersHomeIndicatorAutoHidden {
  return self.running;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  // Poll profile objects ourselves for both the host and the original launcher.
  self.controllerUserInteractionEnabled = NO;
  atomic_init(&_cancelRequested, false);
  self.view.backgroundColor = [UIColor colorWithWhite:0.025 alpha:1];
  self.worker = dispatch_queue_create("Nightjar.engine-operations",
                                      DISPATCH_QUEUE_SERIAL);
  self.media = [NJMedia new];
  NjCallbacks callbacks = {
      (__bridge void *)self, setupVideo, submitVideo, setupAudio,
      submitAudio,           stopMedia,  engineEvent};
  self.bridge = nj_new(callbacks);
  NSURL *support = [NSFileManager.defaultManager
                       URLsForDirectory:NSApplicationSupportDirectory
                              inDomains:NSUserDomainMask]
                       .firstObject;
  self.directory = [support.path stringByAppendingPathComponent:@"Nightjar"];
  [NSFileManager.defaultManager createDirectoryAtPath:self.directory
                          withIntermediateDirectories:YES
                                           attributes:nil
                                                error:nil];
  [[NSURL fileURLWithPath:self.directory]
      setResourceValue:@YES
                forKey:NSURLIsExcludedFromBackupKey
                 error:nil];
  NSString *documents =
      [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                           inDomains:NSUserDomainMask]
          .firstObject.path;
  self.downloads = [documents stringByAppendingPathComponent:@"Downloads"];
  [NSFileManager.defaultManager createDirectoryAtPath:self.downloads
                          withIntermediateDirectories:YES
                                           attributes:nil
                                                error:nil];
  self.media.videoView.frame = self.view.bounds;
  self.media.videoView.autoresizingMask =
      UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self.view addSubview:self.media.videoView];
  self.launcher =
      [[NJLauncherView alloc] initWithFrame:self.view.bounds
                                     device:MTLCreateSystemDefaultDevice()];
  self.launcher.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:self.launcher];
  [NSLayoutConstraint activateConstraints:@[
    [self.launcher.leadingAnchor
        constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor],
    [self.launcher.trailingAnchor
        constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor],
    [self.launcher.topAnchor
        constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
    [self.launcher.bottomAnchor
        constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor]
  ]];
  self.launcher.shell = nj_ui_new(self.directory.UTF8String);
  self.touchDeck = [[NJTouchDeck alloc] initWithFrame:CGRectZero];
  self.touchDeck.shell = self.launcher.shell;
  [self.view addSubview:self.touchDeck];
  __weak NJRootController *weak = self;
  self.touchDeck.changed = ^{
    [weak syncTouchControls];
    [weak.view setNeedsLayout];
  };
  self.touchDeck.inputChanged = ^{
    [weak pollControllers];
  };
  self.launcher.actions = ^(NSDictionary *f) {
    [weak actions:f];
  };
  self.launcher.streamInput = ^BOOL(NSDictionary *v) {
    return [weak streamInput:v];
  };
  [self.launcher
      send:@{@"type" : @"languages", @"values" : NSLocale.preferredLanguages}];
  [self.launcher send:@{@"type" : @"downloads", @"directory" : self.downloads}];
  [self.launcher send:@{
    @"type" : @"appearance",
    @"light" :
        @(self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleLight)
  }];
  UIScreen *screen = UIScreen.mainScreen;
  [self.launcher send:@{
    @"type" : @"display",
    @"width" :
        @(MAX(screen.nativeBounds.size.width, screen.nativeBounds.size.height)),
    @"height" :
        @(MIN(screen.nativeBounds.size.width, screen.nativeBounds.size.height)),
    @"hz" : @(screen.maximumFramesPerSecond),
    @"hdr" : @(([NJMedia supportedFormats] & 0x200) != 0)
  }];
  NSString *oldHost =
      [NSUserDefaults.standardUserDefaults stringForKey:@"host"];
  if (oldHost.length)
    [self.launcher send:@{
      @"type" : @"host",
      @"address" : oldHost,
      @"port" : @([[NSUserDefaults.standardUserDefaults stringForKey:@"port"]
                      integerValue]
                      ?: 47989),
      @"name" : oldHost
    }];
  self.menu = [UIButton buttonWithType:UIButtonTypeSystem];
  [self.menu setTitle:@"•••" forState:UIControlStateNormal];
  self.menu.backgroundColor = [UIColor colorWithWhite:0.04 alpha:0.8];
  self.menu.layer.cornerRadius = 12;
  self.menu.tintColor = UIColor.whiteColor;
  [self.menu addTarget:self
                action:@selector(openMenu)
      forControlEvents:UIControlEventTouchUpInside];
  self.menu.hidden = YES;
  [self.view addSubview:self.menu];
  self.status = [UILabel new];
  self.status.textColor = UIColor.whiteColor;
  self.status.textAlignment = NSTextAlignmentCenter;
  self.status.numberOfLines = 0;
  self.status.hidden = YES;
  self.status.backgroundColor = [UIColor colorWithWhite:0.03 alpha:0.9];
  self.status.layer.cornerRadius = 12;
  self.status.clipsToBounds = YES;
  [self.view addSubview:self.status];
  self.keyboard = [UITextField new];
  self.keyboard.borderStyle = UITextBorderStyleRoundedRect;
  self.keyboard.placeholder = @"Type on your PC";
  self.keyboard.autocorrectionType = UITextAutocorrectionTypeNo;
  self.keyboard.autocapitalizationType = UITextAutocapitalizationTypeNone;
  self.keyboard.hidden = YES;
  self.keyboard.delegate = self;
  [self.keyboard addTarget:self
                    action:@selector(typed:)
          forControlEvents:UIControlEventEditingChanged];
  [self.view addSubview:self.keyboard];
  self.services = [NSMutableArray array];
  self.controllers =
      [CADisplayLink displayLinkWithTarget:self
                                  selector:@selector(pollControllers)];
  self.controllers.preferredFramesPerSecond = 60;
  [self.controllers addToRunLoop:NSRunLoop.mainRunLoop
                         forMode:NSRunLoopCommonModes];
  self.statistics = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                     target:self
                                                   selector:@selector(readStats)
                                                   userInfo:nil
                                                    repeats:YES];
  self.media.microphonePacket = ^(NSData *packet) {
    NJRootController *s = weak;
    if (!s || !s.running || s.stopping)
      return;
    NSMutableArray *bytes = [NSMutableArray arrayWithCapacity:packet.length];
    const uint8_t *p = packet.bytes;
    for (NSUInteger i = 0; i < packet.length; i++)
      [bytes addObject:@(p[i])];
    dispatch_async(s.worker, ^{
      if (!atomic_load(&s->_cancelRequested))
        [s request:@{@"op" : @"microphone", @"bytes" : bytes}];
    });
  };
  [NSNotificationCenter.defaultCenter
      addObserver:self
         selector:@selector(background)
             name:UIApplicationDidEnterBackgroundNotification
           object:nil];
  [NSNotificationCenter.defaultCenter
      addObserver:self
         selector:@selector(audioInterrupted:)
             name:AVAudioSessionInterruptionNotification
           object:nil];
  [self setupHardwareInput];
}
- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  CGRect safe =
      UIEdgeInsetsInsetRect(self.view.bounds, self.view.safeAreaInsets);
  self.touchDeck.frame = safe;
  [self.touchDeck layoutIfNeeded];
  CGPoint menu = (!self.touchDeck.hidden && !self.menuOpen)
                     ? [self.touchDeck menuOrigin]
                     : CGPointMake(safe.size.width - 50, 8);
  self.menu.frame =
      CGRectMake(safe.origin.x + menu.x, safe.origin.y + menu.y, 42, 36);
  self.status.frame =
      CGRectMake(CGRectGetMidX(safe) - 160, CGRectGetMidY(safe) - 40, 320, 80);
  self.keyboard.frame = CGRectMake(safe.origin.x + 12, safe.origin.y + 55,
                                   MIN(safe.size.width - 24, 500), 44);
}
- (NSDictionary *)request:(NSDictionary *)v {
  NSString *j = [[NSString alloc]
      initWithData:[NSJSONSerialization dataWithJSONObject:v
                                                   options:0
                                                     error:nil]
          encoding:NSUTF8StringEncoding];
  char *p = nj_request(self.bridge, j.UTF8String);
  NSData *data = [NSData dataWithBytes:p length:strlen(p)];
  nj_string_free(p);
  return [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
}
- (void)input:(NSDictionary *)v {
  NSString *j = [[NSString alloc]
      initWithData:[NSJSONSerialization dataWithJSONObject:v
                                                   options:0
                                                     error:nil]
          encoding:NSUTF8StringEncoding];
  nj_input(self.bridge, j.UTF8String);
}
- (void)message:(NSString *)title body:(NSString *)body {
  if (self.running) {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:title ?: @"Nightjar"
                         message:body ?: @"Request failed"
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                              style:UIAlertActionStyleDefault
                                            handler:nil]];
    if (!self.presentedViewController)
      [self presentViewController:alert animated:YES completion:nil];
    return;
  }
  [self.launcher send:@{
    @"type" : @"message",
    @"title" : title ?: @"Nightjar",
    @"body" : body ?: @"Request failed"
  }];
}
- (void)actions:(NSDictionary *)frame {
  if ([frame[@"menu"] boolValue] && !self.menuOpen) {
    NSUInteger count = MIN(16, GCController.controllers.count);
    uint16_t mask = count >= 16 ? 0xffff : (1 << count) - 1;
    for (NSUInteger i = 0; i < count; i++)
      nj_controller(self.bridge, i, mask, 0, 0, 0, 0, 0, 0, 0);
    nj_button(self.bridge, 1, false);
    nj_button(self.bridge, 3, false);
  }
  self.menuOpen = [frame[@"menu"] boolValue];
  if ([frame[@"copy"] isKindOfClass:NSString.class])
    UIPasteboard.generalPasteboard.string = frame[@"copy"];
  for (NSString *url in frame[@"urls"])
    [self openURL:url];
  for (NSDictionary *a in frame[@"actions"]) {
    NSString *s = a[@"action"];
    if ([s isEqual:@"message"]) {
      [self message:a[@"title"] body:a[@"body"]];
    } else if ([s isEqual:@"shortcut"]) {
      [self input:@{@"kind" : @"shortcut", @"keys" : a[@"keys"]}];
    } else if ([s isEqual:@"host_menu"]) {
      [self input:@{
        @"kind" : @"shortcut",
        @"keys" : @[ @"CTRL", @"ALT", @"SHIFT", @"Q" ]
      }];
    } else if ([s isEqual:@"disconnect_shortcuts"]) {
      [self stopThen:^{
        [self.launcher send:@{@"type" : @"shortcuts"}];
      }];
    } else if ([s isEqual:@"launch"]) {
      self.attempts = 0;
      [self start:a];
    } else if ([s isEqual:@"discover"])
      [self discover];
    else if ([s isEqual:@"url"])
      [self openURL:a[@"url"]];
    else if ([s isEqual:@"paste_host"]) {
      NSString *t = UIPasteboard.generalPasteboard.string;
      if (t.length)
        [self.launcher send:@{
          @"type" : @"host",
          @"address" : t,
          @"name" : t,
          @"port" : @47989
        }];
    } else if ([s isEqual:@"disconnect"])
      [self disconnect];
    else if ([s isEqual:@"reconnect"]) {
      NSDictionary *p = self.launchPlan;
      [self stopThen:^{
        [self start:p];
      }];
    } else if ([s isEqual:@"disconnect_settings"])
      [self stopThen:^{
        [self.launcher send:@{@"type" : @"settings"}];
      }];
    else if ([s isEqual:@"keyboard"]) {
      self.keyboard.hidden = !self.keyboard.hidden;
      if (!self.keyboard.hidden)
        [self.keyboard becomeFirstResponder];
      else
        [self.keyboard resignFirstResponder];
    } else if ([s isEqual:@"touch_controls"])
      [self toggleTouchControls];
    else if ([s isEqual:@"edit_touch_controls"]) {
      [self.keyboard resignFirstResponder];
      self.keyboard.hidden = YES;
      [self.touchDeck beginEditing:self];
    } else if ([s isEqual:@"mute"])
      [self.media setMuted:[a[@"value"] boolValue]];
    else if ([s isEqual:@"microphone"])
      [self.media setMicrophoneEnabled:[a[@"enabled"] boolValue]];
    else if ([s isEqual:@"video_fit"]) {
      AVSampleBufferDisplayLayer *layer =
          (AVSampleBufferDisplayLayer *)self.media.videoView.layer;
      layer.videoGravity =
          [layer.videoGravity isEqual:AVLayerVideoGravityResizeAspect]
              ? AVLayerVideoGravityResizeAspectFill
              : AVLayerVideoGravityResizeAspect;
    } else if ([s isEqual:@"bitrate"]) {
      NSDictionary *plan = self.launchPlan;
      dispatch_async(self.worker, ^{
        NSDictionary *result =
            [self request:@{@"op" : @"bitrate", @"kbps" : a[@"kbps"]}];
        dispatch_async(dispatch_get_main_queue(), ^{
          if (!self.running || self.stopping || self.launchPlan != plan)
            return;
          if ([result[@"ok"] boolValue])
            [self.launcher send:@{
              @"type" : @"bitrate_result",
              @"kbps" : result[@"value"][@"kbps"]
            }];
          else
            [self.launcher send:@{
              @"type" : @"bitrate_result",
              @"error" : result[@"error"]
                  ?: @"The PC refused the bitrate change."
            }];
        });
      });
    } else if ([s isEqual:@"clipboard_send"])
      [self hostRequest:@{
        @"op" : @"clipboard_send",
        @"text" : UIPasteboard.generalPasteboard.string ?: @""
      }
                  title:@"Clipboard"];
    else if ([s isEqual:@"clipboard_receive"]) {
      dispatch_async(self.worker, ^{
        NSDictionary *r = [self request:@{@"op" : @"clipboard_receive"}];
        dispatch_async(dispatch_get_main_queue(), ^{
          if ([r[@"ok"] boolValue])
            UIPasteboard.generalPasteboard.string = r[@"value"];
          else
            [self message:@"Clipboard" body:r[@"error"]];
        });
      });
    } else if ([s isEqual:@"quit_game"])
      [self confirmQuit];
    else if ([s isEqual:@"choose_files"] || [s isEqual:@"choose_folder_file"]) {
      self.uploadHost = [a[@"host"] unsignedLongLongValue];
      UIDocumentPickerViewController *p =
          [[UIDocumentPickerViewController alloc]
              initForOpeningContentTypes:@[ UTTypeItem ]
                                  asCopy:YES];
      p.allowsMultipleSelection = self.uploadHost == 0;
      p.delegate = self;
      [self presentViewController:p animated:YES completion:nil];
    } else if ([s isEqual:@"share_diagnostics"])
      [self shareDiagnostics];
    else if ([s isEqual:@"wake"])
      [self wake:a];
    else if ([s isEqual:@"host_panel"])
      [self hostRequest:@{@"op" : @"host", @"panel" : a[@"panel"]}
                  title:a[@"panel"]];
  }
  [self syncTouchControls];
}
- (void)start:(NSDictionary *)plan {
  if (self.running || self.stopping)
    return;
  self.launchPlan = plan;
  self.touchDeck.profile =
      plan[@"touch_profile"]
          ?: [NSString
                 stringWithFormat:@"%@:%@", plan[@"address"], plan[@"id"]];
  _quitRequest = (NJQuitRequest){0};
  self.userStopped = NO;
  atomic_store(&_cancelRequested, false);
  [self.media applySettings:plan[@"settings"]];
  self.running = YES;
  self.menu.hidden = NO;
  self.status.hidden = NO;
  self.status.text = @"Connecting to your PC…";
  [self.launcher send:@{@"type" : @"stream", @"running" : @YES}];
  UIApplication.sharedApplication.idleTimerDisabled = YES;
  NSMutableDictionary *r = [plan mutableCopy];
  r[@"op"] = @"start";
  r[@"decoder_formats"] = @([NJMedia supportedFormats]);
  dispatch_async(self.worker, ^{
    NSDictionary *reply = [self request:@{
      @"op" : @"open",
      @"address" : plan[@"address"],
      @"port" : @([plan[@"port"] integerValue] ?: 47989),
      @"directory" : self.directory,
      @"server_certificate" : plan[@"server_certificate"] ?: NSNull.null
    }];
    if ([reply[@"ok"] boolValue] && !atomic_load(&self->_cancelRequested))
      reply = [self request:r];
    dispatch_async(dispatch_get_main_queue(), ^{
      self.status.hidden = YES;
      if (self.stopping)
        return;
      if (![reply[@"ok"] boolValue]) {
        [self stopThen:^{
          [self message:@"Stream could not start" body:reply[@"error"]];
        }];
      } else {
        self.lastFrames = 0;
        self.lastStatsTime = CACurrentMediaTime();
        if ([plan[@"settings"][@"microphone"] boolValue])
          [self.media setMicrophoneEnabled:YES];
      }
    });
  });
}
- (void)openMenu {
  [self.launcher send:@{@"type" : @"menu"}];
}
- (BOOL)streamInput:(NSDictionary *)v {
  if (self.touchDeck.editing)
    return YES;
  if (!self.running || self.menuOpen)
    return NO;
  NSString *phase = v[@"phase"];
  if ([phase isEqual:@"start"]) {
    self.touchTime = CACurrentMediaTime();
    self.touchDistance = 0;
  }
  BOOL absolute =
      [self.launchPlan[@"settings"][@"mouse_mode"] isEqual:@"Absolute"];
  if (absolute && ![phase isEqual:@"cancel"]) {
    CGFloat width = MAX(1, self.launcher.bounds.size.width),
            height = MAX(1, self.launcher.bounds.size.height);
    [self input:@{
      @"kind" : @"position",
      @"x" : @((int)([v[@"x"] doubleValue] / width * 32767)),
      @"y" : @((int)([v[@"y"] doubleValue] / height * 32767)),
      @"width" : @32767,
      @"height" : @32767
    }];
  }
  if ([phase isEqual:@"move"]) {
    double dx = [v[@"dx"] doubleValue], dy = [v[@"dy"] doubleValue];
    self.touchDistance += hypot(dx, dy);
    if ([v[@"count"] integerValue] > 1)
      [self input:@{@"kind" : @"scroll", @"delta" : @((int)(-dy * 12))}];
    else if (!absolute) {
      double speed =
          [self.launchPlan[@"settings"][@"mouse_speed"] doubleValue] / 100.0;
      nj_mouse(self.bridge, dx * speed, dy * speed);
    }
  }
  if ([phase isEqual:@"end"] && self.touchDistance < 10 &&
      CACurrentMediaTime() - self.touchTime < 0.3) {
    uint8_t b = [v[@"count"] integerValue] > 1 ? 3 : 1;
    nj_button(self.bridge, b, true);
    nj_button(self.bridge, b, false);
  }
  return YES;
}
- (void)disconnect {
  self.userStopped = YES;
  NSDictionary *plan = self.launchPlan;
  BOOL quit = self.running && [plan[@"quit_on_leave"] boolValue];
  [self stopThen:^{
    if (quit)
      [self hostRequest:@{@"op" : @"quit", @"id" : plan[@"id"]}
                  title:@"Quit on leave"];
  }];
}
- (void)stopThen:(void (^)(void))then {
  if (self.stopping)
    return;
  self.stopping = YES;
  [self.touchDeck finishEditing:NO];
  [self.touchDeck setActive:NO];
  atomic_store(&_cancelRequested, true);
  nj_cancel(self.bridge);
  [self.media setMicrophoneEnabled:NO];
  for (id<CHHapticPatternPlayer> player in self.hapticPlayers.allValues)
    [player stopAtTime:0 error:nil];
  [self.hapticPlayers removeAllObjects];
  dispatch_async(self.worker, ^{
    [self request:@{@"op" : @"stop"}];
    dispatch_async(dispatch_get_main_queue(), ^{
      self.running = NO;
      self.stopping = NO;
      self.menu.hidden = YES;
      self.status.hidden = YES;
      self.keyboard.hidden = YES;
      [self.keyboard resignFirstResponder];
      [self.touchDeck releaseInputs];
      self.sentControllerMask = 0;
      UIApplication.sharedApplication.idleTimerDisabled = NO;
      [self.launcher send:@{@"type" : @"stream", @"running" : @NO}];
      if (then)
        then();
    });
  });
}
- (void)handleEngine:(NSDictionary *)e {
  if (e[@"terminated"] && self.running && !self.stopping &&
      nj_quit_hold_termination(&_quitRequest))
    return;
  if (e[@"led"]) {
    NSUInteger slot = [e[@"led"] unsignedIntegerValue];
    NSArray<GCController *> *pads = GCController.controllers;
    if (slot < pads.count)
      pads[slot].light.color =
          [[GCColor alloc] initWithRed:[e[@"r"] floatValue] / 255
                                 green:[e[@"g"] floatValue] / 255
                                  blue:[e[@"b"] floatValue] / 255];
  }
  if (e[@"rumble"]) {
    NSUInteger slot = [e[@"rumble"] unsignedIntegerValue];
    NSArray<GCController *> *pads = GCController.controllers;
    if (slot < pads.count) {
      if (!self.hapticEngines) {
        self.hapticEngines = [NSMutableDictionary dictionary];
        self.hapticPlayers = [NSMutableDictionary dictionary];
      }
      NSNumber *key = @(slot);
      CHHapticEngine *engine = self.hapticEngines[key];
      if (!engine) {
        engine = [pads[slot].haptics
            createEngineWithLocality:GCHapticsLocalityDefault];
        if (engine)
          self.hapticEngines[key] = engine;
      }
      [self.hapticPlayers[key] stopAtTime:0 error:nil];
      float intensity =
          MAX([e[@"low"] floatValue], [e[@"high"] floatValue]) / 65535;
      if (engine && intensity > 0 && [engine startAndReturnError:nil]) {
        CHHapticEventParameter *strength = [[CHHapticEventParameter alloc]
            initWithParameterID:CHHapticEventParameterIDHapticIntensity
                          value:intensity];
        CHHapticEventParameter *sharp = [[CHHapticEventParameter alloc]
            initWithParameterID:CHHapticEventParameterIDHapticSharpness
                          value:[e[@"high"] floatValue] / 65535];
        CHHapticEvent *event = [[CHHapticEvent alloc]
            initWithEventType:CHHapticEventTypeHapticContinuous
                   parameters:@[ strength, sharp ]
                 relativeTime:0
                     duration:1.0];
        CHHapticPattern *pattern =
            [[CHHapticPattern alloc] initWithEvents:@[ event ]
                                         parameters:@[]
                                              error:nil];
        id<CHHapticPatternPlayer> player =
            [engine createPlayerWithPattern:pattern error:nil];
        if (player) {
          self.hapticPlayers[key] = player;
          [player startAtTime:0 error:nil];
        }
      }
    }
  }
  if (e[@"stage"] && !self.stopping)
    self.status.text = [@"Connecting: " stringByAppendingString:e[@"stage"]];
  if (e[@"terminated"] && self.running && !self.stopping) {
    BOOL retry = !self.userStopped &&
                 [self.launchPlan[@"settings"][@"auto_reconnect"] boolValue] &&
                 self.attempts < 5;
    [self stopThen:^{
      if (retry) {
        self.attempts++;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{
                         if (!self.userStopped) {
                           NSMutableDictionary *resume =
                               [self.launchPlan mutableCopy];
                           resume[@"resume_only"] = @YES;
                           [self start:resume];
                         }
                       });
      } else
        [self message:@"Stream ended"
                 body:[NSString stringWithFormat:@"Connection ended (%@).",
                                                 e[@"terminated"]]];
    }];
  }
}
- (void)readStats {
  if (!self.running || self.stopping)
    return;
  dispatch_async(self.worker, ^{
    NSDictionary *r = [self request:@{@"op" : @"stats"}];
    if (![r[@"ok"] boolValue])
      return;
    dispatch_async(dispatch_get_main_queue(), ^{
      NSMutableDictionary *v = [r[@"value"] mutableCopy];
      uint64_t f = [v[@"frames"] unsignedLongLongValue];
      CFTimeInterval now = CACurrentMediaTime();
      v[@"fps"] = @((uint64_t)llround((f - self.lastFrames) /
                                      MAX(0.1, now - self.lastStatsTime)));
      self.lastFrames = f;
      self.lastStatsTime = now;
      [self.launcher send:v];
    });
  });
}
- (void)hostRequest:(NSDictionary *)r title:(NSString *)title {
  dispatch_async(self.worker, ^{
    NSDictionary *reply = [self request:r];
    dispatch_async(dispatch_get_main_queue(), ^{
      if (![reply[@"ok"] boolValue]) {
        [self message:title body:reply[@"error"]];
        return;
      }
      if ([r[@"op"] isEqual:@"host"]) {
        NSString *t = [[NSString alloc]
            initWithData:[NSJSONSerialization
                             dataWithJSONObject:reply[@"value"]
                                        options:NSJSONWritingPrettyPrinted
                                          error:nil]
                encoding:NSUTF8StringEncoding];
        [self message:title body:t];
      }
    });
  });
}
- (void)confirmQuit {
  NSDictionary *plan = self.launchPlan;
  UIAlertController *a = [UIAlertController
      alertControllerWithTitle:@"Quit game?"
                       message:@"This closes the running game on your PC."
                preferredStyle:UIAlertControllerStyleAlert];
  [a addAction:[UIAlertAction actionWithTitle:@"Cancel"
                                        style:UIAlertActionStyleCancel
                                      handler:nil]];
  [a addAction:[UIAlertAction
                   actionWithTitle:@"Quit game"
                             style:UIAlertActionStyleDestructive
                           handler:^(UIAlertAction *action) {
                             if (self.launchPlan != plan ||
                                 !nj_quit_begin(&self->_quitRequest,
                                                self.running, self.stopping,
                                                self.userStopped))
                               return;
                             self.userStopped = YES;
                             dispatch_async(self.worker, ^{
                               NSDictionary *reply = [self request:@{
                                 @"op" : @"quit",
                                 @"id" : plan[@"id"]
                               }];
                               dispatch_async(dispatch_get_main_queue(), ^{
                                 if (self.launchPlan != plan)
                                   return;
                                 BOOL ended =
                                     nj_quit_finish(&self->_quitRequest);
                                 if (self.stopping || !self.running)
                                   return;
                                 if ([reply[@"ok"] boolValue] &&
                                     [reply[@"value"] boolValue]) {
                                   self.userStopped = YES;
                                   [self stopThen:nil];
                                 } else {
                                   self.userStopped =
                                       self->_quitRequest.priorUserStopped;
                                   void (^showError)(void) = ^{
                                     [self message:@"Could not quit game"
                                              body:reply[@"error"]
                                                       ?: @"The PC refused the "
                                                          @"request."];
                                   };
                                   if (ended)
                                     [self stopThen:showError];
                                   else
                                     showError();
                                 }
                               });
                             });
                           }]];
  [self presentViewController:a animated:YES completion:nil];
}
- (void)openURL:(NSString *)url {
  NSURL *t = [NSURL URLWithString:url];
  if (t)
    [UIApplication.sharedApplication openURL:t
                                     options:@{}
                           completionHandler:nil];
}
- (void)discover {
  if (self.browser)
    [self.browser stop];
  self.browser = [NSNetServiceBrowser new];
  self.browser.delegate = self;
  [self.browser searchForServicesOfType:@"_nvstream._tcp." inDomain:@"local."];
}
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser
           didFindService:(NSNetService *)service
               moreComing:(BOOL)more {
  [self.services addObject:service];
  service.delegate = self;
  [service resolveWithTimeout:5];
}
- (void)netServiceDidResolveAddress:(NSNetService *)service {
  NSString *address = nil;
  for (NSData *data in service.addresses) {
    const struct sockaddr *sa = data.bytes;
    char host[NI_MAXHOST];
    if (getnameinfo(sa, (socklen_t)data.length, host, sizeof(host), NULL, 0,
                    NI_NUMERICHOST) == 0) {
      address = [NSString stringWithUTF8String:host];
      if (sa->sa_family == AF_INET)
        break;
    }
  }
  if (address.length)
    [self.launcher send:@{
      @"type" : @"host",
      @"address" : address,
      @"port" : @(service.port),
      @"name" : service.name
    }];
}
- (void)wake:(NSDictionary *)v {
  dispatch_async(self.worker, ^{
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0)
      return;
    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, sizeof(yes));
    for (NSString *mac in v[@"macs"]) {
      NSString *s = [[mac stringByReplacingOccurrencesOfString:@":"
                                                    withString:@""]
          stringByReplacingOccurrencesOfString:@"-"
                                    withString:@""];
      if (s.length != 12)
        continue;
      uint8_t b[6], p[102];
      BOOL valid = YES;
      for (int i = 0; i < 6; i++) {
        unsigned int n = 0;
        if (![[NSScanner
                scannerWithString:[s substringWithRange:NSMakeRange(i * 2, 2)]]
                scanHexInt:&n]) {
          valid = NO;
          break;
        }
        b[i] = n;
      }
      if (!valid)
        continue;
      memset(p, 0xff, 6);
      for (int i = 0; i < 16; i++)
        memcpy(p + 6 + i * 6, b, 6);
      struct sockaddr_in target = {0};
      target.sin_family = AF_INET;
      target.sin_port = htons(9);
      target.sin_addr.s_addr = INADDR_BROADCAST;
      for (int i = 0; i < 3; i++)
        sendto(fd, p, sizeof(p), 0, (struct sockaddr *)&target, sizeof(target));
    }
    close(fd);
  });
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
  NSMutableArray *paths = [NSMutableArray array];
  for (NSURL *url in urls) {
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSString *d = [self.downloads
        stringByAppendingPathComponent:
            [NSUUID.UUID.UUIDString
                stringByAppendingFormat:@"-%@", url.lastPathComponent]];
    if ([NSFileManager.defaultManager copyItemAtPath:url.path
                                              toPath:d
                                               error:nil])
      [paths addObject:d];
    if (scoped)
      [url stopAccessingSecurityScopedResource];
  }
  [self.launcher send:@{
    @"type" : self.uploadHost ? @"folder_file" : @"files",
    @"host" : @(self.uploadHost),
    @"paths" : paths
  }];
  self.uploadHost = 0;
}
- (void)shareDiagnostics {
  dispatch_async(self.worker, ^{
    NSDictionary *s = [self request:@{@"op" : @"stats"}];
    dispatch_async(dispatch_get_main_queue(), ^{
      NSMutableArray *items = [NSMutableArray
          arrayWithObject:[NSString stringWithFormat:@"Nightjar iOS\n%@",
                                                     s[@"value"] ?: @{}]];
      UIActivityViewController *share =
          [[UIActivityViewController alloc] initWithActivityItems:items
                                            applicationActivities:nil];
      share.popoverPresentationController.sourceView = self.menu;
      [self presentViewController:share animated:YES completion:nil];
    });
  });
}
- (void)typed:(UITextField *)field {
  if (field.text.length) {
    [self input:@{@"kind" : @"text", @"text" : field.text}];
    field.text = @"";
  }
}
- (BOOL)textFieldShouldReturn:(UITextField *)field {
  [self input:@{@"kind" : @"key", @"code" : @0x0d, @"down" : @YES}];
  [self input:@{@"kind" : @"key", @"code" : @0x0d, @"down" : @NO}];
  return YES;
}
- (void)syncTouchControls {
#if TARGET_OS_SIMULATOR
  if (self.controllerSmokeStarted) {
    [self.touchDeck setActive:YES];
    self.menu.hidden = YES;
    return;
  }
#endif
  BOOL alongside =
      self.touchDeck.ownPlayer &&
      [self.launchPlan[@"settings"][@"multi_controller"] boolValue];
  BOOL visible =
      self.running && !self.stopping && !self.menuOpen &&
      self.keyboard.hidden &&
      (self.touchDeck.editing ||
       (self.touchDeck.enabled &&
        (!self.physicalConnected || !self.touchDeck.autoHide || alongside)));
  [self.touchDeck setActive:visible];
  self.menu.hidden = !self.running || self.touchDeck.editing;
}
- (void)toggleTouchControls {
  self.touchDeck.enabled = !self.touchDeck.enabled;
  if (self.touchDeck.enabled) {
    [self.keyboard resignFirstResponder];
    self.keyboard.hidden = YES;
  }
  [self syncTouchControls];
}
- (void)pollControllers {
  NSArray<GCController *> *controllers = GCController.controllers;
  uint16_t mask =
      controllers.count >= 16 ? 0xffff : (1 << controllers.count) - 1;
  self.physicalConnected = controllers.count > 0;
  [self syncTouchControls];
  NjUiPadReport combined[16] = {{0}};
  uint16_t outputMask = 0;
  uint32_t first = 0;
  for (NSUInteger i = 0; i < MIN(16, controllers.count); i++) {
    GCExtendedGamepad *g = controllers[i].extendedGamepad;
    if (!g)
      continue;
    uint32_t b = 0;
    if (g.dpad.up.pressed)
      b |= 1;
    if (g.dpad.down.pressed)
      b |= 2;
    if (g.dpad.left.pressed)
      b |= 4;
    if (g.dpad.right.pressed)
      b |= 8;
    if (g.buttonMenu.pressed)
      b |= 0x10;
    if (g.buttonOptions.pressed)
      b |= 0x20;
    if (g.leftThumbstickButton.pressed)
      b |= 0x40;
    if (g.rightThumbstickButton.pressed)
      b |= 0x80;
    if (g.leftShoulder.pressed)
      b |= 0x100;
    if (g.rightShoulder.pressed)
      b |= 0x200;
    if (g.buttonA.pressed)
      b |= 0x1000;
    if (g.buttonB.pressed)
      b |= 0x2000;
    if (g.buttonX.pressed)
      b |= 0x4000;
    if (g.buttonY.pressed)
      b |= 0x8000;
    if (i == 0)
      first = b;
    NjUiPadReport report = nj_ui_pad(
        self.launcher.shell, i, mask, controllers[i].vendorName.UTF8String, b,
        g.leftTrigger.value * 255, g.rightTrigger.value * 255,
        g.leftThumbstick.xAxis.value * 32767,
        g.leftThumbstick.yAxis.value * 32767,
        g.rightThumbstick.xAxis.value * 32767,
        g.rightThumbstick.yAxis.value * 32767);
    if (report.mask && report.number < 16) {
      nj_pad_merge(&combined[report.number], report);
      outputMask |= report.mask;
    }
  }
  BOOL separate = self.touchDeck.ownPlayer &&
                  [self.launchPlan[@"settings"][@"multi_controller"] boolValue];
  BOOL attached = self.touchDeck.enabled &&
                  (!controllers.count || !self.touchDeck.autoHide || separate);
  if (attached) {
    NjUiPadReport touch = nj_ui_touch_report(self.launcher.shell);
    if (touch.mask) {
      NSUInteger slot =
          separate && controllers.count < 16 ? controllers.count : 0;
      outputMask |= (uint16_t)(1 << slot);
      if (!self.touchDeck.hidden && !self.touchDeck.editing)
        nj_pad_merge(&combined[slot], touch);
    }
  }
  if (self.running) {
    uint16_t send = outputMask | self.sentControllerMask;
    for (uint16_t i = 0; i < 16; i++)
      if (send & (1 << i)) {
        NjUiPadReport report = (!self.menuOpen && !self.touchDeck.editing &&
                                !self.stopping && !self->_quitRequest.pending)
                                   ? combined[i]
                                   : (NjUiPadReport){0};
        nj_controller(self.bridge, i, outputMask, report.buttons, report.lt,
                      report.rt, report.lx, report.ly, report.rx, report.ry);
      }
    self.sentControllerMask = outputMask;
  }
  if (self.touchDeck.editing)
    return;
  uint32_t pressed = first & ~self.lastButtons;
  self.lastButtons = first;
  if ((first & 0x30) == 0x30 && self.running && pressed)
    [self openMenu];
  if (!self.running || self.menuOpen) {
    for (int i = 0; i < 6; i++) {
      uint32_t bit = (uint32_t[]){1, 2, 4, 8, 0x1000, 0x2000}[i];
      if (pressed & bit)
        [self.launcher send:@{
          @"type" : @"key",
          @"key" :
              @[ @"up", @"down", @"left", @"right", @"enter", @"escape" ][i]
        }];
    }
    if (pressed & 0x100)
      [self.launcher send:@{@"type" : @"tab", @"forward" : @NO}];
    if (pressed & 0x200)
      [self.launcher send:@{@"type" : @"tab", @"forward" : @YES}];
  }
}
- (void)setupHardwareInput {
  __weak NJRootController *weak = self;
  void (^connectKeyboard)(NSNotification *) = ^(NSNotification *note) {
    GCKeyboard *keyboard = note.object ?: GCKeyboard.coalescedKeyboard;
    keyboard.keyboardInput.keyChangedHandler =
        ^(GCKeyboardInput *input, GCControllerButtonInput *button,
          GCKeyCode key, BOOL down) {
          NJRootController *s = weak;
          uint16_t vk = nj_key_vk((uint32_t)key);
          if (s.running && !s.menuOpen && !s.touchDeck.editing && vk)
            [s input:@{@"kind" : @"key", @"code" : @(vk), @"down" : @(down)}];
        };
  };
  [NSNotificationCenter.defaultCenter
      addObserverForName:GCKeyboardDidConnectNotification
                  object:nil
                   queue:NSOperationQueue.mainQueue
              usingBlock:connectKeyboard];
  connectKeyboard(nil);
  void (^connectMouse)(NSNotification *) = ^(NSNotification *note) {
    GCMouse *m = note.object ?: GCMouse.current;
    m.mouseInput.mouseMovedHandler =
        ^(GCMouseInput *input, float dx, float dy) {
          NJRootController *s = weak;
          if (s.running && !s.menuOpen && !s.touchDeck.editing)
            nj_mouse(s.bridge, dx, -dy);
        };
    m.mouseInput.leftButton.pressedChangedHandler =
        ^(GCControllerButtonInput *b, float v, BOOL down) {
          NJRootController *s = weak;
          if (s.running && !s.menuOpen && !s.touchDeck.editing)
            nj_button(s.bridge, 1, down);
        };
    m.mouseInput.rightButton.pressedChangedHandler =
        ^(GCControllerButtonInput *b, float v, BOOL down) {
          NJRootController *s = weak;
          if (s.running && !s.menuOpen && !s.touchDeck.editing)
            nj_button(s.bridge, 3, down);
        };
    m.mouseInput.scroll.valueChangedHandler =
        ^(GCControllerDirectionPad *pad, float x, float y) {
          NJRootController *s = weak;
          if (s.running && !s.menuOpen && !s.touchDeck.editing)
            [s input:@{@"kind" : @"scroll", @"delta" : @((int)(y * 120))}];
        };
  };
  [NSNotificationCenter.defaultCenter
      addObserverForName:GCMouseDidConnectNotification
                  object:nil
                   queue:NSOperationQueue.mainQueue
              usingBlock:connectMouse];
  connectMouse(nil);
}
- (void)background {
  [self.touchDeck finishEditing:NO];
  [self.touchDeck releaseInputs];
  self.userStopped = YES;
  if (self.running)
    [self disconnect];
}
- (void)audioInterrupted:(NSNotification *)n {
  if ([n.userInfo[AVAudioSessionInterruptionTypeKey] integerValue] ==
      AVAudioSessionInterruptionTypeBegan)
    [self background];
}
@end
