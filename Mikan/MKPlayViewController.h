#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface MKPlayViewController : UIViewController
- (instancetype)initWithGameURL:(NSURL *)url;
/// Home Menu / Artic setup boot path (not a file URL).
- (instancetype)initWithBootPath:(NSString *)path;
/// Standalone controller-layout editor (Settings): same controls
/// and default layout as in game, screen placeholders instead of a
/// running core. Drag controls to reposition; persisted per
/// orientation in MKPrefs.
- (instancetype)initForLayoutEditing;
@end

NS_ASSUME_NONNULL_END
