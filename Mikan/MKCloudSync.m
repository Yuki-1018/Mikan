#import "MKCloudSync.h"
#import "MKCore.h"
#import "MKLibrary.h"
#import "MKPrefs.h"
#import <CommonCrypto/CommonDigest.h>
#import <UIKit/UIKit.h>

NSString *const MKCloudSyncStatusDidChangeNotification =
    @"MKCloudSyncStatusDidChangeNotification";
NSString *const MKCloudSyncSettingsDidChangeNotification =
    @"MKCloudSyncSettingsDidChangeNotification";

static NSString *const MKCloudContainerID = @"iCloud.com.yuki1018.mikan";
static NSString *const MKCloudEnabledKey = @"MKCloudSyncEnabled";
static NSString *const MKCloudLastSyncKey = @"MKCloudSyncLastSyncDate";
static NSString *const MKCloudLocalTimestampsKey =
    @"MKCloudSyncSettingsTimestamps";
static NSString *const MKCloudKVSTimestampsKey = @"__MKSettingsTimestamps";
static NSString *const MKZeroID = @"00000000000000000000000000000000";
/// Safety cap: a single file larger than this is skipped (logged),
/// never truncated. Real save/state files are far below it.
static const unsigned long long MKCloudMaxFileSize = 1024ULL * 1024 * 1024;

@interface MKCloudSync ()
@property (nonatomic, assign) MKCloudSyncStatus status;
@property (nonatomic, strong, nullable) NSDate *lastSyncDate;
@property (nonatomic, copy, nullable) NSString *lastErrorMessage;
@end

@implementation MKCloudSync {
    dispatch_queue_t _queue; // serial; all file reconcile runs here
    BOOL _started;
    BOOL _syncing;      // guarded by _queue
    BOOL _pendingSync;  // guarded by _queue
    NSURL *_containerURL; // resolved on _queue; nil = unavailable
    BOOL _containerResolved;
    NSMetadataQuery *_metadataQuery; // main queue
    NSTimer *_timer;                 // main queue
    NSMutableDictionary<NSString *, NSDictionary *> *_manifest; // _queue
    // Settings sync (main queue).
    NSMutableDictionary<NSString *, id> *_lastKnownSettings;
    BOOL _applyingRemoteSettings;
    BOOL _settingsSyncScheduled;
}

+ (instancetype)sharedSync {
    static MKCloudSync *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [MKCloudSync new]; });
    return shared;
}

- (instancetype)init {
    if (self = [super init]) {
        _queue = dispatch_queue_create("com.yuki1018.mikan.cloudsync",
                                       DISPATCH_QUEUE_SERIAL);
        dispatch_set_target_queue(
            _queue, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
        _status = MKCloudSyncStatusDisabled;
        _lastSyncDate = [NSUserDefaults.standardUserDefaults
            objectForKey:MKCloudLastSyncKey];
        if (![_lastSyncDate isKindOfClass:NSDate.class]) _lastSyncDate = nil;
        _lastKnownSettings = [NSMutableDictionary dictionary];
        for (NSString *key in [self syncedSettingKeys]) {
            id value = [NSUserDefaults.standardUserDefaults objectForKey:key];
            if (value) _lastKnownSettings[key] = value;
        }
    }
    return self;
}

- (BOOL)enabled {
    return [NSUserDefaults.standardUserDefaults boolForKey:MKCloudEnabledKey];
}

#pragma mark - Lifecycle

- (void)start {
    if (_started) return;
    _started = YES;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    // Track local setting changes (with timestamps) even while sync
    // is off, so enabling it later can tell which side is newer.
    [center addObserver:self
               selector:@selector(userDefaultsDidChange)
                   name:NSUserDefaultsDidChangeNotification
                 object:nil];
    [center addObserver:self
               selector:@selector(ubiquityIdentityDidChange)
                   name:NSUbiquityIdentityDidChangeNotification
                 object:nil];
    [center addObserver:self
               selector:@selector(applicationWillEnterForeground)
                   name:UIApplicationWillEnterForegroundNotification
                 object:nil];
    // File sync is deferred while a game runs; run it when it quits.
    [center addObserver:self
               selector:@selector(coreDidStop)
                   name:MKCoreDidStopNotification
                 object:nil];
    [center addObserver:self
               selector:@selector(kvsDidChangeExternally:)
                   name:NSUbiquitousKeyValueStoreDidChangeExternallyNotification
                 object:NSUbiquitousKeyValueStore.defaultStore];
    if (self.enabled) {
        [self startEngines];
        [self syncNow];
    } else {
        [self setStatus:MKCloudSyncStatusDisabled error:nil];
    }
}

- (void)setEnabled:(BOOL)enabled {
    [NSUserDefaults.standardUserDefaults setBool:enabled
                                          forKey:MKCloudEnabledKey];
    if (enabled) {
        [self startEngines];
        [self syncNow];
    } else {
        [self stopEngines];
        [self setStatus:MKCloudSyncStatusDisabled error:nil];
    }
}

/// Metadata query + periodic timer (main queue). The container check
/// itself happens on _queue during a sync run; the query is harmless
/// to start before that (it simply finds nothing without entitlement).
- (void)startEngines {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self startEngines]; });
        return;
    }
    if (!_metadataQuery) {
        _metadataQuery = [NSMetadataQuery new];
        _metadataQuery.searchScopes =
            @[ NSMetadataQueryUbiquitousDocumentsScope ];
        _metadataQuery.predicate =
            [NSPredicate predicateWithFormat:@"%K LIKE '*'",
                                             NSMetadataItemFSNameKey];
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserver:self
                   selector:@selector(metadataQueryDidUpdate)
                       name:NSMetadataQueryDidFinishGatheringNotification
                     object:_metadataQuery];
        [center addObserver:self
                   selector:@selector(metadataQueryDidUpdate)
                       name:NSMetadataQueryDidUpdateNotification
                     object:_metadataQuery];
        [_metadataQuery startQuery];
    }
    if (!_timer) {
        __weak MKCloudSync *weakSelf = self;
        _timer = [NSTimer scheduledTimerWithTimeInterval:300
                                                 repeats:YES
                                                   block:^(__unused NSTimer *t) {
                                                       [weakSelf syncNow];
                                                   }];
    }
}

