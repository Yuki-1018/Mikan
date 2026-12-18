#import "MKLibraryViewController.h"
#import "MKLibrary.h"
#import "MKCore.h"
#import "MKPlayViewController.h"
#import "MKWelcomeViewController.h"
#import "MKSaveArchive.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface MKLibraryViewController () <UIDocumentPickerDelegate>
@property (nonatomic, copy) NSArray<NSURL *> *games;
@property (nonatomic, assign) uint64_t saveImportTitleID;
@property (nonatomic, assign) BOOL saveImportPending;
@property (nonatomic, assign) uint64_t modImportTitleID;
@property (nonatomic, assign) BOOL modImportPending;
@end

@implementation MKLibraryViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Mikan3D";
    self.navigationController.navigationBar.prefersLargeTitles = YES;
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                      target:self
                                                      action:@selector(importTapped)];
    [self reload];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reload];
}

- (void)reload {
    self.games = [MKLibrary.sharedLibrary gameFiles];
    [self.tableView reloadData];
    if (self.games.count == 0) {
        UILabel *empty = [[UILabel alloc] initWithFrame:CGRectZero];
        empty.text = NSLocalizedString(@"library.empty", nil);
        empty.numberOfLines = 0;
        empty.textAlignment = NSTextAlignmentCenter;
        empty.textColor = UIColor.secondaryLabelColor;
        empty.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        self.tableView.backgroundView = empty;
        self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    } else {
        self.tableView.backgroundView = nil;
        self.tableView.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [MKWelcomeViewController presentIfNeededFrom:self.tabBarController ?: self];
}

- (void)importTapped {
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeData]
                                                                     asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = YES;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    // A .3ds.sav picked via the general + button is a save import too,
    // not a game file (it used to be rejected as an unknown game).
    if (self.modImportPending) {
        uint64_t tid = self.modImportTitleID;
        self.modImportTitleID = 0;
        self.modImportPending = NO;
        NSURL *url = urls.firstObject;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSDictionary *plan = url ? [MKCoreSession modImportPlanAtURL:url
                                                              forTitleID:tid]
                                     : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!plan) {
                    [self showMessage:NSLocalizedString(@"mod.importFailed", nil)];
                    return;
                }
                NSDictionary *files = plan[@"files"];
                NSArray *conflicts = plan[@"conflicts"];
                if (conflicts.count == 0) {
                    [self installModFiles:files];
                    return;
                }
                // Confirm before overwriting existing MOD files.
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
                              style:UIAlertActionStyleCancel handler:nil]];
                __weak MKLibraryViewController *weakSelf = self;
                [alert addAction:[UIAlertAction
                    actionWithTitle:NSLocalizedString(@"confirm.overwrite", nil)
                              style:UIAlertActionStyleDestructive
                            handler:^(__unused UIAlertAction *a) {
                                [weakSelf installModFiles:files];
                            }]];
                [self presentViewController:alert animated:YES completion:nil];
            });
        });
        return;
    }
    BOOL pickedSave = urls.count == 1 &&
        [urls.firstObject.pathExtension.lowercaseString isEqualToString:@"sav"];
    if (self.saveImportPending || pickedSave) {
        uint64_t tid = self.saveImportTitleID;
        self.saveImportTitleID = 0;
        self.saveImportPending = NO;
        NSURL *url = urls.firstObject;
        // Importing replaces the current save data for this title
        // (a timestamped backup is kept, but confirm against mistaps).
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:NSLocalizedString(@"confirm.importSave.title", nil)
                             message:NSLocalizedString(@"confirm.importSave.message", nil)
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction
                             actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                                       style:UIAlertActionStyleCancel
                                     handler:nil]];
        __weak MKLibraryViewController *weakSelf = self;
        [alert addAction:[UIAlertAction
                             actionWithTitle:NSLocalizedString(@"save.import", nil)
                                       style:UIAlertActionStyleDestructive
                                     handler:^(__unused UIAlertAction *a) {
                                         [weakSelf importSaveArchiveAtURL:url
                                                                  titleID:tid];
                                     }]];
        // Present after the picker finishes dismissing; presenting
        // during dismissal can be silently dropped, which made save
        // import look like it did nothing at all.
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentViewController:alert animated:YES completion:nil];
        });
        return;
    }
    [self importGameURLs:urls];
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    self.saveImportPending = NO;
    self.saveImportTitleID = 0;
    self.modImportPending = NO;
    self.modImportTitleID = 0;
}

- (void)installModFiles:(NSDictionary *)files {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL ok = [MKCoreSession installModFiles:files];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self showMessage:NSLocalizedString(
                ok ? @"mod.imported" : @"mod.importFailed", nil)];
        });
    });
}

