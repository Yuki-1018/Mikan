#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Shared MOD / cheat import flow (document picker, plan, overwrite
/// confirmation, install, result message) used by the library
/// long-press menu and the per-game Cheats & MODs screen, so the two
/// entry points cannot drift apart. The presenting view controller
/// must keep the helper alive until completion runs. busyHandler is
/// called on the main queue while planning/installing runs in the
/// background, so the presenter can show a spinner.
@interface MKAddonsImportHelper : NSObject
- (void)importModForTitleID:(uint64_t)titleID
         fromViewController:(UIViewController *)presenter
                busyHandler:(nullable void (^)(BOOL busy))busyHandler
                 completion:(nullable void (^)(void))completion;
- (void)importCheatsForTitleID:(uint64_t)titleID
            fromViewController:(UIViewController *)presenter
                   busyHandler:(nullable void (^)(BOOL busy))busyHandler
                    completion:(nullable void (^)(void))completion;
@end

/// Per-game Cheats & MODs management for 3DS titles: what is
/// installed (code patch, RomFS/ExeFS files, textures, cheat file),
/// import, code-patch enable/disable, delete, and plain diagnostics
/// (expected folder, title-ID match, shadow patch files, update
/// version). Pushed from the library long-press menu; tapping a game
/// still launches it immediately.
@interface MKGameAddonsViewController : UITableViewController
- (instancetype)initWithGameURL:(NSURL *)gameURL;
@end

NS_ASSUME_NONNULL_END