- (void)stopEngines {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self stopEngines]; });
        return;
    }
    [_metadataQuery stopQuery];
    [NSNotificationCenter.defaultCenter
        removeObserver:self
                  name:NSMetadataQueryDidFinishGatheringNotification
                object:_metadataQuery];
    [NSNotificationCenter.defaultCenter
        removeObserver:self
                  name:NSMetadataQueryDidUpdateNotification
                object:_metadataQuery];
    _metadataQuery = nil;
    [_timer invalidate];
    _timer = nil;
}

- (void)applicationWillEnterForeground {
    if (self.enabled) [self syncNow];
}

- (void)coreDidStop {
    if (self.enabled) [self syncNow];
}

- (void)ubiquityIdentityDidChange {
    dispatch_async(_queue, ^{
        self->_containerURL = nil;
        self->_containerResolved = NO;
    });
    if (self.enabled) [self syncNow];
}

- (void)metadataQueryDidUpdate {
    // Cloud contents changed (another device uploaded, or a download
    // we requested finished). Debounce: updates arrive in bursts.
    if (!self.enabled) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(syncNow)
                                               object:nil];
    [self performSelector:@selector(syncNow) withObject:nil afterDelay:2.0];
}

- (void)setStatus:(MKCloudSyncStatus)status error:(NSString *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.status = status;
        self.lastErrorMessage = error;
        [NSNotificationCenter.defaultCenter
            postNotificationName:MKCloudSyncStatusDidChangeNotification
                          object:self];
    });
}

#pragma mark - Settings sync (NSUbiquitousKeyValueStore)

/// Whitelisted NSUserDefaults keys. Deliberately excluded: the room
/// console ID (per-device identity), online-LLE toggles (depend on
/// system files installed on this device), welcome-shown, and the
/// sync toggle itself.
- (NSArray<NSString *> *)syncedSettingKeys {
    return @[
        @"MKAccentIndex", @"MKControllerOpacity", @"MKControllerScale",
        @"MKPerGameSettings", @"MKAutoStateSave", @"MKPerfOverlay",
        @"MKRoomUsername", @"MKRewindEnabled",
        @"MKRewindIntervalSeconds", @"MKRewindLengthSeconds",
    ];
}

- (void)userDefaultsDidChange {
    if (_applyingRemoteSettings) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *timestamps =
        [[defaults dictionaryForKey:MKCloudLocalTimestampsKey] mutableCopy]
            ?: [NSMutableDictionary dictionary];
    BOOL changed = NO;
    for (NSString *key in [self syncedSettingKeys]) {
        id value = [defaults objectForKey:key];
        id known = _lastKnownSettings[key];
        if (value == known || [value isEqual:known]) continue;
        if (value) _lastKnownSettings[key] = value;
        else [_lastKnownSettings removeObjectForKey:key];
        timestamps[key] = @(NSDate.date.timeIntervalSince1970);
        changed = YES;
    }
    if (!changed) return;
    _applyingRemoteSettings = YES; // our own write must not re-stamp
    [defaults setObject:timestamps forKey:MKCloudLocalTimestampsKey];
    _applyingRemoteSettings = NO;
    if (self.enabled) [self scheduleSettingsSync];
}

- (void)scheduleSettingsSync {
    if (_settingsSyncScheduled) return;
    _settingsSyncScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       self->_settingsSyncScheduled = NO;
                       [self reconcileSettings];
                   });
}

- (void)kvsDidChangeExternally:(NSNotification *)note {
    NSNumber *reason =
        note.userInfo[NSUbiquitousKeyValueStoreChangeReasonKey];
    if (reason.integerValue ==
        NSUbiquitousKeyValueStoreQuotaViolationChange) {
        [self setStatus:MKCloudSyncStatusError
                  error:NSLocalizedString(@"settings.cloud.error.quota", nil)];
        return;
    }
    if (self.enabled) [self scheduleSettingsSync];
}

