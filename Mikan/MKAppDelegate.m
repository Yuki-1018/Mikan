#import "MKAppDelegate.h"
#import "MKLibrary.h"
#import "MKLibraryViewController.h"
#import "MKSettingsViewController.h"

@implementation MKAppDelegate

- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    [MKLibrary.sharedLibrary prepareDirectories];

    // No custom bar appearances: standard UIKit bars adopt Liquid Glass
    // automatically on iOS 26+. Only the accent color is set.
    UIWindow *window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    window.tintColor = [UIColor colorWithRed:0.96 green:0.55 blue:0.10 alpha:1.0];

    MKLibraryViewController *library = [MKLibraryViewController new];
    UINavigationController *libraryNav =
        [[UINavigationController alloc] initWithRootViewController:library];
    libraryNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"ライブラリ"
                                                          image:[UIImage systemImageNamed:@"square.grid.2x2"]
                                                            tag:0];

    MKSettingsViewController *settings = [MKSettingsViewController new];
    UINavigationController *settingsNav =
        [[UINavigationController alloc] initWithRootViewController:settings];
    settingsNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"設定"
                                                           image:[UIImage systemImageNamed:@"gearshape"]
                                                             tag:1];

    UITabBarController *tabs = [UITabBarController new];
    tabs.viewControllers = @[libraryNav, settingsNav];
    window.rootViewController = tabs;
    [window makeKeyAndVisible];
    self.window = window;
    return YES;
}

@end
