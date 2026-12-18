#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Posted on the main queue whenever status/lastSyncDate/lastError change.
extern NSString *const MKCloudSyncStatusDidChangeNotification;
/// Posted on the main queue after remote settings were applied locally.
extern NSString *const MKCloudSyncSettingsDidChangeNotification;

typedef NS_ENUM(NSInteger, MKCloudSyncStatus) {
    MKCloudSyncStatusDisabled = 0, ///< Toggle off (default).
    /// iCloud account missing or this build carries no iCloud
    /// entitlement (unsigned IPA / LiveContainer / sideload resign).
    /// Everything keeps working locally; sync simply does not run.
    MKCloudSyncStatusUnavailable,
    MKCloudSyncStatusIdle,     ///< Last run finished; see lastSyncDate.
    MKCloudSyncStatusSyncing,  ///< A reconcile run is in flight.
    /// Cloud files exist but are still downloading from iCloud; the
    /// run finishes once they arrive (metadata query re-triggers).
    MKCloudSyncStatusWaiting,
    MKCloudSyncStatusError,    ///< See lastErrorMessage.
};

/// iCloud sync for save data, save states and settings.
///
/// - Settings (accent, controller customization, per-game settings,
///   auto-save/perf-overlay toggles, room username, rewind config)
///   sync through NSUbiquitousKeyValueStore with per-key timestamps;
///   the newer change wins per key.
/// - Save data (sdmc title data + extdata, normalized across the
///   per-console id0/id1 folders) and save states (.cst + thumbnails)
///   sync as files in the iCloud Documents container
///   (iCloud.com.yuki1018.mikan, Documents/States + Documents/Saves).
/// - Conflict handling is newer-wins with the losing copy preserved:
///   a local loser goes to Documents/CloudSyncBackups/, a cloud loser
///   (including unresolved iCloud conflict versions) to Backups/ in
///   the container. Deletions are deliberately NOT propagated, so
///   sync can never silently destroy the only copy of a save.
/// - File sync never runs while a game is running (the core may be
///   writing save files); it runs at launch, on foreground, after a
///   game quits, when iCloud reports changes, and on demand.
/// - Without the entitlement/account the status is Unavailable and
///   nothing else changes: local play is unaffected.
@interface MKCloudSync : NSObject

+ (instancetype)sharedSync;

/// User toggle (NSUserDefaults MKCloudSyncEnabled, default off:
/// uploading saves to iCloud is opt-in).
@property (nonatomic, readonly) BOOL enabled;
- (void)setEnabled:(BOOL)enabled;

@property (nonatomic, readonly) MKCloudSyncStatus status;
@property (nonatomic, readonly, nullable) NSDate *lastSyncDate;
@property (nonatomic, readonly, nullable) NSString *lastErrorMessage;

/// Call once at launch: installs observers and, if enabled, starts
/// syncing. Safe to call when iCloud is unavailable.
- (void)start;

/// Request a sync run now (no-op when disabled; file part defers
/// until the running game quits).
- (void)syncNow;

@end

NS_ASSUME_NONNULL_END
