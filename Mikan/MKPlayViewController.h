#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface MKPlayViewController : UIViewController
- (instancetype)initWithGameURL:(NSURL *)url;
/// Home Menu / Artic setup boot path (not a file URL).
- (instancetype)initWithBootPath:(NSString *)path;
@end

NS_ASSUME_NONNULL_END
