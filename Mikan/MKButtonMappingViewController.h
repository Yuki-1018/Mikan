#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, MKButtonMappingMode) {
    MKButtonMappingModeTouch = 0,
    MKButtonMappingModeController,
};

/// Button remapping list. Touch mode: each on-screen slot sends a
/// chosen 3DS button (or none). Controller mode: each 3DS button
/// is assigned by pressing a physical gamepad button
/// (press-to-assign). Changes persist immediately in MKPrefs and
/// apply live; onFinish runs once on every exit path (Done button
/// or swipe-to-dismiss) so a paused game can resume.
@interface MKButtonMappingViewController : UITableViewController
@property (nonatomic, copy, nullable) void (^onFinish)(void);
- (instancetype)initWithMode:(MKButtonMappingMode)mode;
@end

NS_ASSUME_NONNULL_END