/// Per-key newer-wins between NSUserDefaults and the KVS store.
/// Main queue. No-op when the container is unavailable (the KVS
/// store needs the same entitlement family; without it writes would
/// silently go nowhere, so don't pretend).
- (void)reconcileSettings {
    if (!self.enabled) return;
    __block BOOL available = NO;
    dispatch_sync(_queue, ^{
        available = [self resolveContainer] != nil;
    });
    if (!available) return;

    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSUbiquitousKeyValueStore *kvs = NSUbiquitousKeyValueStore.defaultStore;
    NSMutableDictionary *localTS =
        [[defaults dictionaryForKey:MKCloudLocalTimestampsKey] mutableCopy]
            ?: [NSMutableDictionary dictionary];
    NSMutableDictionary *cloudTS =
        [[kvs dictionaryForKey:MKCloudKVSTimestampsKey] mutableCopy]
            ?: [NSMutableDictionary dictionary];
    BOOL cloudDirty = NO, localDirty = NO, appliedRemote = NO;

    for (NSString *key in [self syncedSettingKeys]) {
        id localValue = [defaults objectForKey:key];
        id cloudValue = [kvs objectForKey:key];
        double lts = [localTS[key] doubleValue];
        double cts = [cloudTS[key] doubleValue];
        if (localValue == cloudValue || [localValue isEqual:cloudValue]) {
            double ts = MAX(lts, cts);
            if (ts > 0 && lts != ts) { localTS[key] = @(ts); localDirty = YES; }
            if (ts > 0 && cts != ts) { cloudTS[key] = @(ts); cloudDirty = YES; }
            continue;
        }
        // Differing values: newer timestamp wins. A side with no
        // timestamp never recorded a change, so the other side wins;
        // both untracked means the cloud copy was explicitly synced
        // by another device while this one only has defaults.
        BOOL cloudWins = cloudValue != nil && cts >= lts;
        if (cloudWins) {
            _applyingRemoteSettings = YES;
            [defaults setObject:cloudValue forKey:key];
            _applyingRemoteSettings = NO;
            _lastKnownSettings[key] = cloudValue;
            if (cts > 0 && lts != cts) { localTS[key] = @(cts); localDirty = YES; }
            appliedRemote = YES;
        } else if (localValue != nil) {
            [kvs setObject:localValue forKey:key];
            double ts = lts > 0 ? lts : NSDate.date.timeIntervalSince1970;
            if (cts != ts) cloudTS[key] = @(ts);
            if (lts == 0) { localTS[key] = @(ts); localDirty = YES; }
            cloudDirty = YES;
        }
    }
    if (localDirty) {
        _applyingRemoteSettings = YES;
        [defaults setObject:localTS forKey:MKCloudLocalTimestampsKey];
        _applyingRemoteSettings = NO;
    }
    if (cloudDirty) {
        [kvs setObject:cloudTS forKey:MKCloudKVSTimestampsKey];
        [kvs synchronize];
    }
    if (appliedRemote) {
        [MKPrefs applyAccentToWindows];
        [NSNotificationCenter.defaultCenter
            postNotificationName:MKCloudSyncSettingsDidChangeNotification
                          object:self];
    }
}

#pragma mark - File sync

- (void)syncNow {
    if (!self.enabled) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self reconcileSettings];
    });
    dispatch_async(_queue, ^{
        if (self->_syncing) {
            self->_pendingSync = YES;
            return;
        }
        self->_syncing = YES;
        [self runFileSync];
        self->_syncing = NO;
        if (self->_pendingSync) {
            self->_pendingSync = NO;
            [self syncNow];
        }
    });
}

/// Resolves (and caches) the ubiquity container. _queue only.
/// URLForUbiquityContainerIdentifier can block, hence the queue.
/// Returns nil when signed out or the build has no entitlement.
- (NSURL *)resolveContainer {
    if (_containerResolved) return _containerURL;
    NSFileManager *fm = NSFileManager.defaultManager;
    if (!fm.ubiquityIdentityToken) {
        _containerURL = nil;
        _containerResolved = YES;
        return nil;
    }
    _containerURL = [fm URLForUbiquityContainerIdentifier:MKCloudContainerID];
    _containerResolved = YES;
    return _containerURL;
}

- (NSURL *)cloudDocumentsURL {
    NSURL *container = [self resolveContainer];
    return container
        ? [container URLByAppendingPathComponent:@"Documents" isDirectory:YES]
        : nil;
}

