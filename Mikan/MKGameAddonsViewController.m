#import "MKGameAddonsViewController.h"
#import "MKCore.h"
#import "MKLibrary.h"
#import "MKSaveArchive.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#pragma mark - Shared import flow

typedef NS_ENUM(NSInteger, MKAddonsImportMode) {
    MKAddonsImportModeMod,
    MKAddonsImportModeCheats,
};

@interface MKAddonsImportHelper () <UIDocumentPickerDelegate>
@property (nonatomic, weak) UIViewController *presenter;
@property (nonatomic, assign) uint64_t titleID;
@property (nonatomic, assign) MKAddonsImportMode mode;
@property (nonatomic, copy) void (^busyHandler)(BOOL busy);
@property (nonatomic, copy) void (^completion)(void);
@end

@implementation MKAddonsImportHelper

- (void)beginImportMode:(MKAddonsImportMode)mode
               titleID:(uint64_t)titleID
    fromViewController:(UIViewController *)presenter
           busyHandler:(void (^)(BOOL))busyHandler
            completion:(void (^)(void))completion {
    self.mode = mode;
    self.titleID = titleID;
    self.presenter = presenter;
    self.busyHandler = busyHandler;
    self.completion = completion;
    NSArray<UTType *> *types = mode == MKAddonsImportModeCheats
        ? @[UTTypePlainText, UTTypeData] : @[UTTypeData];
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc]
            initForOpeningContentTypes:types asCopy:YES];
    picker.delegate = self;
    [presenter presentViewController:picker animated:YES completion:nil];
}

- (void)importModForTitleID:(uint64_t)titleID
         fromViewController:(UIViewController *)presenter
                busyHandler:(void (^)(BOOL))busyHandler
                 completion:(void (^)(void))completion {
    [self beginImportMode:MKAddonsImportModeMod titleID:titleID
       fromViewController:presenter busyHandler:busyHandler
               completion:completion];
}

- (void)importCheatsForTitleID:(uint64_t)titleID
            fromViewController:(UIViewController *)presenter
                   busyHandler:(void (^)(BOOL))busyHandler
                    completion:(void (^)(void))completion {
    [self beginImportMode:MKAddonsImportModeCheats titleID:titleID
       fromViewController:presenter busyHandler:busyHandler
               completion:completion];
}

- (void)setBusy:(BOOL)busy {
    if (self.busyHandler) self.busyHandler(busy);
}

- (void)finishWithMessage:(NSString *)message {
    [self setBusy:NO];
    if (self.completion) self.completion();
    if (!message) return;
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:nil
                                            message:message
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.ok", nil)
                  style:UIAlertActionStyleDefault handler:nil]];
    // Present after the picker finishes dismissing; presenting during
    // dismissal can be silently dropped.
    UIViewController *presenter = self.presenter;
    dispatch_async(dispatch_get_main_queue(), ^{
        [presenter presentViewController:alert animated:YES completion:nil];
    });
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    if (self.completion) self.completion();
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (self.mode == MKAddonsImportModeCheats) {
        [self importCheatFileAtURL:url forceOverwrite:NO];
    } else {
        [self planModImportAtURL:url];
    }
}

