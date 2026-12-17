#import "MKAppDelegate.h"
#import "MKLibrary.h"
#import "MKLibraryViewController.h"
#import "MKSettingsViewController.h"

@implementation MKAppDelegate

- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    [MKLibrary.sharedLibrary prepareDirectories];

    // Window creation lives in MKSceneDelegate (UIScene lifecycle for
    // iPad free window resizing). This path is only a fallback.
    return YES;
}

+ (UIViewController *)makeRootViewController {
    // No custom bar appearances: standard UIKit bars adopt Liquid Glass
    // automatically on iOS 26+. Only the accent color is set.

    MKLibraryViewController *library = [MKLibraryViewController new];
    UINavigationController *libraryNav =
        [[UINavigationController alloc] initWithRootViewController:library];
    libraryNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:NSLocalizedString(@"tab.library", nil)
                                                          image:[UIImage systemImageNamed:@"square.grid.2x2"]
                                                            tag:0];

    MKSettingsViewController *settings = [MKSettingsViewController new];
    UINavigationController *settingsNav =
        [[UINavigationController alloc] initWithRootViewController:settings];
    settingsNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:NSLocalizedString(@"tab.settings", nil)
                                                           image:[UIImage systemImageNamed:@"gearshape"]
                                                             tag:1];

    UITabBarController *tabs = [UITabBarController new];
    tabs.viewControllers = @[libraryNav, settingsNav];
    return tabs;
}

- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession
                                   options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *config =
        [[UISceneConfiguration alloc] initWithName:@"Default Configuration"
                                       sessionRole:connectingSceneSession.role];
    config.delegateClass = NSClassFromString(@"MKSceneDelegate");
    return config;
}

@end