- (void)runFileSync {
    if (!self.enabled) return;
    NSURL *cloudDocs = [self cloudDocumentsURL];
    if (!cloudDocs) {
        [self setStatus:MKCloudSyncStatusUnavailable error:nil];
        return;
    }
    if (MKCoreSession.sharedSession.running) {
        // The core may be writing save files right now. Settings
        // already synced; files run when the game quits (coreDidStop)
        // or at next launch/foreground.
        NSLog(@"Mikan3D cloud sync: game running, file sync deferred");
        return;
    }
    [self setStatus:MKCloudSyncStatusSyncing error:nil];
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtURL:cloudDocs
        withIntermediateDirectories:YES
                         attributes:nil
                              error:nil];
    [self loadManifest];

    NSDictionary<NSString *, NSDictionary *> *local = [self scanLocalFiles];
    NSDictionary<NSString *, NSDictionary *> *cloud =
        [self scanCloudFiles:cloudDocs];
    NSMutableSet<NSString *> *allPaths =
        [NSMutableSet setWithArray:local.allKeys];
    [allPaths addObjectsFromArray:cloud.allKeys];

    NSInteger pendingDownloads = 0;
    NSInteger failures = 0;
    NSString *firstError = nil;
    NSString *stamp = [self backupStamp];
    NSMutableDictionary<NSString *, NSURL *> *primaryRoots =
        [NSMutableDictionary dictionary];

    for (NSString *rel in allPaths) {
        if (!self.enabled) break; // toggled off mid-run
        NSDictionary *localInfo = local[rel];
        NSDictionary *cloudInfo = cloud[rel];

        if (cloudInfo && ![cloudInfo[@"downloaded"] boolValue]) {
            // Placeholder: a cloud version exists but its content is
            // unknown here. Never upload over it; wait for download.
            NSURL *url = cloudInfo[@"url"];
            [fm startDownloadingUbiquitousItemAtURL:url error:nil];
            pendingDownloads++;
            continue;
        }
        // Preserve unresolved iCloud conflict versions before any
        // reconcile decision touches this file.
        if (cloudInfo)
            [self preserveConflictVersionsForCloudURL:cloudInfo[@"url"]
                                         relativePath:rel
                                            cloudDocs:cloudDocs
                                                stamp:stamp];

        NSError *error = nil;
        BOOL ok = [self reconcileRelativePath:rel
                                    localInfo:localInfo
                                    cloudInfo:cloudInfo
                                    cloudDocs:cloudDocs
                                        stamp:stamp
                                 primaryRoots:primaryRoots
                                        error:&error];
        if (!ok) {
            failures++;
            if (!firstError) firstError = error.localizedDescription;
            NSLog(@"Mikan3D cloud sync: %@ failed: %@", rel, error);
        }
    }

    // Prune manifest entries for files gone from both sides.
    for (NSString *rel in _manifest.allKeys.copy) {
        if (!local[rel] && !cloud[rel])
            [_manifest removeObjectForKey:rel];
    }
    [self saveManifest];

    if (failures > 0) {
        [self setStatus:MKCloudSyncStatusError
                  error:firstError
                      ?: NSLocalizedString(@"settings.cloud.error.generic",
                                           nil)];
    } else if (pendingDownloads > 0) {
        [self setStatus:MKCloudSyncStatusWaiting error:nil];
    } else {
        NSDate *now = NSDate.date;
        [NSUserDefaults.standardUserDefaults setObject:now
                                                forKey:MKCloudLastSyncKey];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.lastSyncDate = now;
        });
        [self setStatus:MKCloudSyncStatusIdle error:nil];
    }
}

