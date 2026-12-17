#import "MKSceneDelegate.h"
#import "MKAppDelegate.h"

@implementation MKSceneDelegate

// UIScene lifecycle: iPad Stage Manager / Split View free window resizing
// works through scenes. The play screen already resizes the core layout
// from viewDidLayoutSubviews, so any window size is handled.
- (void)scene:(UIScene *)scene
    willConnectToSession:(UISceneSession *)session
                 options:(UISceneConnectionOptions *)connectionOptions {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    UIWindow *window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    window.tintColor = [UIColor colorWithRed:0.96 green:0.55 blue:0.10 alpha:1.0];
    window.rootViewController = [MKAppDelegate makeRootViewController];
    self.window = window;
    [window makeKeyAndVisible];
}

@end