- (void)importSaveArchiveAtURL:(NSURL *)url titleID:(uint64_t)tid {
    {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSError *error = nil;
            NSString *result = [MKSaveArchive
                importSaveArchiveAtURL:url
                toCoreUserDirectory:MKLibrary.sharedLibrary.coreUserDirectory
                    expectedTitleID:tid ? [NSString stringWithFormat:@"%016llx",
                                     (unsigned long long)tid] : nil
                              error:&error];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self showMessage:result ? [NSString stringWithFormat:@"%@\n%@",
                                              NSLocalizedString(@"save.imported", nil), result]
                                         : (error.localizedDescription
                                                ?: NSLocalizedString(@"save.importFailed", nil))];
            });
        });
    }
}

- (void)importGameURLs:(NSArray<NSURL *> *)urls {
    // Confirm before overwriting same-named files already in the
    // library; cancelling still imports the non-conflicting files.
    NSMutableArray<NSURL *> *conflicts = [NSMutableArray array];
    NSMutableArray<NSURL *> *rest = [NSMutableArray array];
    for (NSURL *url in urls) {
        NSString *ext = url.pathExtension.lowercaseString;
        BOOL isCIA = [ext isEqualToString:@"cia"] ||
                     [ext isEqualToString:@"bcia"] ||
                     [ext isEqualToString:@"zcia"];
        NSURL *dest = [MKLibrary.sharedLibrary.gamesDirectory
            URLByAppendingPathComponent:url.lastPathComponent];
        if (!isCIA && [MKLibrary isGameFileURL:url] &&
            [NSFileManager.defaultManager fileExistsAtPath:dest.path]) {
            [conflicts addObject:url];
        } else {
            [rest addObject:url];
        }
    }
    if (conflicts.count == 0) {
        [self performImportGameURLs:urls];
        return;
    }
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSURL *url in conflicts) [names addObject:url.lastPathComponent];
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:NSLocalizedString(@"confirm.overwriteImport.title", nil)
                         message:[NSString stringWithFormat:
                                      NSLocalizedString(@"confirm.overwriteImport.message", nil),
                                      [names componentsJoinedByString:@"\n"]]
                  preferredStyle:UIAlertControllerStyleAlert];
    __weak MKLibraryViewController *weakSelf = self;
    [alert addAction:[UIAlertAction
                         actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                                   style:UIAlertActionStyleCancel
                                 handler:^(__unused UIAlertAction *a) {
                                     if (rest.count > 0)
                                         [weakSelf performImportGameURLs:rest];
                                 }]];
    [alert addAction:[UIAlertAction
                         actionWithTitle:NSLocalizedString(@"confirm.overwrite", nil)
                                   style:UIAlertActionStyleDestructive
                                 handler:^(__unused UIAlertAction *a) {
                                     [weakSelf performImportGameURLs:urls];
                                 }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)performImportGameURLs:(NSArray<NSURL *> *)urls {
    // Copy on a background queue: ROMs can be gigabytes and must not
    // freeze the UI.
    self.navigationItem.rightBarButtonItem.enabled = NO;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<NSString *> *rejected = [NSMutableArray array];
        for (NSURL *url in urls) {
            if (![MKLibrary isGameFileURL:url]) {
                [rejected addObject:url.lastPathComponent];
                continue;
            }
            NSString *ext = url.pathExtension.lowercaseString;
            if ([ext isEqualToString:@"cia"] || [ext isEqualToString:@"bcia"] ||
                [ext isEqualToString:@"zcia"]) {
                // CIA = install (game/update/DLC), not a plain copy.
                dispatch_semaphore_t done = dispatch_semaphore_create(0);
                __block BOOL ok = NO;
                [MKCoreSession installCIAAtURL:url
                                      progress:nil
                                    completion:^(BOOL success, NSString *message) {
                                        ok = success;
                                        dispatch_semaphore_signal(done);
                                    }];
                dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
                if (!ok) [rejected addObject:url.lastPathComponent];
                continue;
            }
            NSError *error = nil;
            if (![MKLibrary.sharedLibrary importGameFileAtURL:url error:&error]) {
                [rejected addObject:url.lastPathComponent];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.navigationItem.rightBarButtonItem.enabled = YES;
            [self reload];
            if (rejected.count > 0) {
        UIAlertController *alert =
            [UIAlertController alertControllerWithTitle:NSLocalizedString(@"import.failed", nil)
                                                message:[rejected componentsJoinedByString:@"\n"]
                                         preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                                          style:UIAlertActionStyleDefault
                                                        handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
            }
        });
    });
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.games.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"game"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:@"game"];
    }
    NSURL *url = self.games[(NSUInteger)indexPath.row];
    cell.textLabel.text = [MKCoreSession titleForGameURL:url]
                              ?: url.lastPathComponent.stringByDeletingPathExtension;
    NSNumber *size = nil;
    [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    NSString *publisher = [MKCoreSession publisherForGameURL:url];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@%@ · %@",
        publisher ? [publisher stringByAppendingString:@" · "] : @"",
        url.pathExtension.uppercaseString,
        [NSByteCountFormatter stringFromByteCount:size.longLongValue
                                       countStyle:NSByteCountFormatterCountStyleFile]];
    // SMDH icon, cached; loaded off the main thread (encrypted titles
    // need key work) and applied only if the cell still shows this game.
    static NSCache<NSString *, UIImage *> *iconCache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ iconCache = [NSCache new]; iconCache.countLimit = 200; iconCache.totalCostLimit = 4 * 1024 * 1024; });
    UIImage *icon = [iconCache objectForKey:url.path];
    cell.imageView.image = icon;
    cell.imageView.layer.cornerRadius = 8;
    cell.imageView.clipsToBounds = YES;
    if (!icon) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            UIImage *loaded = [MKCoreSession iconForGameURL:url];
            if (!loaded) return;
            [iconCache setObject:loaded forKey:url.path cost:(NSUInteger)(loaded.size.width * loaded.size.height * 4)];
            dispatch_async(dispatch_get_main_queue(), ^{
                UITableViewCell *visible =
                    [tableView cellForRowAtIndexPath:indexPath];
                if (visible && indexPath.row < (NSInteger)self.games.count &&
                    [self.games[(NSUInteger)indexPath.row] isEqual:url]) {
                    visible.imageView.image = loaded;
                    [visible setNeedsLayout];
                }
            });
        });
    }
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSURL *url = self.games[(NSUInteger)indexPath.row];
    if ([MKCoreSession titleIDForGameURL:url] == 0 &&
        !MKLibrary.sharedLibrary.hasAESKeys) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:NSLocalizedString(@"library.keysRequired.title", nil)
                             message:NSLocalizedString(@"library.keysRequired.body", nil)
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                                  style:UIAlertActionStyleDefault
                                                handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    MKPlayViewController *play = [[MKPlayViewController alloc] initWithGameURL:url];
    [self presentViewController:play animated:YES completion:nil];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
    trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSURL *url = self.games[(NSUInteger)indexPath.row];
    __weak MKLibraryViewController *weakSelf = self;
    UIContextualAction *delete =
        [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                title:NSLocalizedString(@"common.delete", nil)
                                              handler:^(UIContextualAction *action,
                                                        UIView *sourceView,
                                                        void (^completion)(BOOL)) {
            NSString *name = [MKCoreSession titleForGameURL:url]
                                 ?: url.lastPathComponent;
            UIAlertController *alert = [UIAlertController
                alertControllerWithTitle:NSLocalizedString(@"confirm.deleteGame.title", nil)
                                 message:[NSString stringWithFormat:
                                              NSLocalizedString(@"confirm.deleteGame.message", nil),
                                              name]
                          preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction
                                 actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                                           style:UIAlertActionStyleCancel
                                         handler:^(__unused UIAlertAction *a) {
                                             completion(NO);
                                         }]];
            [alert addAction:[UIAlertAction
                                 actionWithTitle:NSLocalizedString(@"common.delete", nil)
                                           style:UIAlertActionStyleDestructive
                                         handler:^(__unused UIAlertAction *a) {
                                             NSError *error = nil;
                                             BOOL ok = [MKLibrary.sharedLibrary
                                                 removeGameFileAtURL:url
                                                               error:&error];
                                             [weakSelf reload];
                                             completion(ok);
                                         }]];
            [weakSelf presentViewController:alert animated:YES completion:nil];
        }];
    return [UISwipeActionsConfiguration configurationWithActions:@[delete]];
}