/// One file: upload / download / newer-wins-with-backup.
/// Returns NO only on an actual copy failure.
- (BOOL)reconcileRelativePath:(NSString *)rel
                    localInfo:(NSDictionary *)localInfo
                    cloudInfo:(NSDictionary *)cloudInfo
                    cloudDocs:(NSURL *)cloudDocs
                        stamp:(NSString *)stamp
                 primaryRoots:(NSMutableDictionary *)primaryRoots
                        error:(NSError **)error {
    NSURL *cloudURL = [cloudDocs URLByAppendingPathComponent:rel];
    NSDictionary *entry = _manifest[rel];
    NSString *syncedHash = entry[@"hash"];

    if (localInfo && !cloudInfo) {
        if (![self copyFileAtURL:localInfo[@"url"]
                           toURL:cloudURL
                     sourceMtime:localInfo[@"mtime"]
                           error:error])
            return NO;
        [self recordManifestForPath:rel
                          localInfo:localInfo
                          cloudInfo:[self statForURL:cloudURL]
                               hash:[self hashForInfo:localInfo
                                                 entry:entry
                                                  side:@"l"]];
        return YES;
    }
    if (!localInfo && cloudInfo) {
        NSURL *dest = [self localDestinationForRelativePath:rel
                                               primaryRoots:primaryRoots];
        if (!dest) return YES; // unrecognized shape; leave cloud copy alone
        if (![self copyFileAtURL:cloudInfo[@"url"]
                           toURL:dest
                     sourceMtime:cloudInfo[@"mtime"]
                           error:error])
            return NO;
        [self recordManifestForPath:rel
                          localInfo:[self statForURL:dest]
                          cloudInfo:cloudInfo
                               hash:[self hashForInfo:cloudInfo
                                                 entry:entry
                                                  side:@"c"]];
        return YES;
    }
    if (!localInfo || !cloudInfo) return YES;

    NSString *localHash = [self hashForInfo:localInfo entry:entry side:@"l"];
    NSString *cloudHash = [self hashForInfo:cloudInfo entry:entry side:@"c"];
    if (!localHash || !cloudHash) {
        // File changed while hashing (or unreadable): retry next run
        // instead of deciding on a torn read.
        NSLog(@"Mikan3D cloud sync: %@ unstable, deferred", rel);
        return YES;
    }
    if ([localHash isEqualToString:cloudHash]) {
        [self recordManifestForPath:rel
                          localInfo:localInfo
                          cloudInfo:cloudInfo
                               hash:localHash];
        return YES;
    }
    BOOL localChanged = !syncedHash || ![localHash isEqualToString:syncedHash];
    BOOL cloudChanged = !syncedHash || ![cloudHash isEqualToString:syncedHash];
    if (localChanged && !cloudChanged) {
        if (![self copyFileAtURL:localInfo[@"url"]
                           toURL:cloudURL
                     sourceMtime:localInfo[@"mtime"]
                           error:error])
            return NO;
        [self recordManifestForPath:rel
                          localInfo:localInfo
                          cloudInfo:[self statForURL:cloudURL]
                               hash:localHash];
        return YES;
    }
    if (cloudChanged && !localChanged) {
        NSURL *dest = localInfo[@"url"];
        if (![self copyFileAtURL:cloudInfo[@"url"]
                           toURL:dest
                     sourceMtime:cloudInfo[@"mtime"]
                           error:error])
            return NO;
        [self recordManifestForPath:rel
                          localInfo:[self statForURL:dest]
                          cloudInfo:cloudInfo
                               hash:cloudHash];
        return YES;
    }
    // Both sides changed (or first sync with differing copies):
    // newer wins, loser is backed up first. Never silent loss.
    NSDate *localMtime = localInfo[@"mtime"];
    NSDate *cloudMtime = cloudInfo[@"mtime"];
    if ([localMtime compare:cloudMtime] != NSOrderedAscending) {
        NSURL *backup = [[cloudDocs URLByAppendingPathComponent:@"Backups"
                                                     isDirectory:YES]
            URLByAppendingPathComponent:[stamp stringByAppendingPathComponent:rel]];
        if (![self copyFileAtURL:cloudInfo[@"url"]
                           toURL:backup
                     sourceMtime:cloudMtime
                           error:error])
            return NO;
        if (![self copyFileAtURL:localInfo[@"url"]
                           toURL:cloudURL
                     sourceMtime:localMtime
                           error:error])
            return NO;
        [self recordManifestForPath:rel
                          localInfo:localInfo
                          cloudInfo:[self statForURL:cloudURL]
                               hash:localHash];
    } else {
        NSURL *backup = [[MKLibrary.sharedLibrary.documentsDirectory
            URLByAppendingPathComponent:@"CloudSyncBackups" isDirectory:YES]
            URLByAppendingPathComponent:[stamp stringByAppendingPathComponent:rel]];
        if (![self copyFileAtURL:localInfo[@"url"]
                           toURL:backup
                     sourceMtime:localMtime
                           error:error])
            return NO;
        if (![self copyFileAtURL:cloudInfo[@"url"]
                           toURL:localInfo[@"url"]
                     sourceMtime:cloudMtime
                           error:error])
            return NO;
        [self recordManifestForPath:rel
                          localInfo:[self statForURL:localInfo[@"url"]]
                          cloudInfo:cloudInfo
                               hash:cloudHash];
    }
    NSLog(@"Mikan3D cloud sync: conflict on %@ resolved newer-wins, "
          @"loser backed up (%@)", rel, stamp);
    return YES;
}

#pragma mark - Scanning

static BOOL MKIsHex8(NSString *s) {
    if (s.length != 8) return NO;
    NSCharacterSet *hex =
        [NSCharacterSet characterSetWithCharactersInString:
                            @"0123456789abcdefABCDEF"];
    return [s rangeOfCharacterFromSet:hex.invertedSet].location == NSNotFound;
}

/// Valid sync-relative shapes:
///   States/<name>.cst|png
///   Saves/title/<hi>/<lo>/data/<...>
///   Saves/extdata/<hi>/<lo>/<...>
static BOOL MKIsValidSyncPath(NSString *rel) {
    if ([rel containsString:@".."]) return NO;
    NSArray<NSString *> *parts = [rel componentsSeparatedByString:@"/"];
    if (parts.count == 2 && [parts[0] isEqualToString:@"States"]) {
        NSString *ext = parts[1].pathExtension.lowercaseString;
        return [ext isEqualToString:@"cst"] || [ext isEqualToString:@"png"];
    }
    if (parts.count >= 6 && [parts[0] isEqualToString:@"Saves"] &&
        [parts[1] isEqualToString:@"title"] && MKIsHex8(parts[2]) &&
        MKIsHex8(parts[3]) && [parts[4] isEqualToString:@"data"])
        return YES;
    if (parts.count >= 5 && [parts[0] isEqualToString:@"Saves"] &&
        [parts[1] isEqualToString:@"extdata"] && MKIsHex8(parts[2]) &&
        MKIsHex8(parts[3]))
        return YES;
    return NO;
}

- (NSDictionary *)statForURL:(NSURL *)url {
    NSDictionary *attrs =
        [NSFileManager.defaultManager attributesOfItemAtPath:url.path
                                                       error:nil];
    if (!attrs || attrs.fileType != NSFileTypeRegular) return nil;
    return @{
        @"url" : url,
        @"size" : @(attrs.fileSize),
        @"mtime" : attrs.fileModificationDate ?: NSDate.distantPast,
        @"downloaded" : @YES,
    };
}

