#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, MKButtonMappingMode) {
    MKButtonMappingModeTouch = 0,      // 3DS on-screen slots only
    MKButtonMappingModeController,     // external gamepad, any system
    MKButtonMappingModeKeyboard,       // hardware keyboard, any system
};

/// Button remapping list for one system. Touch mode: each on-screen
/// slot sends a chosen 3DS button (or none). Controller/keyboard
/// modes: tap a game button, then press a physical gamepad control
/// (buttons, triggers, stick clicks/directions) or keyboard key to
/// assign it; assigning a control that already sends another button
/// asks whether to swap, replace, or cancel. Changes persist per
/// system in MKPrefs and apply live; onFinish runs once on every
/// exit path (Done button or swipe-to-dismiss) so a paused game can
/// resume and rebind its input handlers (listening replaces them).
@interface MKButtonMappingViewController : UITableViewController
    <UIAdaptivePresentationControllerDelegate>
@property (nonatomic, copy, nullable) void (^onFinish)(void);
- (instancetype)initWithMode:(MKButtonMappingMode)mode;
/// systemIdentifier is an MKSystem identifier (@"3ds", @"gba",
/// @"wiiu", ...); displayName is shown in the title.
- (instancetype)initWithMode:(MKButtonMappingMode)mode
          systemIdentifier:(NSString *)systemIdentifier
               displayName:(NSString *)displayName;
@end

NS_ASSUME_NONNULL_END