- (void)showMessage:(NSString *)message {
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:nil
                                            message:message
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                              style:UIAlertActionStyleDefault
                                            handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView
    contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
                                        point:(CGPoint)point {
    NSURL *url = self.games[(NSUInteger)indexPath.row];
    __weak MKLibraryViewController *weakSelf = self;
    return [UIContextMenuConfiguration
        configurationWithIdentifier:nil
                    previewProvider:nil
                     actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
        UIAction *info = [UIAction
            actionWithTitle:NSLocalizedString(@"library.info", nil)
                      image:[UIImage systemImageNamed:@"info.circle"]
                 identifier:nil
                    handler:^(__kindof UIAction *action) {
                        [weakSelf showInfoForGameURL:url];
                    }];
        UIAction *exportSave = [UIAction
            actionWithTitle:NSLocalizedString(@"save.export", nil)
                      image:[UIImage systemImageNamed:@"square.and.arrow.up"]
                 identifier:nil
                    handler:^(__kindof UIAction *action) {
                        [weakSelf exportSaveForGameURL:url];
                    }];
        UIAction *importSave = [UIAction
            actionWithTitle:NSLocalizedString(@"save.import", nil)
                      image:[UIImage systemImageNamed:@"square.and.arrow.down"]
                 identifier:nil
                    handler:^(__kindof UIAction *action) {
                        weakSelf.saveImportTitleID =
                            [MKCoreSession titleIDForGameURL:url];
                        weakSelf.saveImportPending = YES;
                        UIDocumentPickerViewController *picker =
                            [[UIDocumentPickerViewController alloc]
                                initForOpeningContentTypes:@[UTTypeData] asCopy:YES];
                        picker.delegate = weakSelf;
                        [weakSelf presentViewController:picker animated:YES completion:nil];
                    }];
        UIAction *importMod = [UIAction
            actionWithTitle:NSLocalizedString(@"mod.import", nil)
                      image:[UIImage systemImageNamed:@"wrench.and.screwdriver"]
                 identifier:nil
                    handler:^(__kindof UIAction *action) {
                        weakSelf.modImportTitleID =
                            [MKCoreSession titleIDForGameURL:url];
                        weakSelf.modImportPending = YES;
                        UIDocumentPickerViewController *picker =
                            [[UIDocumentPickerViewController alloc]
                                initForOpeningContentTypes:@[UTTypeData] asCopy:YES];
                        picker.delegate = weakSelf;
                        [weakSelf presentViewController:picker animated:YES completion:nil];
                    }];
        return [UIMenu menuWithChildren:@[info, exportSave, importSave, importMod]];
    }];
}