/// Local files keyed by sync-relative path. Save trees are scanned
/// across every id0/id1 root and normalized (ids stripped); when the
/// same save exists under several roots the newest copy is the one
/// that syncs.
- (NSDictionary<NSString *, NSDictionary *> *)scanLocalFiles {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    NSFileManager *fm = NSFileManager.defaultManager;
    void (^add)(NSString *, NSURL *) = ^(NSString *rel, NSURL *url) {
        if (!MKIsValidSyncPath(rel)) return;
        NSNumber *isLink = nil;
        [url getResourceValue:&isLink
                       forKey:NSURLIsSymbolicLinkKey
                        error:nil];
        if (isLink.boolValue) return;
        NSDictionary *stat = [self statForURL:url];
        if (!stat) return;
        if ([stat[@"size"] unsignedLongLongValue] > MKCloudMaxFileSize) {
            NSLog(@"Mikan3D cloud sync: skipping oversized %@", rel);
            return;
        }
        NSDictionary *existing = result[rel];
        if (!existing ||
            [stat[@"mtime"] compare:existing[@"mtime"]] ==
                NSOrderedDescending)
            result[rel] = stat;
    };

    NSURL *states = MKLibrary.sharedLibrary.statesDirectory;
    for (NSURL *file in [fm contentsOfDirectoryAtURL:states
                          includingPropertiesForKeys:nil
                                             options:NSDirectoryEnumerationSkipsHiddenFiles
                                               error:nil]) {
        add([@"States" stringByAppendingPathComponent:file.lastPathComponent],
            file);
    }

    for (NSURL *root in [self sdmcRoots]) {
        for (NSString *kind in @[ @"title", @"extdata" ]) {
            NSURL *kindDir = [root URLByAppendingPathComponent:kind
                                                  isDirectory:YES];
            NSDirectoryEnumerator<NSURL *> *walker =
                [fm enumeratorAtURL:kindDir
                    includingPropertiesForKeys:@[ NSURLIsDirectoryKey ]
                                       options:NSDirectoryEnumerationSkipsHiddenFiles
                                  errorHandler:nil];
            for (NSURL *file in walker) {
                NSNumber *isDir = nil;
                [file getResourceValue:&isDir
                               forKey:NSURLIsDirectoryKey
                                error:nil];
                NSString *tail = [file.path
                    substringFromIndex:root.path.length];
                if (isDir.boolValue) {
                    // Prune installed-title content etc.: under
                    // title/<hi>/<lo>/ only data/ syncs, and walking
                    // multi-GB content trees every run is waste.
                    NSArray<NSString *> *parts =
                        [tail componentsSeparatedByString:@"/"];
                    // tail is "/title/<hi>/<lo>/<dir>".
                    if (parts.count == 5 &&
                        [parts[1] isEqualToString:@"title"] &&
                        ![parts[4] isEqualToString:@"data"])
                        [walker skipDescendants];
                    continue;
                }
                if ([tail hasPrefix:@"/"])
                    tail = [tail substringFromIndex:1];
                // title/<hi>/<lo>/data/... and extdata/<hi>/<lo>/...
                // only; installed content (ROMs) never syncs. The
                // valid-path check enforces the shape.
                add([@"Saves" stringByAppendingPathComponent:tail], file);
            }
        }
    }
    return result;
}

/// Cloud files keyed by sync-relative path, including not-yet-
/// downloaded placeholders (".<name>.icloud" entries).
- (NSDictionary<NSString *, NSDictionary *> *)scanCloudFiles:(NSURL *)cloudDocs {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDirectoryEnumerator<NSURL *> *walker =
        [fm enumeratorAtURL:cloudDocs
            includingPropertiesForKeys:@[ NSURLIsDirectoryKey ]
                               options:0
                          errorHandler:nil];
    for (NSURL *file in walker) {
        NSNumber *isDir = nil;
        [file getResourceValue:&isDir forKey:NSURLIsDirectoryKey error:nil];
        if (isDir.boolValue) continue;
        NSString *rel = [file.path substringFromIndex:cloudDocs.path.length];
        if ([rel hasPrefix:@"/"]) rel = [rel substringFromIndex:1];
        if ([rel hasPrefix:@"Backups/"]) continue;
        BOOL placeholder = NO;
        if ([file.lastPathComponent hasPrefix:@"."] &&
            [file.pathExtension isEqualToString:@"icloud"]) {
            // ".<name>.icloud" placeholder for "<name>".
            NSString *name = [file.lastPathComponent
                substringWithRange:NSMakeRange(
                                       1, file.lastPathComponent.length - 1 -
                                              @".icloud".length)];
            NSString *dir = rel.stringByDeletingLastPathComponent;
            rel = dir.length ? [dir stringByAppendingPathComponent:name]
                             : name;
            placeholder = YES;
        }
        if (!MKIsValidSyncPath(rel)) continue;
        NSURL *realURL = [cloudDocs URLByAppendingPathComponent:rel];
        if (placeholder) {
            if (!result[rel]) {
                result[rel] = @{
                    @"url" : realURL,
                    @"size" : @0,
                    @"mtime" : NSDate.distantPast,
                    @"downloaded" : @NO,
                };
            }
            continue;
        }
        NSDictionary *stat = [self statForURL:realURL];
        if (stat) result[rel] = stat;
    }
    return result;
}

