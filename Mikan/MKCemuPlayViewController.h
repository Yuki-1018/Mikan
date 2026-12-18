#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Wii U play screen (experimental): TV + GamePad outputs rendered by
/// the MeloCafe core into two Metal-backed views, GamePad touch, a
/// GamePad touch layout, and external controllers via the core bridge.
@interface MKCemuPlayViewController : UIViewController
- (instancetype)initWithGameURL:(NSURL *)url;
@end

NS_ASSUME_NONNULL_END