- (void)showInfoForGameURL:(NSURL *)url {
    uint64_t tid = [MKCoreSession titleIDForGameURL:url];
    NSDictionary *info = [MKCoreSession installedContentInfoForTitleID:tid];
    NSMutableString *body = [NSMutableString stringWithFormat:@"Title ID: %016llX",
                             (unsigned long long)tid];
    if (info[@"updateVersion"]) {
        [body appendFormat:@"\n%@: v%@", NSLocalizedString(@"library.update", nil),
         info[@"updateVersion"]];
    } else {
        [body appendFormat:@"\n%@: %@", NSLocalizedString(@"library.update", nil),
         NSLocalizedString(@"library.notInstalled", nil)];
    }
    if (info[@"dlcVersion"]) {
        [body appendFormat:@"\nDLC: v%@ (%@ %@)", info[@"dlcVersion"],
         info[@"dlcCount"], NSLocalizedString(@"library.dlcContents", nil)];
    } else {
        [body appendFormat:@"\nDLC: %@", NSLocalizedString(@"library.notInstalled", nil)];
    }
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:[MKCoreSession titleForGameURL:url]
                                        ?: url.lastPathComponent
                         message:body
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                              style:UIAlertActionStyleDefault
                                            handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)exportSaveForGameURL:(NSURL *)url {
    uint64_t tid = [MKCoreSession titleIDForGameURL:url];
    if (!tid) {
        [self showMessage:NSLocalizedString(@"save.exportFailed", nil)];
        return;
    }
    NSString *name = [NSString stringWithFormat:@"%@.3ds.sav",
                      url.lastPathComponent.stringByDeletingPathExtension];
    NSURL *dest = [NSURL fileURLWithPath:[NSTemporaryDirectory()
                                             stringByAppendingPathComponent:name]];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        BOOL ok = [MKSaveArchive
            exportSaveForTitleID:[NSString stringWithFormat:@"%016llx",
                                  (unsigned long long)tid]
           fromCoreUserDirectory:MKLibrary.sharedLibrary.coreUserDirectory
                           toURL:dest
                           error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!ok) {
                [self showMessage:error.localizedDescription
                                      ?: NSLocalizedString(@"save.exportFailed", nil)];
                return;
            }
            UIActivityViewController *share =
                [[UIActivityViewController alloc] initWithActivityItems:@[dest]
                                                  applicationActivities:nil];
            share.popoverPresentationController.sourceView = self.view;
            [self presentViewController:share animated:YES completion:nil];
        });
    });
}

@end
