#import <UIKit/UIKit.h>
@class MKSystem;
NS_ASSUME_NONNULL_BEGIN
@interface MKRetroPlayViewController : UIViewController
- (instancetype)initWithSystem:(MKSystem *)system gameURL:(NSURL *)url;
@end
NS_ASSUME_NONNULL_END
