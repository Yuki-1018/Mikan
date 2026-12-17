#import <UIKit/UIKit.h>

@interface MKWelcomeViewController : UIViewController
/// Shows once on first launch; call from the root view controller.
+ (void)presentIfNeededFrom:(UIViewController *)presenter;
@end