/// Every sdmc/Nintendo 3DS/<id0>/<id1> root that exists, plus the
/// zero-id root (where save import/export and a fresh core put data).
- (NSArray<NSURL *> *)sdmcRoots {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *base = [[MKLibrary.sharedLibrary.coreUserDirectory
        URLByAppendingPathComponent:@"sdmc" isDirectory:YES]
        URLByAppendingPathComponent:@"Nintendo 3DS" isDirectory:YES];
    NSMutableArray<NSURL *> *roots = [NSMutableArray array];
    NSURL *zeroRoot = [[base URLByAppendingPathComponent:MKZeroID
                                             isDirectory:YES]
        URLByAppendingPathComponent:MKZeroID isDirectory:YES];
    [roots addObject:zeroRoot];
    for (NSURL *id0 in [fm contentsOfDirectoryAtURL:base
                         includingPropertiesForKeys:nil
                                            options:NSDirectoryEnumerationSkipsHiddenFiles
                                              error:nil]) {
        if ([id0.lastPathComponent isEqualToString:MKZeroID]) continue;
        for (NSURL *id1 in [fm contentsOfDirectoryAtURL:id0
                             includingPropertiesForKeys:nil
                                                options:NSDirectoryEnumerationSkipsHiddenFiles
                                                  error:nil]) {
            [roots addObject:id1];
        }
    }
    return roots;
}

/// Where a downloaded save belongs locally: the root that already
/// holds this title (installed content first, then existing data),
/// else the zero-id root. Writing into a foreign id0/id1 tree the
/// core never reads would make the download invisible.
- (NSURL *)localDestinationForRelativePath:(NSString *)rel
                              primaryRoots:(NSMutableDictionary *)primaryRoots {
    if ([rel hasPrefix:@"States/"]) {
        return [MKLibrary.sharedLibrary.statesDirectory
            URLByAppendingPathComponent:rel.lastPathComponent];
    }
    NSArray<NSString *> *parts = [rel componentsSeparatedByString:@"/"];
    if (parts.count < 5) return nil;
    NSString *hi = parts[2], *lo = parts[3];
    NSString *titleKey = [NSString stringWithFormat:@"%@/%@", hi, lo];
    NSURL *root = primaryRoots[titleKey];
    if (!root) {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSArray<NSURL *> *roots = [self sdmcRoots];
        root = roots.firstObject; // zero root fallback
        for (NSString *probe in @[
                 [NSString stringWithFormat:@"title/%@/%@/content", hi, lo],
                 [NSString stringWithFormat:@"title/%@/%@/data", hi, lo],
                 [NSString stringWithFormat:@"extdata/%@/%@", hi, lo],
             ]) {
            BOOL found = NO;
            for (NSURL *candidate in roots) {
                if ([fm fileExistsAtPath:
                            [candidate URLByAppendingPathComponent:probe].path]) {
                    root = candidate;
                    found = YES;
                    break;
                }
            }
            if (found) break;
        }
        primaryRoots[titleKey] = root;
    }
    NSString *tail = [[parts subarrayWithRange:NSMakeRange(1, parts.count - 1)]
        componentsJoinedByString:@"/"];
    return [root URLByAppendingPathComponent:tail];
}

#pragma mark - Copy / hash / manifest helpers

/// Coordinated copy (required for ubiquitous files), preserving the
/// source modification date so newer-wins stays stable across runs.
- (BOOL)copyFileAtURL:(NSURL *)src
                toURL:(NSURL *)dst
          sourceMtime:(NSDate *)mtime
                error:(NSError **)error {
    NSFileCoordinator *coordinator = [NSFileCoordinator new];
    __block BOOL ok = NO;
    __block NSError *copyError = nil;
    [coordinator coordinateReadingItemAtURL:src
                                    options:0
                           writingItemAtURL:dst
                                    options:NSFileCoordinatorWritingForReplacing
                                      error:error
                                 byAccessor:^(NSURL *newSrc, NSURL *newDst) {
        NSFileManager *fm = NSFileManager.defaultManager;
        [fm createDirectoryAtURL:newDst.URLByDeletingLastPathComponent
            withIntermediateDirectories:YES
                             attributes:nil
                                  error:nil];
        // Copy to a temp sibling, then replace, so a failed copy
        // never leaves a truncated destination behind.
        NSURL *temp = [newDst.URLByDeletingLastPathComponent
            URLByAppendingPathComponent:
                [NSString stringWithFormat:@".mikan-sync-%@",
                                           NSUUID.UUID.UUIDString]];
        if (![fm copyItemAtURL:newSrc toURL:temp error:&copyError]) return;
        if (mtime) {
            [fm setAttributes:@{NSFileModificationDate : mtime}
                 ofItemAtPath:temp.path
                        error:nil];
        }
        if ([fm fileExistsAtPath:newDst.path])
            [fm removeItemAtURL:newDst error:nil];
        ok = [fm moveItemAtURL:temp toURL:newDst error:&copyError];
        if (!ok) [fm removeItemAtURL:temp error:nil];
    }];
    if (!ok && error && !*error) *error = copyError;
    return ok;
}

