#import <UIKit/UIKit.h>
#import <GameController/GameController.h>
#import <AVFoundation/AVFoundation.h>
#include <stdatomic.h>
#import "Bridge.h"
#import "Media.h"

@interface NJController : UITableViewController {
    _Atomic(bool) _cancelRequested;
}
@property(nonatomic, strong) NJMedia *media;
@property(nonatomic) NjBridge *bridge;
@property(nonatomic, strong) dispatch_queue_t worker;
@property(nonatomic, strong) NSArray<NSDictionary *> *games;
@property(nonatomic, strong) UITextField *address;
@property(nonatomic, strong) UITextField *port;
@property(nonatomic, strong) UILabel *status;
@property(nonatomic, strong) UIButton *connect;
@property(nonatomic, strong) UIButton *pair;
@property(nonatomic, strong) UIViewController *stream;
@property(nonatomic, strong) CADisplayLink *controllerClock;
@property(nonatomic) BOOL busy;
@property(nonatomic) BOOL paired;
@property(nonatomic) BOOL stopping;
@property(nonatomic, copy) NSString *directory;
- (void)engineEvent:(NSDictionary *)event;
@end

static NJController *owner(void *context) { return (__bridge NJController *)context; }
static int32_t videoSetup(void *c, uint32_t f, int32_t w, int32_t h) {
    return [owner(c).media setupVideo:f width:w height:h];
}
static int32_t videoFrame(void *c, const uint8_t *p, size_t n) { return [owner(c).media video:p length:n]; }
static int32_t audioSetup(void *c, uint32_t rate, uint8_t channels, uint8_t streams,
    uint8_t coupled, const uint8_t *mapping, uint32_t samples) {
    return [owner(c).media setupAudio:rate channels:channels streams:streams coupled:coupled mapping:mapping samples:samples];
}
static void audioPacket(void *c, const uint8_t *p, size_t n) { [owner(c).media audio:p length:n]; }
static void mediaStop(void *c) { [owner(c).media stop]; }
static void event(void *c, const char *text) {
    NSData *data = [[NSString stringWithUTF8String:text] dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *value = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    dispatch_async(dispatch_get_main_queue(), ^{ [owner(c) engineEvent:value]; });
}

@implementation NJController
- (UIButton *)button:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *configuration = UIButtonConfiguration.filledButtonConfiguration;
    configuration.title = title; button.configuration = configuration;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    atomic_init(&_cancelRequested, false);
    self.title = @"Nightjar"; self.games = @[];
    self.media = [NJMedia new]; self.worker = dispatch_queue_create("Nightjar.requests", DISPATCH_QUEUE_SERIAL);
    NjCallbacks callbacks = { (__bridge void *)self, videoSetup, videoFrame, audioSetup, audioPacket, mediaStop, event };
    self.bridge = nj_new(callbacks);
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    self.directory = [support.path stringByAppendingPathComponent:@"Nightjar"];
    [NSFileManager.defaultManager createDirectoryAtPath:self.directory withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL *privateURL = [NSURL fileURLWithPath:self.directory];
    [privateURL setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    [NSFileManager.defaultManager setAttributes:@{NSFileProtectionKey:NSFileProtectionCompleteUntilFirstUserAuthentication}
        ofItemAtPath:self.directory error:nil];
    self.address = [UITextField new]; self.address.placeholder = @"PC IP address or hostname";
    self.address.text = [NSUserDefaults.standardUserDefaults stringForKey:@"host"];
    self.address.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.address.autocorrectionType = UITextAutocorrectionTypeNo;
    self.address.borderStyle = UITextBorderStyleRoundedRect;
    self.address.accessibilityLabel = @"PC address";
    self.port = [UITextField new]; self.port.placeholder = @"HTTP port";
    self.port.text = [NSUserDefaults.standardUserDefaults stringForKey:@"port"] ?: @"47989";
    self.port.keyboardType = UIKeyboardTypeNumberPad; self.port.borderStyle = UITextBorderStyleRoundedRect;
    self.port.accessibilityLabel = @"PC HTTP port";
    self.connect = [self button:@"Connect / Refresh" action:@selector(refresh)];
    self.pair = [self button:@"Pair PC" action:@selector(pairPC)]; self.pair.enabled = NO;
    self.status = [UILabel new]; self.status.numberOfLines = 0;
    self.status.text = @"Connect to your streaming PC. First build: 1080p60 H.264 with stereo audio. Pair a controller, or drag and tap the stream to use the PC mouse.";
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[self.address, self.port, self.connect, self.pair, self.status]];
    stack.axis = UILayoutConstraintAxisVertical; stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 360, 320)];
    [header addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-20],
        [stack.topAnchor constraintEqualToAnchor:header.topAnchor constant:16],
        [stack.bottomAnchor constraintLessThanOrEqualToAnchor:header.bottomAnchor constant:-12]]];
    self.tableView.tableHeaderView = header;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Cancel" style:UIBarButtonItemStylePlain target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItem.enabled = NO;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(background) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(audioInterrupted:) name:AVAudioSessionInterruptionNotification object:nil];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIView *header = self.tableView.tableHeaderView;
    UIStackView *stack = header.subviews.firstObject;
    CGFloat width = self.tableView.bounds.size.width;
    CGSize fit = [stack systemLayoutSizeFittingSize:CGSizeMake(MAX(1, width - 40), UILayoutFittingCompressedSize.height)
        withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    CGFloat height = fit.height + 32;
    if (fabs(header.frame.size.height - height) > 1) {
        header.frame = CGRectMake(0, 0, width, height); self.tableView.tableHeaderView = header;
    }
}
- (void)setWorking:(BOOL)working {
    self.busy = working;
    if (working) atomic_store(&_cancelRequested, false);
    self.address.enabled = !working; self.port.enabled = !working;
    self.connect.enabled = !working; self.pair.enabled = !working && self.paired;
    self.navigationItem.rightBarButtonItem.enabled = working;
}
// Only the serial worker calls this. It consumes every Rust-owned JSON reply.
- (NSDictionary *)request:(NSDictionary *)request {
    NSData *data = [NSJSONSerialization dataWithJSONObject:request options:0 error:nil];
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    char *reply = nj_request(self.bridge, text.UTF8String);
    NSData *response = [NSData dataWithBytes:reply length:strlen(reply)]; nj_string_free(reply);
    return [NSJSONSerialization JSONObjectWithData:response options:0 error:nil];
}
- (NSDictionary *)openRequest {
    return @{ @"op": @"open", @"address": [self.address.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"",
        @"port": @(self.port.text.integerValue), @"directory": self.directory };
}
- (void)showError:(NSString *)message {
    self.status.text = message ?: @"The request failed.";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Nightjar" message:self.status.text preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    if (!self.presentedViewController) [self presentViewController:alert animated:YES completion:nil];
}
- (void)refresh {
    if (self.busy || self.stopping) return;
    [self.view endEditing:YES]; NSDictionary *open = self.openRequest;
    [self setWorking:YES]; self.status.text = @"Connecting to PC…"; self.games = @[]; [self.tableView reloadData];
    dispatch_async(self.worker, ^{ @autoreleasepool {
        NSDictionary *reply = [self request:open];
        BOOL paired = [reply[@"value"][@"paired"] boolValue];
        NSDictionary *apps = paired && !atomic_load(&self->_cancelRequested) ? [self request:@{@"op":@"apps"}] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.stopping) return;
            self.paired = [reply[@"ok"] boolValue]; // Pair button is available once the PC answered.
            [self setWorking:NO];
            if (![reply[@"ok"] boolValue]) { [self showError:reply[@"error"]]; return; }
            [NSUserDefaults.standardUserDefaults setObject:open[@"address"] forKey:@"host"];
            [NSUserDefaults.standardUserDefaults setObject:[open[@"port"] stringValue] forKey:@"port"];
            if (paired) {
                if (![apps[@"ok"] boolValue]) { [self showError:apps[@"error"]]; return; }
                self.games = apps[@"value"]; self.status.text = @"Select a game to stream. A different running game must be quit on the PC first.";
            } else { self.status.text = @"PC found. Tap Pair PC, then enter the displayed PIN in the host's pairing page."; }
            [self.tableView reloadData]; [self.view setNeedsLayout];
        });
    }});
}
- (void)pairPC {
    if (self.busy || self.stopping) return;
    uint32_t pin = 1000 + arc4random_uniform(9000);
    NSString *pinText = [NSString stringWithFormat:@"%04u", pin];
    NSDictionary *open = self.openRequest;
    [self setWorking:YES]; self.status.text = [NSString stringWithFormat:@"Enter PIN %@ in your PC host's pairing page. Tap Cancel to stop waiting.", pinText];
    [self.view setNeedsLayout];
    dispatch_async(self.worker, ^{ @autoreleasepool {
        NSDictionary *reply = [self request:open];
        if ([reply[@"ok"] boolValue] && !atomic_load(&self->_cancelRequested)) reply = [self request:@{@"op":@"pair", @"pin":pinText}];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.stopping) return;
            [self setWorking:NO];
            if ([reply[@"ok"] boolValue]) [self refresh]; else [self showError:reply[@"error"]];
        });
    }});
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.games.count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"game"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"game"];
    cell.textLabel.text = self.games[indexPath.row][@"name"]; cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.busy || self.stopping) return;
    NSDictionary *game = self.games[indexPath.row], *open = self.openRequest;
    [self setWorking:YES]; self.status.text = @"Starting stream…";
    self.stream = [UIViewController new]; self.stream.modalPresentationStyle = UIModalPresentationFullScreen;
    UIView *view = self.stream.view; view.backgroundColor = UIColor.blackColor;
    UIView *video = self.media.videoView; video.translatesAutoresizingMaskIntoConstraints = NO; [view addSubview:video];
    UIButton *stop = [self button:@"Disconnect" action:@selector(cancel)]; stop.translatesAutoresizingMaskIntoConstraints = NO; [view addSubview:stop];
    [NSLayoutConstraint activateConstraints:@[
        [video.leadingAnchor constraintEqualToAnchor:view.leadingAnchor], [video.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
        [video.topAnchor constraintEqualToAnchor:view.topAnchor], [video.bottomAnchor constraintEqualToAnchor:view.bottomAnchor],
        [stop.topAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.topAnchor constant:8],
        [stop.trailingAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.trailingAnchor constant:-12]]];
    [video addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)]];
    [video addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tap:)]];
    UITapGestureRecognizer *right = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(rightTap:)];
    right.numberOfTouchesRequired = 2; [video addGestureRecognizer:right];
    UIApplication.sharedApplication.idleTimerDisabled = YES;
    [self presentViewController:self.stream animated:YES completion:nil];
    dispatch_async(self.worker, ^{ @autoreleasepool {
        NSDictionary *reply = [self request:open];
        if ([reply[@"ok"] boolValue] && !atomic_load(&self->_cancelRequested)) reply = [self request:@{@"op":@"start", @"id":game[@"id"]}];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.stopping) return;
            if (![reply[@"ok"] boolValue]) {
                NSString *error = reply[@"error"]; [self finishStream]; [self showError:error];
            } else {
                self.status.text = @"Streaming";
                self.controllerClock = [CADisplayLink displayLinkWithTarget:self selector:@selector(pollController)];
                self.controllerClock.preferredFramesPerSecond = 60;
                [self.controllerClock addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
            }
        });
    }});
}
- (void)pan:(UIPanGestureRecognizer *)recognizer {
    CGPoint delta = [recognizer translationInView:self.media.videoView];
    nj_mouse(self.bridge, (int16_t)MAX(-32768, MIN(32767, delta.x * 2)), (int16_t)MAX(-32768, MIN(32767, delta.y * 2)));
    [recognizer setTranslation:CGPointZero inView:self.media.videoView];
}
- (void)tap:(UITapGestureRecognizer *)recognizer { nj_button(self.bridge, 1, true); nj_button(self.bridge, 1, false); }
- (void)rightTap:(UITapGestureRecognizer *)recognizer { nj_button(self.bridge, 3, true); nj_button(self.bridge, 3, false); }
- (void)pollController {
    GCExtendedGamepad *g = GCController.controllers.firstObject.extendedGamepad;
    if (!g) { nj_controller(self.bridge, 0, 0, 0, 0, 0, 0, 0, 0, 0); return; }
    uint32_t b = 0;
    if (g.dpad.up.pressed) b |= 1; if (g.dpad.down.pressed) b |= 2;
    if (g.dpad.left.pressed) b |= 4; if (g.dpad.right.pressed) b |= 8;
    if (g.buttonMenu.pressed) b |= 0x10; if (g.buttonOptions.pressed) b |= 0x20;
    if (g.leftThumbstickButton.pressed) b |= 0x40; if (g.rightThumbstickButton.pressed) b |= 0x80;
    if (g.leftShoulder.pressed) b |= 0x100; if (g.rightShoulder.pressed) b |= 0x200;
    if (g.buttonA.pressed) b |= 0x1000; if (g.buttonB.pressed) b |= 0x2000;
    if (g.buttonX.pressed) b |= 0x4000; if (g.buttonY.pressed) b |= 0x8000;
    nj_controller(self.bridge, 0, 1, b, g.leftTrigger.value * 255, g.rightTrigger.value * 255,
        g.leftThumbstick.xAxis.value * 32767, g.leftThumbstick.yAxis.value * 32767,
        g.rightThumbstick.xAxis.value * 32767, g.rightThumbstick.yAxis.value * 32767);
}
- (void)engineEvent:(NSDictionary *)value {
    if (value[@"stage"] && !self.stopping) self.status.text = [@"Connecting: " stringByAppendingString:value[@"stage"]];
    if (value[@"terminated"] && !self.stopping && self.stream) {
        self.status.text = [NSString stringWithFormat:@"Stream ended (%@).", value[@"terminated"]]; [self cancel];
    }
}
- (void)finishStream {
    [self.controllerClock invalidate]; self.controllerClock = nil;
    UIApplication.sharedApplication.idleTimerDisabled = NO;
    [self.media.videoView.gestureRecognizers enumerateObjectsUsingBlock:^(UIGestureRecognizer *g, NSUInteger i, BOOL *stop) {
        [self.media.videoView removeGestureRecognizer:g];
    }];
    [self.media.videoView removeFromSuperview];
    if (self.stream) [self dismissViewControllerAnimated:YES completion:nil];
    self.stream = nil; [self setWorking:NO];
}
- (void)cancel {
    if (self.stopping) return;
    self.stopping = YES; atomic_store(&_cancelRequested, true); nj_cancel(self.bridge);
    [self.controllerClock invalidate]; self.controllerClock = nil;
    dispatch_async(self.worker, ^{
        [self request:@{@"op":@"stop"}];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self finishStream]; self.stopping = NO; self.status.text = @"Disconnected. Refresh to reconnect.";
        });
    });
}
- (void)background { if (self.busy || self.stream) [self cancel]; }
- (void)audioInterrupted:(NSNotification *)notification {
    if ([notification.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] == AVAudioSessionInterruptionTypeBegan) [self background];
}
@end

@interface NJApp : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end
@implementation NJApp
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    NJController *controller = [[NJController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:controller];
    [self.window makeKeyAndVisible]; return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(NJApp.class)); }
}