- (void)planModImportAtURL:(NSURL *)url {
    uint64_t tid = self.titleID;
    [self setBusy:YES];
    __weak MKAddonsImportHelper *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSDictionary *plan = url
            ? [MKCoreSession modImportPlanAtURL:url forTitleID:tid] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            MKAddonsImportHelper *self_ = weakSelf;
            if (!self_) return;
            if (!plan) {
                [self_ finishWithMessage:
                    NSLocalizedString(@"mod.importFailed", nil)];
                return;
            }
            NSArray *conflicts = plan[@"conflicts"];
            if (conflicts.count == 0) {
                [self_ installModPlan:plan];
                return;
            }
            [self_ setBusy:NO];
            NSMutableArray *names = [NSMutableArray array];
            for (NSString *dest in conflicts)
                [names addObject:dest.lastPathComponent];
            UIAlertController *alert = [UIAlertController
                alertControllerWithTitle:NSLocalizedString(
                    @"confirm.modOverwrite.title", nil)
                message:[NSString stringWithFormat:NSLocalizedString(
                    @"confirm.modOverwrite.message", nil),
                    [names componentsJoinedByString:@"\n"]]
                preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction
                actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                          style:UIAlertActionStyleCancel
                        handler:^(__unused UIAlertAction *a) {
                            if (weakSelf.completion) weakSelf.completion();
                        }]];
            [alert addAction:[UIAlertAction
                actionWithTitle:NSLocalizedString(@"confirm.overwrite", nil)
                          style:UIAlertActionStyleDestructive
                        handler:^(__unused UIAlertAction *a) {
                            [weakSelf installModPlan:plan];
                        }]];
            UIViewController *presenter = self_.presenter;
            dispatch_async(dispatch_get_main_queue(), ^{
                [presenter presentViewController:alert animated:YES
                                      completion:nil];
            });
        });
    });
}

- (void)installModPlan:(NSDictionary *)plan {
    NSDictionary<NSString *, NSData *> *files = plan[@"files"];
    NSArray<NSString *> *skipped = plan[@"skipped"] ?: @[];
    uint64_t tid = self.titleID;
    [self setBusy:YES];
    __weak MKAddonsImportHelper *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL ok = [MKCoreSession installModFiles:files];
        dispatch_async(dispatch_get_main_queue(), ^{
            MKAddonsImportHelper *self_ = weakSelf;
            if (!self_) return;
            if (!ok) {
                [self_ finishWithMessage:
                    NSLocalizedString(@"mod.importFailed", nil)];
                return;
            }
            NSMutableString *message = [NSMutableString stringWithFormat:
                NSLocalizedString(@"mod.importedCount", nil),
                (long)files.count];
            if (skipped.count) {
                // Name what did not land instead of reporting a clean
                // success for a partially recognized zip.
                NSMutableArray<NSString *> *names = [NSMutableArray array];
                for (NSString *path in skipped) {
                    if (names.count == 10) {
                        [names addObject:@"…"];
                        break;
                    }
                    [names addObject:path];
                }
                [message appendFormat:@"\n\n%@",
                    [NSString stringWithFormat:
                        NSLocalizedString(@"mod.skipped", nil),
                        (long)skipped.count,
                        [names componentsJoinedByString:@"\n"]]];
            }
            BOOL hasEnabledPatch = NO;
            for (NSString *dest in files) {
                NSString *name = dest.lastPathComponent;
                if ([name isEqualToString:@"code.ips"] ||
                    [name isEqualToString:@"code.bps"])
                    hasEnabledPatch = YES;
            }
            if (hasEnabledPatch &&
                [MKCoreSession needsUltraSunUpdateWarningForTitleID:tid]) {
                [message appendFormat:@"\n\n%@",
                    NSLocalizedString(@"mod.ultraSunWarning", nil)];
            }
            [self_ finishWithMessage:message];
        });
    });
}

