#import "ShellController.h"
#import <UIKit/UIKit.h>

// GameController presents its system touch overlay in a UIWindowScene.
@interface NJScene : UIResponder <UIWindowSceneDelegate>
@property(nonatomic, strong) UIWindow *window;
@end
@implementation NJScene
- (void)scene:(UIScene *)scene
    willConnectToSession:(UISceneSession *)session
                 options:(UISceneConnectionOptions *)options {
  if (![scene isKindOfClass:UIWindowScene.class])
    return;
  self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
  self.window.rootViewController = [NJRootController new];
  [self.window makeKeyAndVisible];
}
@end

@interface NJApp : UIResponder <UIApplicationDelegate>
@end
@implementation NJApp
- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)options {
  return YES;
}
- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)session
                                   options:(UISceneConnectionOptions *)options {
  UISceneConfiguration *config =
      [[UISceneConfiguration alloc] initWithName:@"Nightjar"
                                     sessionRole:session.role];
  config.delegateClass = NJScene.class;
  return config;
}
@end

int main(int argc, char **argv) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass(NJApp.class));
  }
}
