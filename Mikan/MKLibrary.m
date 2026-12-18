#import "MKLibrary.h"
#import "MKSystem.h"

@implementation MKLibrary

+ (instancetype)sharedLibrary {
    static MKLibrary *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [MKLibrary new]; });
    return shared;
}

- (NSURL *)documentsDirectory {
    return [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                inDomains:NSUserDomainMask].firstObject;
}

- (NSURL *)gamesDirectory  { return [self.documentsDirectory URLByAppendingPathComponent:@"Games" isDirectory:YES]; }
- (NSURL *)systemDirectory { return [self.documentsDirectory URLByAppendingPathComponent:@"System" isDirectory:YES]; }
- (NSURL *)savesDirectory  { return [self.documentsDirectory URLByAppendingPathComponent:@"Saves" isDirectory:YES]; }
- (NSURL *)statesDirectory { return [self.documentsDirectory URLByAppendingPathComponent:@"States" isDirectory:YES]; }
- (NSURL *)cheatsDirectory { return [self.documentsDirectory URLByAppendingPathComponent:@"Cheats" isDirectory:YES]; }
- (NSURL *)coversDirectory { return [self.documentsDirectory URLByAppendingPathComponent:@"Covers" isDirectory:YES]; }

- (NSURL *)coverURLForTitleID:(uint64_t)titleID {
    NSString *name = [NSString stringWithFormat:@"%016llX.png",
                      (unsigned long long)titleID];
    return [self.coversDirectory URLByAppendingPathComponent:name];
}

- (NSURL *)coreUserDirectory {
    // Documents/Core, visible in the Files app, so users can manually
    // place system files dumped from their own 3DS (nand/, sdmc/,
    // sysdata/, config/, sdmc/luma/, ...).
    return [self.documentsDirectory URLByAppendingPathComponent:@"Core" isDirectory:YES];
}

/// Pre-move location of the core user directory (not user-visible).
- (NSURL *)legacyCoreUserDirectory {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                          inDomains:NSUserDomainMask].firstObject;
    return [[support URLByAppendingPathComponent:@"Mikan" isDirectory:YES]
               URLByAppendingPathComponent:@"Core" isDirectory:YES];
}

/// One-time migration from Application Support to Documents/Core.
/// Per-item move; existing files in Documents/Core are never overwritten
/// and conflicting legacy items are left in place, so no user data is lost.
- (void)migrateLegacyCoreDirectoryIfNeeded {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *legacy = self.legacyCoreUserDirectory;
    NSURL *core = self.coreUserDirectory;
    if ([legacy.path isEqualToString:core.path]) return;
    NSArray<NSString *> *items =
        [fm contentsOfDirectoryAtPath:legacy.path error:nil];
    if (items.count == 0) return;
    [fm createDirectoryAtURL:core withIntermediateDirectories:YES
                  attributes:nil error:nil];
    NSInteger moved = 0, skipped = 0;
    for (NSString *item in items) {
        NSURL *from = [legacy URLByAppendingPathComponent:item];
        NSURL *to = [core URLByAppendingPathComponent:item];
        if ([fm fileExistsAtPath:to.path]) { skipped++; continue; }
        if ([fm moveItemAtURL:from toURL:to error:nil]) moved++;
        else skipped++;
    }
    NSLog(@"Mikan3D: core directory migration moved %ld item(s), skipped %ld",
          (long)moved, (long)skipped);
}