- (void)importCheatFileAtURL:(NSURL *)url forceOverwrite:(BOOL)force {
    uint64_t tid = self.titleID;
    [self setBusy:YES];
    __weak MKAddonsImportHelper *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        MKCheatImportResult result = [MKSaveArchive
            importCheatFileAtURL:url
              toCheatsDirectory:MKLibrary.sharedLibrary.cheatsDirectory
                       titleID:tid
                forceOverwrite:force];
        dispatch_async(dispatch_get_main_queue(), ^{
            MKAddonsImportHelper *self_ = weakSelf;
            if (!self_) return;
            switch (result) {
            case MKCheatImportResultImported:
                [self_ finishWithMessage:
                    NSLocalizedString(@"cheat.imported", nil)];
                break;
            case MKCheatImportResultNeedsOverwrite: {
                [self_ setBusy:NO];
                NSString *name = [NSString stringWithFormat:@"%016llX.txt",
                                  (unsigned long long)tid];
                UIAlertController *alert = [UIAlertController
                    alertControllerWithTitle:NSLocalizedString(
                        @"confirm.overwriteImport.title", nil)
                    message:[NSString stringWithFormat:NSLocalizedString(
                        @"confirm.overwriteImport.message", nil), name]
                    preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction
                    actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                              style:UIAlertActionStyleCancel
                            handler:^(__unused UIAlertAction *a) {
                                if (weakSelf.completion)
                                    weakSelf.completion();
                            }]];
                [alert addAction:[UIAlertAction
                    actionWithTitle:NSLocalizedString(@"confirm.overwrite", nil)
                              style:UIAlertActionStyleDestructive
                            handler:^(__unused UIAlertAction *a) {
                                [weakSelf importCheatFileAtURL:url
                                                forceOverwrite:YES];
                            }]];
                UIViewController *presenter = self_.presenter;
                dispatch_async(dispatch_get_main_queue(), ^{
                    [presenter presentViewController:alert animated:YES
                                          completion:nil];
                });
                break;
            }
            case MKCheatImportResultInvalid:
                [self_ finishWithMessage:
                    NSLocalizedString(@"cheat.invalid", nil)];
                break;
            case MKCheatImportResultTitleMismatch:
                [self_ finishWithMessage:
                    NSLocalizedString(@"cheat.titleMismatch", nil)];
                break;
            case MKCheatImportResultFailed:
                [self_ finishWithMessage:
                    NSLocalizedString(@"cheat.importFailed", nil)];
                break;
            }
        });
    });
}

@end

#pragma mark - Per-game screen

@interface MKGameAddonsViewController ()
@property (nonatomic, strong) NSURL *gameURL;
@property (nonatomic, assign) uint64_t titleID;
@property (nonatomic, strong) MKAddonsImportHelper *importHelper;
@property (nonatomic, assign) BOOL busy;
/// Built by reloadModel: [{header, footer, rows: [{kind, title,
/// detail, ...}]}]. Strings may be NSNull when absent.
@property (nonatomic, copy) NSArray<NSDictionary *> *sections;
@property (nonatomic, assign) NSUInteger totalModFiles;
@end

@implementation MKGameAddonsViewController

- (instancetype)initWithGameURL:(NSURL *)gameURL {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        _gameURL = gameURL;
        _importHelper = [MKAddonsImportHelper new];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = NSLocalizedString(@"addons.title", nil);
    self.navigationItem.largeTitleDisplayMode =
        UINavigationItemLargeTitleDisplayModeNever;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadModel];
}

- (NSString *)titleIDString {
    return [NSString stringWithFormat:@"%016llX",
            (unsigned long long)self.titleID];
}

- (NSURL *)modsDirectory {
    return [MKLibrary.sharedLibrary.coreUserDirectory
        URLByAppendingPathComponent:
            [NSString stringWithFormat:@"load/mods/%@", self.titleIDString]
                        isDirectory:YES];
}

- (NSURL *)texturesDirectory {
    return [MKLibrary.sharedLibrary.coreUserDirectory
        URLByAppendingPathComponent:
            [NSString stringWithFormat:@"load/textures/%@",
                                       self.titleIDString]
                        isDirectory:YES];
}

- (NSURL *)cheatFileURL {
    return [MKLibrary.sharedLibrary.cheatsDirectory
        URLByAppendingPathComponent:
            [self.titleIDString stringByAppendingPathExtension:@"txt"]];
}

static NSString *MKByteCount(long long bytes) {
    return [NSByteCountFormatter stringFromByteCount:bytes
                                           countStyle:NSByteCountFormatterCountStyleFile];
}