- (void)preserveConflictVersionsForCloudURL:(NSURL *)url
                               relativePath:(NSString *)rel
                                  cloudDocs:(NSURL *)cloudDocs
                                      stamp:(NSString *)stamp {
    NSArray<NSFileVersion *> *conflicts =
        [NSFileVersion unresolvedConflictVersionsOfItemAtURL:url];
    if (conflicts.count == 0) return;
    NSInteger index = 0;
    for (NSFileVersion *version in conflicts) {
        NSString *name = [NSString
            stringWithFormat:@"%@.conflict-%ld", rel, (long)++index];
        NSURL *backup = [[cloudDocs URLByAppendingPathComponent:@"Backups"
                                                     isDirectory:YES]
            URLByAppendingPathComponent:
                [[@"conflicts-" stringByAppendingString:stamp]
                    stringByAppendingPathComponent:name]];
        [self copyFileAtURL:version.URL
                      toURL:backup
                sourceMtime:version.modificationDate
                      error:nil];
        version.resolved = YES;
    }
    [NSFileVersion removeOtherVersionsOfItemAtURL:url error:nil];
    NSLog(@"Mikan3D cloud sync: preserved %lu iCloud conflict "
          @"version(s) of %@ in Backups/",
          (unsigned long)conflicts.count, rel);
}

/// SHA-256 of a file, or nil if it changed while being read.
/// Reuses the manifest hash when size+mtime are unchanged, so a
/// steady-state sync does not re-hash every state file.
- (NSString *)hashForInfo:(NSDictionary *)info
                    entry:(NSDictionary *)entry
                     side:(NSString *)side {
    if (entry[@"hash"] &&
        [entry[[side stringByAppendingString:@"size"]]
            isEqual:info[@"size"]] &&
        [entry[[side stringByAppendingString:@"mtime"]]
            isEqual:@(llround([info[@"mtime"] timeIntervalSince1970] *
                              1000.0))])
        return entry[@"hash"];
    NSURL *url = info[@"url"];
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingFromURL:url
                                                              error:nil];
    if (!handle) return nil;
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    @try {
        while (YES) {
            NSData *chunk = [handle readDataOfLength:1024 * 1024];
            if (chunk.length == 0) break;
            CC_SHA256_Update(&ctx, chunk.bytes, (CC_LONG)chunk.length);
        }
    } @catch (__unused NSException *exception) {
        [handle closeFile];
        return nil;
    }
    [handle closeFile];
    NSDictionary *after = [self statForURL:url];
    if (!after || ![after[@"size"] isEqual:info[@"size"]] ||
        llround([after[@"mtime"] timeIntervalSince1970] * 1000.0) !=
            llround([info[@"mtime"] timeIntervalSince1970] * 1000.0))
        return nil; // changed under us; decide next run
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &ctx);
    NSMutableString *hex =
        [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++)
        [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

- (void)recordManifestForPath:(NSString *)rel
                    localInfo:(NSDictionary *)localInfo
                    cloudInfo:(NSDictionary *)cloudInfo
                         hash:(NSString *)hash {
    if (!hash) return;
    NSMutableDictionary *entry = [NSMutableDictionary dictionary];
    entry[@"hash"] = hash;
    if (localInfo) {
        entry[@"lsize"] = localInfo[@"size"];
        entry[@"lmtime"] =
            @(llround([localInfo[@"mtime"] timeIntervalSince1970] * 1000.0));
    }
    if (cloudInfo) {
        entry[@"csize"] = cloudInfo[@"size"];
        entry[@"cmtime"] =
            @(llround([cloudInfo[@"mtime"] timeIntervalSince1970] * 1000.0));
    }
    _manifest[rel] = entry;
}

- (NSURL *)manifestURL {
    NSURL *support = [NSFileManager.defaultManager
        URLsForDirectory:NSApplicationSupportDirectory
               inDomains:NSUserDomainMask]
                         .firstObject;
    NSURL *dir = [support URLByAppendingPathComponent:@"Mikan"
                                          isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir
                           withIntermediateDirectories:YES
                                            attributes:nil
                                                 error:nil];
    return [dir URLByAppendingPathComponent:@"CloudSyncManifest.plist"];
}

- (void)loadManifest {
    if (_manifest) return;
    NSDictionary *stored =
        [NSDictionary dictionaryWithContentsOfURL:[self manifestURL]];
    _manifest = stored ? [stored mutableCopy]
                       : [NSMutableDictionary dictionary];
}

- (void)saveManifest {
    [_manifest writeToURL:[self manifestURL] atomically:YES];
}

- (NSString *)backupStamp {
    NSDateFormatter *fmt = [NSDateFormatter new];
    fmt.dateFormat = @"yyyyMMdd-HHmmss";
    fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    return [fmt stringFromDate:NSDate.date];
}

@end
