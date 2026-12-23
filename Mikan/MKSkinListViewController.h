#import <UIKit/UIKit.h>
@class MKSystem;

NS_ASSUME_NONNULL_BEGIN

/// Beginner-simple skin management for one system: built-in controls,
/// the legacy background image, and every imported skin that fits the
/// system, with import (Delta .deltaskin / Manic .manicskin /
/// RetroArch overlay .cfg or .zip) and swipe-to-delete. Selecting a
/// row applies it immediately; onSelectionChanged lets a running game
/// re-apply without restarting.
@interface MKSkinListViewController : UITableViewController
@property (nonatomic, copy, nullable) void (^onSelectionChanged)(void);
- (instancetype)initWithSystem:(MKSystem *)system;
@end

/// System picker leading to MKSkinListViewController, for the
/// Settings > Controls entry point.
@interface MKSkinSystemListViewController : UITableViewController
@end

NS_ASSUME_NONNULL_END