- (void)prepareDirectories {
    // Once per process: this is reached from Settings rendering via
    // PrepareUserDirectory, and directory creation + migration checks
    // must not run per cell. resetSystemFiles recreates what it moves.
    static BOOL prepared;
    if (prepared) return;
    prepared = YES;
    [self migrateLegacyCoreDirectoryIfNeeded];
    NSMutableArray<NSURL *> *dirs = [NSMutableArray arrayWithArray:@[
        self.gamesDirectory, self.systemDirectory, self.savesDirectory,
        self.statesDirectory, self.cheatsDirectory, self.coversDirectory,
        self.coreUserDirectory]];
    // Subdirectories users may fill manually; create them up front so the
    // layout is visible in the Files app.
    for (NSString *name in @[@"nand", @"sdmc", @"sysdata", @"config"]) {
        [dirs addObject:[self.coreUserDirectory URLByAppendingPathComponent:name
                                                                isDirectory:YES]];
    }
    for (NSURL *dir in dirs) {
        [NSFileManager.defaultManager createDirectoryAtURL:dir
                               withIntermediateDirectories:YES
                                                attributes:nil
                                                     error:nil];
    }
    [self writeCoreReadmeIfNeeded];
}

/// Explain the Core/ layout in place; written once, never overwritten.
- (void)writeCoreReadmeIfNeeded {
    NSURL *readme = [self.coreUserDirectory URLByAppendingPathComponent:@"README.txt"];
    if ([NSFileManager.defaultManager fileExistsAtPath:readme.path]) return;
    NSString *text =
        @"Mikan3D Core folder / Coreフォルダについて\n"
        @"========================================\n\n"
        @"This is the emulator core's user directory. You can place files\n"
        @"dumped from your own 3DS here manually (Files app > Mikan3D > Core).\n"
        @"Mikan3D does not include any system files. Only use files from\n"
        @"your own console; do not download or share them.\n\n"
        @"Layout:\n"
        @"  nand/      NAND contents from your console (system titles,\n"
        @"             certificates, movable.sed, Home Menu data)\n"
        @"  sdmc/      SD card contents (Nintendo 3DS/..., installed titles,\n"
        @"             saves). Put the luma folder at sdmc/luma/.\n"
        @"  sysdata/   keys.txt (AES keys), seeddb.bin, etc.\n"
        @"  config/    Core configuration\n"
        @"  cheats/    Cheat files (linked to Documents/Cheats)\n"
        @"  states/    Save states (linked to Documents/States)\n"
        @"  cache/     Regenerable caches (safe to delete)\n\n"
        @"Artic setup (Settings > Online) fills nand/ and sdmc/ for you;\n"
        @"manual placement is an alternative if you already have a dump.\n\n"
        @"----------------------------------------\n\n"
        @"ここはエミュレータコアのユーザーディレクトリです。自分の3DSから\n"
        @"ダンプしたファイルを、ファイルアプリの「Mikan3D > Core」に自分で\n"
        @"配置できます。Mikan3Dにシステムファイルは含まれていません。\n"
        @"自分の本体から取得したファイルだけを使ってください。\n"
        @"ダウンロードや共有はしないでください。\n\n"
        @"配置先:\n"
        @"  nand/      本体のNAND（システムタイトル、証明書、movable.sed、\n"
        @"             ホームメニューのデータ）\n"
        @"  sdmc/      SDカードの中身（Nintendo 3DS/...、インストール済み\n"
        @"             タイトル、セーブデータ）。lumaフォルダは sdmc/luma/ へ。\n"
        @"  sysdata/   keys.txt（AESキー）、seeddb.bin など\n"
        @"  config/    コアの設定\n"
        @"  cheats/    チートファイル（Documents/Cheats へのリンク）\n"
        @"  states/    ステートセーブ（Documents/States へのリンク）\n"
        @"  cache/     再生成できるキャッシュ（消しても問題ありません）\n\n"
        @"設定 > オンライン のArticセットアップでも nand/ と sdmc/ は\n"
        @"自動で配置されます。手動配置は、既にダンプを持っている場合の\n"
        @"代替手段です。\n";
    [text writeToURL:readme atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

+ (BOOL)isGameFileURL:(NSURL *)url {
    // All systems in the registry (3DS via Azahar, others via libretro
    // cores). Only systems with a bundled core are registered.
    return [MKSystemRegistry systemForFileURL:url] != nil;
}

- (NSArray<NSURL *> *)gameFiles {
    NSArray<NSURL *> *contents =
        [NSFileManager.defaultManager contentsOfDirectoryAtURL:self.gamesDirectory
                                    includingPropertiesForKeys:nil
                                                       options:NSDirectoryEnumerationSkipsHiddenFiles
                                                         error:nil] ?: @[];
    NSMutableArray<NSURL *> *games = [NSMutableArray array];
    for (NSURL *url in contents) {
        if ([MKLibrary isGameFileURL:url]) [games addObject:url];
    }
    // Installed titles (CIA games) live on the core SD card:
    // sdmc/Nintendo 3DS/<id0>/<id1>/title/00040000/<lo>/content/*.app
    // Updates (0004000e) and DLC (0004008c) are not listed; the core
    // applies them to the base game automatically.
    NSURL *sdmc = [self.coreUserDirectory URLByAppendingPathComponent:@"sdmc" isDirectory:YES];
    NSDirectoryEnumerator<NSURL *> *walker =
        [NSFileManager.defaultManager enumeratorAtURL:sdmc
                           includingPropertiesForKeys:@[NSURLFileSizeKey]
                                              options:NSDirectoryEnumerationSkipsHiddenFiles
                                         errorHandler:nil];
    NSMutableDictionary<NSString *, NSURL *> *installed = [NSMutableDictionary dictionary];
    for (NSURL *url in walker) {
        NSArray<NSString *> *parts = url.pathComponents;
        if (![url.pathExtension.lowercaseString isEqualToString:@"app"]) continue;
        NSUInteger titleIdx = [parts indexOfObject:@"title"];
        if (titleIdx == NSNotFound || titleIdx + 2 >= parts.count) continue;
        if (![parts[titleIdx + 1] isEqualToString:@"00040000"]) continue;
        NSString *key = parts[titleIdx + 2];
        NSURL *existing = installed[key];
        if (!existing) { installed[key] = url; continue; }
        NSNumber *a = nil, *b = nil;
        [url getResourceValue:&a forKey:NSURLFileSizeKey error:nil];
        [existing getResourceValue:&b forKey:NSURLFileSizeKey error:nil];
        if (a.longLongValue > b.longLongValue) installed[key] = url;
    }
    [games addObjectsFromArray:installed.allValues];
    [games sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
        return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
    }];
    return games;
}

- (NSURL *)importGameFileAtURL:(NSURL *)url error:(NSError **)error {
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSURL *destination = [self.gamesDirectory URLByAppendingPathComponent:url.lastPathComponent];
    if ([NSFileManager.defaultManager fileExistsAtPath:destination.path]) {
        [NSFileManager.defaultManager removeItemAtURL:destination error:nil];
    }
    BOOL ok = [NSFileManager.defaultManager copyItemAtURL:url toURL:destination error:error];
    if (scoped) [url stopAccessingSecurityScopedResource];
    return ok ? destination : nil;
}

- (BOOL)removeGameFileAtURL:(NSURL *)url error:(NSError **)error {
    return [NSFileManager.defaultManager removeItemAtURL:url error:error];
}

- (NSURL *)aesKeysURL {
    // Current Azahar reads sysdata/keys.txt; the import UI also accepts
    // the legacy aes_keys.txt name and stores it under the current name.
    return [self.systemDirectory URLByAppendingPathComponent:@"keys.txt"];
}

- (BOOL)hasAESKeys {
    return [NSFileManager.defaultManager fileExistsAtPath:self.aesKeysURL.path];
}

- (NSInteger)validateAESKeysAtURL:(NSURL *)url {
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSString *text = [NSString stringWithContentsOfURL:url
                                              encoding:NSUTF8StringEncoding
                                                 error:nil];
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (!text) return -1;
    NSCharacterSet *hex = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"];
    NSInteger count = 0;
    for (NSString *rawLine in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *line = [rawLine stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (line.length == 0 || [line hasPrefix:@"#"] || [line hasPrefix:@";"]) continue;
        NSRange eq = [line rangeOfString:@"="];
        if (eq.location == NSNotFound) return -1;
        NSString *name = [[line substringToIndex:eq.location]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        NSString *value = [[line substringFromIndex:eq.location + 1]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (name.length == 0 || value.length == 0 || (value.length % 2) != 0) return -1;
        if ([value rangeOfCharacterFromSet:hex.invertedSet].location != NSNotFound) return -1;
        count++;
    }
    return count > 0 ? count : -1;
}

- (BOOL)importAESKeysAtURL:(NSURL *)url error:(NSError **)error {
    if ([self validateAESKeysAtURL:url] < 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"MKLibrary" code:1 userInfo:@{
                NSLocalizedDescriptionKey: NSLocalizedString(@"error.keys.invalidFormat", nil)
            }];
        }
        return NO;
    }
    BOOL scoped = [url startAccessingSecurityScopedResource];
    if ([NSFileManager.defaultManager fileExistsAtPath:self.aesKeysURL.path]) {
        [NSFileManager.defaultManager removeItemAtURL:self.aesKeysURL error:nil];
    }
    BOOL ok = [NSFileManager.defaultManager copyItemAtURL:url toURL:self.aesKeysURL error:error];
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (ok) [self invalidateSystemFileCache];
    return ok;
}

#pragma mark - System file validation

static BOOL MKIsDirectory(NSString *path) {
    BOOL isDir = NO;
    return [NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&isDir] && isDir;
}

static BOOL MKIsNonEmptyFile(NSString *path) {
    NSDictionary *attrs =
        [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    return attrs.fileType == NSFileTypeRegular && attrs.fileSize > 0;
}

/// Any entry directly inside dir. Deliberately shallow: the NAND/SD
/// trees can hold tens of thousands of files, and this runs from
/// Settings rendering. Artic/manual placement always creates
/// top-level entries (private/, rw/, the title tree, ...).
static BOOL MKDirHasEntries(NSString *dir) {
    return [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir
                                                             error:nil].count > 0;
}

- (BOOL)systemFilesNotPlaced {
    NSString *core = self.coreUserDirectory.path;
    // prepareDirectories creates empty nand/sdmc/sysdata/config, so
    // placement is judged by actual content, not directories.
    return !MKDirHasEntries([core stringByAppendingPathComponent:@"nand"]) &&
           !MKIsNonEmptyFile([core stringByAppendingPathComponent:@"sysdata/otp.bin"]);
}

// Cached validation. The fingerprint stats only the directories and
// files the checks look at (no tree walks); explicit invalidation
// covers Artic setup / import / reset, where contents change deep
// inside the tree without touching these mtimes.
static NSArray<NSDictionary<NSString *, NSString *> *> *g_issuesCache;
static NSString *g_issuesFingerprint;

- (NSString *)systemFileFingerprint {
    NSString *core = self.coreUserDirectory.path;
    NSArray<NSString *> *paths = @[
        core,
        [core stringByAppendingPathComponent:@"nand"],
        [core stringByAppendingPathComponent:@"nand/private"],
        [core stringByAppendingPathComponent:@"nand/private/movable.sed"],
        [core stringByAppendingPathComponent:@"nand/rw/sys"],
        [core stringByAppendingPathComponent:@"nand/rw/sys/SecureInfo_A"],
        [core stringByAppendingPathComponent:@"nand/rw/sys/LocalFriendCodeSeed_B"],
        [core stringByAppendingPathComponent:
            @"nand/00000000000000000000000000000000/title/00040030"],
        [core stringByAppendingPathComponent:@"sdmc"],
        [core stringByAppendingPathComponent:@"sysdata"],
        [core stringByAppendingPathComponent:@"sysdata/keys.txt"],
        [core stringByAppendingPathComponent:@"sysdata/otp.bin"],
        self.aesKeysURL.path,
    ];
    NSMutableString *fingerprint = [NSMutableString string];
    for (NSString *path in paths) {
        NSDictionary *attrs =
            [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
        [fingerprint appendFormat:@"%@|%llu|%.0f;",
            path.lastPathComponent, attrs.fileSize,
            attrs.fileModificationDate.timeIntervalSince1970];
    }
    return fingerprint;
}

- (void)invalidateSystemFileCache {
    @synchronized (self) {
        g_issuesCache = nil;
        g_issuesFingerprint = nil;
    }
}

- (NSString *)resetSystemFiles {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.dateFormat = @"yyyyMMdd-HHmmss";
    NSString *backupName = [NSString stringWithFormat:@"CoreBackup-%@",
        [formatter stringFromDate:[NSDate date]]];
    NSURL *backup = [self.documentsDirectory
        URLByAppendingPathComponent:backupName isDirectory:YES];
    if (![fm createDirectoryAtURL:backup withIntermediateDirectories:YES
                       attributes:nil error:nil])
        return nil;
    BOOL movedAny = NO;
    for (NSString *name in @[@"nand", @"sdmc", @"sysdata"]) {
        NSURL *from = [self.coreUserDirectory URLByAppendingPathComponent:name
                                                              isDirectory:YES];
        NSURL *to = [backup URLByAppendingPathComponent:name isDirectory:YES];
        if ([fm fileExistsAtPath:from.path]) {
            if (![fm moveItemAtURL:from toURL:to error:nil]) {
                // Roll back what already moved; never leave a
                // half-reset tree behind.
                for (NSString *done in @[@"nand", @"sdmc", @"sysdata"]) {
                    NSURL *backFrom = [backup URLByAppendingPathComponent:done];
                    NSURL *backTo = [self.coreUserDirectory
                        URLByAppendingPathComponent:done];
                    if ([fm fileExistsAtPath:backFrom.path] &&
                        ![fm fileExistsAtPath:backTo.path])
                        [fm moveItemAtURL:backFrom toURL:backTo error:nil];
                }
                [fm removeItemAtURL:backup error:nil];
                return nil;
            }
            movedAny = YES;
        }
        [fm createDirectoryAtURL:from withIntermediateDirectories:YES
                      attributes:nil error:nil];
    }
    [self invalidateSystemFileCache];
    // The imported-keys fingerprint must not suppress restoring
    // sysdata/keys.txt after the reset emptied sysdata.
    [NSUserDefaults.standardUserDefaults
        removeObjectForKey:@"MKKeysCopiedFingerprint"];
    return movedAny ? backupName : nil;
}

- (NSArray<NSDictionary<NSString *, NSString *> *> *)systemFileIssues {
    NSString *fingerprint = [self systemFileFingerprint];
    @synchronized (self) {
        if (g_issuesCache && [g_issuesFingerprint isEqualToString:fingerprint])
            return g_issuesCache;
    }
    NSArray<NSDictionary<NSString *, NSString *> *> *issues =
        [self computeSystemFileIssues];
    @synchronized (self) {
        g_issuesCache = issues;
        g_issuesFingerprint = fingerprint;
    }
    return issues;
}

- (NSArray<NSDictionary<NSString *, NSString *> *> *)computeSystemFileIssues {
    NSMutableArray *issues = [NSMutableArray array];
    void (^add)(NSString *, NSString *) = ^(NSString *code, NSString *severity) {
        [issues addObject:@{@"code" : code, @"severity" : severity}];
    };
    NSString *core = self.coreUserDirectory.path;
    NSString *nand = [core stringByAppendingPathComponent:@"nand"];
    NSString *sdmc = [core stringByAppendingPathComponent:@"sdmc"];
    NSString *sysdata = [core stringByAppendingPathComponent:@"sysdata"];

    // Wrong nesting is reported regardless of placement state: the user
    // clearly tried to place files, just one level too deep / shallow.
    if (MKIsDirectory([core stringByAppendingPathComponent:@"Core/nand"]) ||
        MKIsDirectory([core stringByAppendingPathComponent:@"Core/sdmc"]))
        add(@"nestedCore", @"error");
    if (MKIsDirectory([nand stringByAppendingPathComponent:@"nand"]))
        add(@"nestedNand", @"error");
    if (MKIsDirectory([sdmc stringByAppendingPathComponent:@"sdmc"]))
        add(@"nestedSdmc", @"error");
    if (MKIsDirectory([core stringByAppendingPathComponent:@"Nintendo 3DS"]) &&
        !MKIsDirectory([sdmc stringByAppendingPathComponent:@"Nintendo 3DS"]))
        add(@"misplacedNintendo3DS", @"error");
    BOOL movableOK =
        MKIsNonEmptyFile([nand stringByAppendingPathComponent:@"private/movable.sed"]);
    if (!movableOK &&
        (MKIsNonEmptyFile([core stringByAppendingPathComponent:@"movable.sed"]) ||
         MKIsNonEmptyFile([nand stringByAppendingPathComponent:@"movable.sed"])))
        add(@"misplacedMovable", @"error");

    if (self.systemFilesNotPlaced) {
        // Nothing placed: a single clear status instead of a list of
        // missing pieces. Nesting errors above still show, since they
        // explain *why* it looks unplaced.
        add(@"notPlaced", @"error");
        return issues;
    }

    if (!movableOK) add(@"movableMissing", @"error");
    if (!MKIsNonEmptyFile([nand stringByAppendingPathComponent:@"rw/sys/SecureInfo_A"]))
        add(@"secureInfoMissing", @"error");
    if (!MKIsNonEmptyFile(
            [nand stringByAppendingPathComponent:@"rw/sys/LocalFriendCodeSeed_B"]))
        add(@"lfcsMissing", @"error");

    // HOME Menu: nand/000...0/title/00040030/<region low>/content/*.app
    // (core: GetMediaTitlePath NAND + home_menu_title lows).
    NSArray<NSString *> *homeMenuLows = @[
        @"00008202", @"00008f02", @"00009802", @"0000a102", @"0000a902", @"0000b102"
    ];
    BOOL homeMenuFound = NO;
    NSString *titleRoot = [nand stringByAppendingPathComponent:
        @"00000000000000000000000000000000/title/00040030"];
    for (NSString *low in homeMenuLows) {
        NSString *content = [[titleRoot stringByAppendingPathComponent:low]
            stringByAppendingPathComponent:@"content"];
        for (NSString *name in
             [NSFileManager.defaultManager contentsOfDirectoryAtPath:content error:nil]) {
            if ([name.pathExtension.lowercaseString isEqualToString:@"app"] &&
                MKIsNonEmptyFile([content stringByAppendingPathComponent:name])) {
                homeMenuFound = YES;
                break;
            }
        }
        if (homeMenuFound) break;
    }
    if (!homeMenuFound) add(@"homeMenuMissing", @"error");

    // keys.txt: imported copy (System/) is what gets copied to sysdata;
    // a manually placed sysdata/keys.txt is used when no import exists.
    NSURL *sysdataKeys = [NSURL fileURLWithPath:
        [sysdata stringByAppendingPathComponent:@"keys.txt"]];
    if (self.hasAESKeys) {
        if ([self validateAESKeysAtURL:self.aesKeysURL] < 0)
            add(@"keysMalformed", @"error");
    } else if (MKIsNonEmptyFile(sysdataKeys.path)) {
        if ([self validateAESKeysAtURL:sysdataKeys] < 0)
            add(@"keysMalformed", @"error");
    } else {
        // Decrypted games run without keys; this is a warning, not an error.
        add(@"keysMissing", @"warning");
    }

    if (!MKIsNonEmptyFile([sysdata stringByAppendingPathComponent:@"otp.bin"]))
        add(@"otpMissing", @"warning");
    if (MKDirHasEntries(sdmc) &&
        !MKIsDirectory([sdmc stringByAppendingPathComponent:@"Nintendo 3DS"]))
        add(@"sdmcStructureMissing", @"warning");

    return issues;
}

@end