static NSString *MKCountSize(NSUInteger count, long long bytes) {
    return [NSString stringWithFormat:
        NSLocalizedString(@"addons.fileCountSize", nil),
        (long)count, MKByteCount(bytes)];
}

- (void)reloadModel {
    if (!self.titleID)
        self.titleID = [MKCoreSession titleIDForGameURL:self.gameURL];
    NSMutableArray<NSDictionary *> *sections = [NSMutableArray array];
    if (!self.titleID) {
        [sections addObject:@{
            @"rows": @[@{@"kind": @"message",
                         @"title": NSLocalizedString(@"addons.noTitleID", nil)}],
        }];
        self.sections = sections;
        [self.tableView reloadData];
        return;
    }

    NSDictionary *info =
        [MKCoreSession installedContentInfoForTitleID:self.titleID];
    NSString *gameTitle = [MKCoreSession titleForGameURL:self.gameURL]
        ?: self.gameURL.lastPathComponent.stringByDeletingPathExtension;
    NSMutableArray<NSDictionary *> *infoRows = [NSMutableArray array];
    [infoRows addObject:@{@"kind": @"info", @"title": gameTitle,
                          @"detail": self.titleIDString}];
    [infoRows addObject:@{
        @"kind": @"info",
        @"title": NSLocalizedString(@"library.update", nil),
        @"detail": info[@"updateVersion"]
            ? [NSString stringWithFormat:@"v%@", info[@"updateVersion"]]
            : NSLocalizedString(@"library.notInstalled", nil),
    }];
    [infoRows addObject:@{
        @"kind": @"info", @"title": @"DLC",
        @"detail": info[@"dlcVersion"]
            ? [NSString stringWithFormat:@"v%@ (%@ %@)", info[@"dlcVersion"],
               info[@"dlcCount"],
               NSLocalizedString(@"library.dlcContents", nil)]
            : NSLocalizedString(@"library.notInstalled", nil),
    }];
    [sections addObject:@{@"rows": infoRows}];

    // Scan load/mods/<tid> and load/textures/<tid> by category.
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray<NSString *> *patchNames = @[@"code.ips", @"code.bps",
                                        @"code.ips.disabled",
                                        @"code.bps.disabled"];
    NSMutableArray<NSString *> *patchFiles = [NSMutableArray array];
    NSUInteger romfsCount = 0, exefsCount = 0, otherCount = 0;
    long long romfsSize = 0, exefsSize = 0, otherSize = 0, patchSize = 0;
    NSURL *modsDir = self.modsDirectory;
    NSDirectoryEnumerator<NSURL *> *modsEnum =
        [fm enumeratorAtURL:modsDir
            includingPropertiesForKeys:@[NSURLIsDirectoryKey,
                                         NSURLFileSizeKey]
                               options:0 errorHandler:nil];
    for (NSURL *file in modsEnum) {
        NSNumber *isDir = nil, *size = nil;
        [file getResourceValue:&isDir forKey:NSURLIsDirectoryKey error:nil];
        if (isDir.boolValue) continue;
        [file getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        NSString *relative = [file.path substringFromIndex:modsDir.path.length];
        if ([relative hasPrefix:@"/"]) relative = [relative substringFromIndex:1];
        NSArray<NSString *> *parts =
            [relative componentsSeparatedByString:@"/"];
        NSString *name = parts.lastObject;
        if ([patchNames containsObject:name] &&
            (parts.count == 1 ||
             (parts.count == 2 && [parts[0] isEqualToString:@"exefs"]))) {
            [patchFiles addObject:name];
            patchSize += size.longLongValue;
        } else if ([parts[0] isEqualToString:@"romfs"] ||
                   [parts[0] isEqualToString:@"romfs_ext"]) {
            romfsCount++; romfsSize += size.longLongValue;
        } else if ([parts[0] isEqualToString:@"exefs"]) {
            exefsCount++; exefsSize += size.longLongValue;
        } else {
            otherCount++; otherSize += size.longLongValue;
        }
    }
    NSUInteger textureCount = 0;
    long long textureSize = 0;
    NSURL *texturesDir = self.texturesDirectory;
    NSDirectoryEnumerator<NSURL *> *texEnum =
        [fm enumeratorAtURL:texturesDir
            includingPropertiesForKeys:@[NSURLIsDirectoryKey,
                                         NSURLFileSizeKey]
                               options:0 errorHandler:nil];
    for (NSURL *file in texEnum) {
        NSNumber *isDir = nil, *size = nil;
        [file getResourceValue:&isDir forKey:NSURLIsDirectoryKey error:nil];
        if (isDir.boolValue) continue;
        [file getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        textureCount++; textureSize += size.longLongValue;
    }
    self.totalModFiles = patchFiles.count + romfsCount + exefsCount +
                         otherCount + textureCount;
    BOOL patchEnabled = [patchFiles containsObject:@"code.ips"] ||
                        [patchFiles containsObject:@"code.bps"];
    BOOL patchDisabled = [patchFiles containsObject:@"code.ips.disabled"] ||
                         [patchFiles containsObject:@"code.bps.disabled"];
    NSUInteger enabledCount =
        ([patchFiles containsObject:@"code.ips"] ? 1 : 0) +
        ([patchFiles containsObject:@"code.bps"] ? 1 : 0);
    BOOL shadow = (patchEnabled && patchDisabled) || enabledCount > 1;

    NSMutableArray<NSDictionary *> *modRows = [NSMutableArray array];
    if (self.totalModFiles == 0) {
        [modRows addObject:@{@"kind": @"message",
                             @"title": NSLocalizedString(@"addons.noMods", nil)}];
    }
    if (patchFiles.count) {
        [patchFiles sortUsingSelector:@selector(compare:)];
        [modRows addObject:@{
            @"kind": @"codePatch",
            @"title": NSLocalizedString(@"addons.codePatch", nil),
            @"detail": [NSString stringWithFormat:@"%@ · %@ · %@",
                [patchFiles componentsJoinedByString:@", "],
                NSLocalizedString(patchEnabled ? @"addons.enabled"
                                               : @"addons.disabled", nil),
                MKByteCount(patchSize)],
            @"switch": @(patchEnabled),
        }];
    }
    if (romfsCount)
        [modRows addObject:@{@"kind": @"info",
            @"title": NSLocalizedString(@"addons.romfsFiles", nil),
            @"detail": MKCountSize(romfsCount, romfsSize)}];
    if (exefsCount)
        [modRows addObject:@{@"kind": @"info",
            @"title": NSLocalizedString(@"addons.exefsFiles", nil),
            @"detail": MKCountSize(exefsCount, exefsSize)}];
    if (textureCount)
        [modRows addObject:@{@"kind": @"info",
            @"title": NSLocalizedString(@"addons.textures", nil),
            @"detail": MKCountSize(textureCount, textureSize)}];
    if (otherCount)
        [modRows addObject:@{@"kind": @"info",
            @"title": NSLocalizedString(@"addons.otherFiles", nil),
            @"detail": MKCountSize(otherCount, otherSize)}];
    [modRows addObject:@{@"kind": @"importMod",
                         @"title": NSLocalizedString(@"mod.import", nil)}];
    if (self.totalModFiles > 0)
        [modRows addObject:@{@"kind": @"deleteMods", @"destructive": @YES,
            @"title": NSLocalizedString(@"addons.deleteMods", nil)}];
    [sections addObject:@{
        @"header": NSLocalizedString(@"addons.mods", nil),
        @"footer": NSLocalizedString(@"addons.mods.footer", nil),
        @"rows": modRows,
    }];

    // Cheats: file summary, import/delete, names read-only (toggling
    // happens in-game, where the core owns the enabled state).
    NSMutableArray<NSDictionary *> *cheatRows = [NSMutableArray array];
    NSURL *cheatFile = self.cheatFileURL;
    BOOL cheatExists = [fm fileExistsAtPath:cheatFile.path];
    if (cheatExists) {
        NSNumber *size = nil;
        [cheatFile getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        NSData *data = [NSData dataWithContentsOfURL:cheatFile];
        NSString *text = data
            ? [[NSString alloc] initWithData:data
                                    encoding:NSUTF8StringEncoding] : nil;
        if (!text && data)
            text = [[NSString alloc] initWithData:data
                                         encoding:NSISOLatin1StringEncoding];
        NSArray<NSString *> *names = text
            ? [MKSaveArchive cheatNamesInText:text] : @[];
        [cheatRows addObject:@{
            @"kind": @"info",
            @"title": NSLocalizedString(@"addons.cheatFile", nil),
            @"detail": [NSString stringWithFormat:@"%@ · %@",
                [NSString stringWithFormat:
                    NSLocalizedString(@"addons.cheatCount", nil),
                    (long)names.count],
                MKByteCount(size.longLongValue)],
        }];
        for (NSString *name in names)
            [cheatRows addObject:@{@"kind": @"cheatName", @"title": name}];
    } else {
        [cheatRows addObject:@{@"kind": @"message",
            @"title": NSLocalizedString(@"addons.noCheats", nil)}];
    }
    [cheatRows addObject:@{@"kind": @"importCheats",
        @"title": NSLocalizedString(@"library.importCheats", nil)}];
    if (cheatExists)
        [cheatRows addObject:@{@"kind": @"deleteCheats",
            @"destructive": @YES,
            @"title": NSLocalizedString(@"addons.deleteCheats", nil)}];
    [sections addObject:@{
        @"header": NSLocalizedString(@"play.cheats", nil),
        @"footer": NSLocalizedString(@"addons.cheats.footer", nil),
        @"rows": cheatRows,
    }];

    // Diagnostics: plain answers to "why is my MOD not applying?".
    NSMutableArray<NSDictionary *> *diagRows = [NSMutableArray array];
    [diagRows addObject:@{
        @"kind": @"info",
        @"title": NSLocalizedString(@"addons.expectedPath", nil),
        @"detail": [NSString stringWithFormat:@"Core/load/mods/%@/",
                    self.titleIDString],
    }];
    uint64_t updateTID = 0x0004000E00000000ULL |
                         (self.titleID & 0xFFFFFFFFULL);
    NSString *updateTIDString =
        [NSString stringWithFormat:@"%016llX", (unsigned long long)updateTID];
    BOOL updateFolder = NO;
    for (NSString *root in @[@"load/mods", @"load/textures"]) {
        NSString *path = [[MKLibrary.sharedLibrary.coreUserDirectory.path
            stringByAppendingPathComponent:root]
            stringByAppendingPathComponent:updateTIDString];
        if ([fm fileExistsAtPath:path]) updateFolder = YES;
    }
    if (updateFolder) {
        [diagRows addObject:@{
            @"kind": @"message",
            @"title": [NSString stringWithFormat:
                NSLocalizedString(@"addons.titleIDMatch.updateFolder", nil),
                updateTIDString],
        }];
    } else {
        [diagRows addObject:@{
            @"kind": @"info",
            @"title": NSLocalizedString(@"addons.titleIDMatch", nil),
            @"detail": NSLocalizedString(@"addons.titleIDMatch.ok", nil),
        }];
    }
    if (shadow) {
        [diagRows addObject:@{@"kind": @"message",
            @"title": NSLocalizedString(@"addons.shadow.warning", nil)}];
    } else {
        [diagRows addObject:@{
            @"kind": @"info",
            @"title": NSLocalizedString(@"addons.shadow", nil),
            @"detail": NSLocalizedString(@"addons.shadow.ok", nil),
        }];
    }
    [diagRows addObject:@{
        @"kind": @"info",
        @"title": NSLocalizedString(@"library.update", nil),
        @"detail": info[@"updateVersion"]
            ? [NSString stringWithFormat:@"v%@", info[@"updateVersion"]]
            : NSLocalizedString(@"library.notInstalled", nil),
    }];
    NSMutableDictionary *diagSection = [NSMutableDictionary dictionaryWithDictionary:@{
        @"header": NSLocalizedString(@"addons.diagnostics", nil),
        @"rows": diagRows,
    }];
    if ([MKCoreSession needsUltraSunUpdateWarningForTitleID:self.titleID])
        diagSection[@"footer"] =
            NSLocalizedString(@"mod.ultraSunWarning", nil);
    [sections addObject:diagSection];

    self.sections = sections;
    [self.tableView reloadData];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return (NSInteger)self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)[self.sections[(NSUInteger)section][@"rows"] count];
}

- (NSString *)tableView:(UITableView *)tableView
titleForHeaderInSection:(NSInteger)section {
    return self.sections[(NSUInteger)section][@"header"];
}

- (NSString *)tableView:(UITableView *)tableView
titleForFooterInSection:(NSInteger)section {
    return self.sections[(NSUInteger)section][@"footer"];
}

- (NSDictionary *)rowAtIndexPath:(NSIndexPath *)indexPath {
    return self.sections[(NSUInteger)indexPath.section][@"rows"]
        [(NSUInteger)indexPath.row];
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *row = [self rowAtIndexPath:indexPath];
    NSString *kind = row[@"kind"];
    BOOL message = [kind isEqualToString:@"message"];
    // The code patch row carries a switch; subtitle style keeps its
    // detail readable next to it.
    BOOL subtitle = message || [kind isEqualToString:@"codePatch"];
    NSString *identifier = subtitle ? @"subtitle" : @"value";
    UITableViewCell *cell =
        [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[UITableViewCell alloc]
            initWithStyle:subtitle ? UITableViewCellStyleSubtitle
                                   : UITableViewCellStyleValue1
          reuseIdentifier:identifier];
    }
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.textLabel.text = row[@"title"];
    cell.textLabel.numberOfLines = message ? 0 : 1;
    cell.textLabel.textColor = [row[@"destructive"] boolValue]
        ? UIColor.systemRedColor : UIColor.labelColor;
    cell.detailTextLabel.text = row[@"detail"];
    cell.detailTextLabel.numberOfLines = 0;
    BOOL actionable = [kind isEqualToString:@"importMod"] ||
                      [kind isEqualToString:@"importCheats"] ||
                      [kind isEqualToString:@"deleteMods"] ||
                      [kind isEqualToString:@"deleteCheats"];
    if (actionable) {
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.textLabel.enabled = !self.busy;
    } else {
        cell.textLabel.enabled = YES;
    }
    if (row[@"switch"]) {
        UISwitch *toggle = [UISwitch new];
        toggle.on = [row[@"switch"] boolValue];
        toggle.enabled = !self.busy;
        [toggle addTarget:self action:@selector(codePatchToggled:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.detailTextLabel.text = row[@"detail"];
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView
    didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.busy) return;
    NSString *kind = [self rowAtIndexPath:indexPath][@"kind"];
    if ([kind isEqualToString:@"importMod"]) {
        [self.importHelper importModForTitleID:self.titleID
                            fromViewController:self
                                   busyHandler:[self busyHandler]
                                    completion:[self reloadCompletion]];
    } else if ([kind isEqualToString:@"importCheats"]) {
        [self.importHelper importCheatsForTitleID:self.titleID
                               fromViewController:self
                                      busyHandler:[self busyHandler]
                                       completion:[self reloadCompletion]];
    } else if ([kind isEqualToString:@"deleteMods"]) {
        [self confirmDeleteMods];
    } else if ([kind isEqualToString:@"deleteCheats"]) {
        [self confirmDeleteCheats];
    }
}

- (void (^)(BOOL))busyHandler {
    __weak MKGameAddonsViewController *weakSelf = self;
    return ^(BOOL busy) {
        MKGameAddonsViewController *self_ = weakSelf;
        if (!self_) return;
        self_.busy = busy;
        if (busy) {
            UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc]
                initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
            [spinner startAnimating];
            self_.navigationItem.rightBarButtonItem =
                [[UIBarButtonItem alloc] initWithCustomView:spinner];
        } else {
            self_.navigationItem.rightBarButtonItem = nil;
        }
        [self_.tableView reloadData];
    };
}

- (void (^)(void))reloadCompletion {
    __weak MKGameAddonsViewController *weakSelf = self;
    return ^{ [weakSelf reloadModel]; };
}

- (void)showMessage:(NSString *)message {
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:nil
                                            message:message
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.ok", nil)
                  style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)codePatchToggled:(UISwitch *)toggle {
    NSString *error = nil;
    BOOL ok = [MKCoreSession setCodePatchEnabled:toggle.on
                                      forTitleID:self.titleID
                                           error:&error];
    if (!ok) {
        [self showMessage:[NSString stringWithFormat:
            NSLocalizedString(@"mod.toggleFailed", nil),
            error ?: NSLocalizedString(@"mod.noCodePatch", nil)]];
    } else if (toggle.on &&
               [MKCoreSession needsUltraSunUpdateWarningForTitleID:self.titleID]) {
        [self showMessage:[NSString stringWithFormat:@"%@\n\n%@",
            NSLocalizedString(@"play.modRestart", nil),
            NSLocalizedString(@"mod.ultraSunWarning", nil)]];
    }
    [self reloadModel];
}

- (void)confirmDeleteMods {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:NSLocalizedString(
            @"addons.deleteMods.confirm.title", nil)
        message:[NSString stringWithFormat:NSLocalizedString(
            @"addons.deleteMods.confirm.message", nil),
            (long)self.totalModFiles]
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                  style:UIAlertControllerStyleCancel handler:nil]];
    __weak MKGameAddonsViewController *weakSelf = self;
    [alert addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.delete", nil)
                  style:UIAlertActionStyleDestructive
                handler:^(__unused UIAlertAction *a) {
                    [weakSelf deleteMods];
                }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)deleteMods {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *error = nil;
    for (NSURL *dir in @[self.modsDirectory, self.texturesDirectory]) {
        if (![fm fileExistsAtPath:dir.path]) continue;
        NSError *removeError = nil;
        if (![fm removeItemAtURL:dir error:&removeError] && !error)
            error = removeError;
    }
    if (error) {
        [self showMessage:[NSString stringWithFormat:
            NSLocalizedString(@"addons.deleteFailed", nil),
            error.localizedDescription]];
    }
    [self reloadModel];
}

- (void)confirmDeleteCheats {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:NSLocalizedString(
            @"addons.deleteCheats.confirm.title", nil)
        message:NSLocalizedString(@"addons.deleteCheats.confirm.message", nil)
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                  style:UIAlertActionStyleCancel handler:nil]];
    __weak MKGameAddonsViewController *weakSelf = self;
    [alert addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.delete", nil)
                  style:UIAlertActionStyleDestructive
                handler:^(__unused UIAlertAction *a) {
                    MKGameAddonsViewController *self_ = weakSelf;
                    if (!self_) return;
                    NSError *error = nil;
                    if (![NSFileManager.defaultManager
                            removeItemAtURL:self_.cheatFileURL
                                      error:&error]) {
                        [self_ showMessage:[NSString stringWithFormat:
                            NSLocalizedString(@"addons.deleteFailed", nil),
                            error.localizedDescription]];
                    }
                    [self_ reloadModel];
                }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
