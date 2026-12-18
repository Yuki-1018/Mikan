#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// External display (HDMI / AirPlay) support. iOS delivers the
/// external screen as its own UIWindowScene
/// (UIWindowSceneSessionRoleExternalDisplayNonInteractive);
/// MKExternalSceneDelegate hands it here. While a game runs, the
/// core's secondary CAMetalLayer is attached full-screen to the
/// external window and the core presents the top screen (or both)
/// there, while the device keeps both screens and all controls.
/// Connect/disconnect mid-game only toggles the core's secondary
/// layout; the game never restarts.
@interface MKExternalDisplay : NSObject
+ (instancetype)sharedDisplay;
@property (nonatomic, readonly, getter=isConnected) BOOL connected;
/// Re-evaluate after game start/stop or a mode change.
- (void)refresh;
@end

@interface MKExternalSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong, nullable) UIWindow *window;
@end

NS_ASSUME_NONNULL_END
