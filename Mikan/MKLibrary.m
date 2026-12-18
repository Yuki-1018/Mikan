#import "MKLibrary.h"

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
    static NSSet<NSString *> *extensions;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Every extension the Azahar loader accepts (loader.cpp), including
        // Z3DS-compressed variants and homebrew elf/axf. zcia installs via
        // InstallCIA, which decompresses Z3DS internally.
        extensions = [NSSet setWithArray:@[@"3ds", @"cci", @"cxi", @"3dsx", @"app",
                                           @"bcxi", @"bcci", @"bcia", @"cia",
                                           @"zcci", @"zcxi", @"z3dsx", @"zcia",
                                           @"elf", @"axf"]];
    });
    return [extensions containsObject:url.pathExtension.lowercaseString];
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

/// Any regular file under dir (bounded walk; system trees can be large,
/// so stop at the first file found).
static BOOL MKTreeHasFile(NSString *dir) {
    NSDirectoryEnumerator<NSString *> *walker =
        [NSFileManager.defaultManager enumeratorAtPath:dir];
    for (NSString *rel in walker) {
        if (MKIsNonEmptyFile([dir stringByAppendingPathComponent:rel])) return YES;
    }
    return NO;
}

- (BOOL)systemFilesNotPlaced {
    NSString *core = self.coreUserDirectory.path;
    // prepareDirectories creates empty nand/sdmc/sysdata/config, so
    // placement is judged by actual content files, not directories.
    return !MKTreeHasFile([core stringByAppendingPathComponent:@"nand"]) &&
           !MKIsNonEmptyFile([core stringByAppendingPathComponent:@"sysdata/otp.bin"]);
}

- (NSArray<NSDictionary<NSString *, NSString *> *> *)systemFileIssues {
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
    if (MKTreeHasFile(sdmc) &&
        !MKIsDirectory([sdmc stringByAppendingPathComponent:@"Nintendo 3DS"]))
        add(@"sdmcStructureMissing", @"warning");

    return issues;
}

@end
