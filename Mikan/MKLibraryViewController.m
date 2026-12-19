#import "MKLibraryViewController.h"
#import "MKLibrary.h"
#import "MKCore.h"
#import "MKPlayViewController.h"
#import "MKRetroPlayViewController.h"
#import "MKCemuPlayViewController.h"
#import "MKSystem.h"
#import "MKWelcomeViewController.h"
#import "MKSaveArchive.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <PhotosUI/PhotosUI.h>

@interface MKLibraryViewController ()
    <UIDocumentPickerDelegate, PHPickerViewControllerDelegate, UISearchResultsUpdating>
@property (nonatomic, copy) NSArray<NSURL *> *games;
@property (nonatomic, copy) NSArray<NSURL *> *allGames;
@property (nonatomic, copy) NSString *systemFilter; // nil = all systems
@property (nonatomic, copy) NSString *searchText;
@property (nonatomic, assign) uint64_t saveImportTitleID;
@property (nonatomic, assign) BOOL saveImportPending;
@property (nonatomic, assign) uint64_t modImportTitleID;
@property (nonatomic, assign) BOOL modImportPending;
@property (nonatomic, assign) uint64_t cheatImportTitleID;
@property (nonatomic, assign) BOOL cheatImportPending;
@property (nonatomic, assign) uint64_t coverTitleID;
@property (nonatomic, strong) NSURL *coverGameURL;
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *iconCache;
@property (nonatomic, strong)
    NSMutableDictionary<NSString *, NSNumber *> *titleIDCache;
/// Title/publisher parsing opens the game file (SMDH); cache hits so
/// scrolling and search keystrokes never re-parse on the main thread.
@property (nonatomic, strong)
    NSMutableDictionary<NSString *, NSString *> *titleCache;
@property (nonatomic, strong)
    NSMutableDictionary<NSString *, NSString *> *publisherCache;
@end

@implementation MKLibraryViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Mikan";
    self.navigationController.navigationBar.prefersLargeTitles = YES;
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                      target:self
                                                      action:@selector(importTapped)];
    self.navigationItem.rightBarButtonItem.accessibilityLabel =
        NSLocalizedString(@"library.importGames", nil);
    _iconCache = [NSCache new];
    _iconCache.countLimit = 200;
    _iconCache.totalCostLimit = 8 * 1024 * 1024;
    _titleIDCache = [NSMutableDictionary dictionary];
    _titleCache = [NSMutableDictionary dictionary];
    _publisherCache = [NSMutableDictionary dictionary];
    // Library stays simple as systems are added: one list, search, and a
    // single system filter menu. No per-system tabs.
    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.searchResultsUpdater = self;
    search.obscuresBackgroundDuringPresentation = NO;
    search.searchBar.placeholder = NSLocalizedString(@"library.search", nil);
    self.navigationItem.searchController = search;
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"line.3.horizontal.decrease.circle"]
                                         style:UIBarButtonItemStylePlain
                                        target:self action:@selector(filterTapped)];
    self.navigationItem.leftBarButtonItem.accessibilityLabel =
        NSLocalizedString(@"library.filter", nil);
    [self reload];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reload];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    self.searchText = searchController.searchBar.text;
    [self reload];
}

- (void)filterTapped {
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:NSLocalizedString(@"library.filter", nil)
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"library.allSystems", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            weakSelf.systemFilter = nil; [weakSelf reload];
        }]];
    for (MKSystem *system in MKSystemRegistry.allSystems) {
        [sheet addAction:[UIAlertAction actionWithTitle:system.displayName
            style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                weakSelf.systemFilter = system.identifier; [weakSelf reload];
            }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.cancel", nil)
        style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.barButtonItem = self.navigationItem.leftBarButtonItem;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)reload {
    self.allGames = [MKLibrary.sharedLibrary gameFiles];
    NSMutableArray<NSURL *> *filtered = [NSMutableArray array];
    for (NSURL *url in self.allGames) {
        MKSystem *system = [MKSystemRegistry systemForFileURL:url];
        if (self.systemFilter && ![system.identifier isEqualToString:self.systemFilter]) continue;
        if (self.searchText.length &&
            [url.lastPathComponent rangeOfString:self.searchText
                options:NSCaseInsensitiveSearch].location == NSNotFound) continue;
        [filtered addObject:url];
    }
    // Grouped by system, then name, so multi-system libraries stay tidy.
    [filtered sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
        NSString *sa = [MKSystemRegistry systemForFileURL:a].displayName ?: @"";
        NSString *sb = [MKSystemRegistry systemForFileURL:b].displayName ?: @"";
        NSComparisonResult bySystem = [sa compare:sb];
        return bySystem != NSOrderedSame ? bySystem
            : [a.lastPathComponent compare:b.lastPathComponent options:NSCaseInsensitiveSearch];
    }];
    self.games = filtered;
    [self.tableView reloadData];
    if (self.games.count == 0) {
        BOOL filtering = self.searchText.length > 0 || self.systemFilter != nil;
        UILabel *empty = [UILabel new];
        empty.text = NSLocalizedString(
            filtering ? @"library.noResults" : @"library.empty", nil);
        empty.numberOfLines = 0;
        empty.textAlignment = NSTextAlignmentCenter;
        empty.textColor = UIColor.secondaryLabelColor;
        empty.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        empty.adjustsFontForContentSizeCategory = YES;
        UIStackView *stack = [[UIStackView alloc]
            initWithArrangedSubviews:@[empty]];
        stack.axis = UILayoutConstraintAxisVertical;
        stack.alignment = UIStackViewAlignmentFill;
        stack.spacing = 16;
        if (!filtering) {
            UIButton *importButton =
                [UIButton buttonWithType:UIButtonTypeSystem];
            [importButton setTitle:NSLocalizedString(@"library.importGames", nil)
                          forState:UIControlStateNormal];
            importButton.titleLabel.font =
                [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
            importButton.titleLabel.adjustsFontForContentSizeCategory = YES;
            [importButton addTarget:self action:@selector(importTapped)
                   forControlEvents:UIControlEventTouchUpInside];
            [importButton.heightAnchor constraintGreaterThanOrEqualToConstant:44]
                .active = YES;
            [stack addArrangedSubview:importButton];
        }
        UIView *background = [UIView new];
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [background addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.centerYAnchor constraintEqualToAnchor:background.centerYAnchor],
            [stack.leadingAnchor constraintEqualToAnchor:background.leadingAnchor
                                                constant:32],
            [stack.trailingAnchor constraintEqualToAnchor:background.trailingAnchor
                                                 constant:-32],
        ]];
        self.tableView.backgroundView = background;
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
    if (self.cheatImportPending) {
        uint64_t tid = self.cheatImportTitleID;
        self.cheatImportTitleID = 0;
        self.cheatImportPending = NO;
        [self importCheatFileAtURL:urls.firstObject titleID:tid];
        return;
    }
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
    self.cheatImportPending = NO;
    self.cheatImportTitleID = 0;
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
                                                message:[NSString stringWithFormat:@"%@\n\n%@",
                                                    NSLocalizedString(@"import.failed.hint", nil),
                                                    [rejected componentsJoinedByString:@"\n"]]
                                         preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.ok", nil)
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
    if (indexPath.row < 0 ||
        indexPath.row >= (NSInteger)self.games.count) return cell;
    NSURL *url = self.games[(NSUInteger)indexPath.row];
    cell.textLabel.text = [self cachedTitleForGameURL:url]
                              ?: url.lastPathComponent.stringByDeletingPathExtension;
    NSNumber *size = nil;
    [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    NSString *publisher = [self cachedPublisherForGameURL:url];
    MKSystem *gameSystem = [MKSystemRegistry systemForFileURL:url];
    NSString *experimental = gameSystem.experimental
        ? [NSString stringWithFormat:@" · %@",
              NSLocalizedString(@"retro.experimental", nil)] : @"";
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@%@ · %@%@",
        publisher ? [publisher stringByAppendingString:@" · "] : @"",
        url.pathExtension.uppercaseString,
        [NSByteCountFormatter stringFromByteCount:size.longLongValue
                                       countStyle:NSByteCountFormatterCountStyleFile],
        experimental];
    // Custom cover art if the user set one, else the SMDH icon.
    // Cached; loaded off the main thread (encrypted titles need key
    // work) and applied only if the cell still shows this game.
    UIImage *icon = [self.iconCache objectForKey:url.path];
    // Placeholder keeps row layout stable while the real icon loads.
    cell.imageView.image = icon
        ?: [UIImage systemImageNamed:@"gamecontroller"];
    cell.imageView.tintColor = UIColor.secondaryLabelColor;
    cell.imageView.isAccessibilityElement = NO;
    cell.imageView.contentMode = UIViewContentModeScaleAspectFill;
    cell.imageView.layer.cornerRadius = 8;
    cell.imageView.clipsToBounds = YES;
    if (!icon) {
        __weak MKLibraryViewController *weakSelf = self;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            MKLibraryViewController *self_ = weakSelf;
            if (!self_) return;
            uint64_t tid = [self_ cachedTitleIDForGameURL:url];
            UIImage *loaded = nil;
            if (tid) {
                NSURL *cover = [MKLibrary.sharedLibrary coverURLForTitleID:tid];
                loaded = [UIImage imageWithContentsOfFile:cover.path];
            }
            if (!loaded) loaded = [MKCoreSession iconForGameURL:url];
            if (!loaded) return;
            [self_.iconCache setObject:loaded forKey:url.path cost:(NSUInteger)(loaded.size.width * loaded.size.height * 4)];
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
    if (indexPath.row < 0 ||
        indexPath.row >= (NSInteger)self.games.count) return;
    NSURL *url = self.games[(NSUInteger)indexPath.row];
    MKSystem *system = [MKSystemRegistry systemForFileURL:url];
    if (system.isWiiU) {
        MKCemuPlayViewController *wiiu =
            [[MKCemuPlayViewController alloc] initWithGameURL:url];
        wiiu.modalPresentationStyle = UIModalPresentationFullScreen;
        [self presentViewController:wiiu animated:YES completion:nil];
        return;
    }
    if (system && system.backend == MKSystemBackendLibretro) {
        MKRetroPlayViewController *retro =
            [[MKRetroPlayViewController alloc] initWithSystem:system gameURL:url];
        [self presentViewController:retro animated:YES completion:nil];
        return;
    }
    if ([MKCoreSession titleIDForGameURL:url] == 0 &&
        !MKLibrary.sharedLibrary.hasAESKeys) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:NSLocalizedString(@"library.keysRequired.title", nil)
                             message:NSLocalizedString(@"library.keysRequired.body", nil)
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.ok", nil)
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
    if (indexPath.row < 0 ||
        indexPath.row >= (NSInteger)self.games.count) return nil;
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
                                             if (!ok)
                                                 [weakSelf showMessage:
                                                     NSLocalizedString(@"library.deleteFailed", nil)];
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
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.ok", nil)
                                              style:UIAlertActionStyleDefault
                                            handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView
    contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
                                        point:(CGPoint)point {
    if (indexPath.row < 0 ||
        indexPath.row >= (NSInteger)self.games.count) return nil;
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
        UIAction *importCheats = [UIAction
            actionWithTitle:NSLocalizedString(@"library.importCheats", nil)
                      image:[UIImage systemImageNamed:@"wand.and.stars"]
                 identifier:nil
                    handler:^(__kindof UIAction *action) {
                        weakSelf.cheatImportTitleID =
                            [MKCoreSession titleIDForGameURL:url];
                        weakSelf.cheatImportPending = YES;
                        UIDocumentPickerViewController *picker =
                            [[UIDocumentPickerViewController alloc]
                                initForOpeningContentTypes:@[UTTypePlainText,
                                                             UTTypeData]
                                                    asCopy:YES];
                        picker.delegate = weakSelf;
                        [weakSelf presentViewController:picker
                                               animated:YES completion:nil];
                    }];
        UIAction *setCover = [UIAction
            actionWithTitle:NSLocalizedString(@"library.setCover", nil)
                      image:[UIImage systemImageNamed:@"photo"]
                 identifier:nil
                    handler:^(__kindof UIAction *action) {
                        [weakSelf pickCoverForGameURL:url];
                    }];
        NSMutableArray<UIMenuElement *> *children =
            [NSMutableArray arrayWithArray:@[info, exportSave, importSave,
                                             importMod, importCheats,
                                             setCover]];
        uint64_t tid = [weakSelf cachedTitleIDForGameURL:url];
        if (tid && [NSFileManager.defaultManager
                fileExistsAtPath:[MKLibrary.sharedLibrary
                                     coverURLForTitleID:tid].path]) {
            UIAction *removeCover = [UIAction
                actionWithTitle:NSLocalizedString(@"library.removeCover", nil)
                          image:[UIImage systemImageNamed:@"photo.badge.minus"]
                     identifier:nil
                        handler:^(__kindof UIAction *action) {
                            [NSFileManager.defaultManager
                                removeItemAtURL:[MKLibrary.sharedLibrary
                                                    coverURLForTitleID:tid]
                                          error:nil];
                            [weakSelf.iconCache removeObjectForKey:url.path];
                            [weakSelf reload];
                        }];
            removeCover.attributes = UIMenuElementAttributesDestructive;
            [children addObject:removeCover];
        }
        return [UIMenu menuWithChildren:children];
    }];
}

- (NSString *)cachedTitleForGameURL:(NSURL *)url {
    @synchronized (self.titleCache) {
        NSString *cached = self.titleCache[url.path];
        if (cached) return cached;
        NSString *title = [MKCoreSession titleForGameURL:url];
        // Only cache hits: a nil may become readable once keys arrive.
        if (title) self.titleCache[url.path] = title;
        return title;
    }
}

- (NSString *)cachedPublisherForGameURL:(NSURL *)url {
    @synchronized (self.publisherCache) {
        NSString *cached = self.publisherCache[url.path];
        if (cached) return cached;
        NSString *publisher = [MKCoreSession publisherForGameURL:url];
        if (publisher) self.publisherCache[url.path] = publisher;
        return publisher;
    }
}

- (uint64_t)cachedTitleIDForGameURL:(NSURL *)url {
    // Called from cell loading (background) and menus (main); the
    // lock also serializes loader access.
    @synchronized (self.titleIDCache) {
        NSNumber *cached = self.titleIDCache[url.path];
        if (cached) return cached.unsignedLongLongValue;
        uint64_t tid = [MKCoreSession titleIDForGameURL:url];
        // Only cache hits: a 0 may become readable once keys are imported.
        if (tid) self.titleIDCache[url.path] = @(tid);
        return tid;
    }
}

// MARK: Cheat import

// Gateway/Action Replay cheat file: [name] blocks followed by
// "XXXXXXXX YYYYYYYY" hex lines. Reject anything else up front so a
// wrong file cannot silently replace working cheats.
- (BOOL)isValidCheatText:(NSString *)text {
    if (!text.length || text.length > 2 * 1024 * 1024) return NO;
    NSRegularExpression *header = [NSRegularExpression
        regularExpressionWithPattern:@"^\\s*\\*?\\s*\\[[^\\]]+\\]"
                             options:NSRegularExpressionAnchorsMatchLines
                               error:nil];
    NSRegularExpression *code = [NSRegularExpression
        regularExpressionWithPattern:@"^[0-9A-Fa-f]{8}[ \\t]+[0-9A-Fa-f]{8}"
                             options:NSRegularExpressionAnchorsMatchLines
                               error:nil];
    NSRange range = NSMakeRange(0, text.length);
    return [header firstMatchInString:text options:0 range:range] &&
           [code firstMatchInString:text options:0 range:range];
}

- (void)importCheatFileAtURL:(NSURL *)url titleID:(uint64_t)tid {
    if (!url || !tid) {
        [self showMessage:NSLocalizedString(@"cheat.importFailed", nil)];
        return;
    }
    // A file named <16 hex>.txt for a different title is a mistap.
    NSString *base = url.lastPathComponent.stringByDeletingPathExtension;
    NSCharacterSet *hex = [NSCharacterSet
        characterSetWithCharactersInString:@"0123456789abcdefABCDEF"];
    if (base.length == 16 &&
        [base rangeOfCharacterFromSet:hex.invertedSet].location == NSNotFound) {
        NSString *expected = [NSString stringWithFormat:@"%016llX",
                              (unsigned long long)tid];
        if (![base.uppercaseString isEqualToString:expected]) {
            [self showMessage:NSLocalizedString(@"cheat.titleMismatch", nil)];
            return;
        }
    }
    NSNumber *cheatSize = nil;
    [url getResourceValue:&cheatSize forKey:NSURLFileSizeKey error:nil];
    if (cheatSize.longLongValue > 2 * 1024 * 1024) {
        [self showMessage:NSLocalizedString(@"cheat.invalid", nil)];
        return;
    }
    NSData *data = [NSData dataWithContentsOfURL:url];
    NSString *text = data
        ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
        : nil;
    if (!text && data)
        text = [[NSString alloc] initWithData:data
                                     encoding:NSISOLatin1StringEncoding];
    if (![self isValidCheatText:text]) {
        [self showMessage:NSLocalizedString(@"cheat.invalid", nil)];
        return;
    }
    NSURL *dest = [MKLibrary.sharedLibrary.cheatsDirectory
        URLByAppendingPathComponent:
            [NSString stringWithFormat:@"%016llX.txt",
                                       (unsigned long long)tid]];
    void (^install)(void) = ^{
        NSError *error = nil;
        [MKLibrary.sharedLibrary prepareDirectories];
        BOOL ok = [data writeToURL:dest options:NSDataWritingAtomic
                             error:&error];
        [self showMessage:NSLocalizedString(
            ok ? @"cheat.imported" : @"cheat.importFailed", nil)];
    };
    if (![NSFileManager.defaultManager fileExistsAtPath:dest.path]) {
        install();
        return;
    }
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:NSLocalizedString(
                                     @"confirm.overwriteImport.title", nil)
                         message:[NSString stringWithFormat:NSLocalizedString(
                                     @"confirm.overwriteImport.message", nil),
                                     dest.lastPathComponent]
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                  style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"confirm.overwrite", nil)
                  style:UIAlertActionStyleDestructive
                handler:^(__unused UIAlertAction *a) { install(); }]];
    // Present after the picker finishes dismissing.
    dispatch_async(dispatch_get_main_queue(), ^{
        [self presentViewController:alert animated:YES completion:nil];
    });
}

// MARK: Custom cover art

- (void)pickCoverForGameURL:(NSURL *)url {
    uint64_t tid = [self cachedTitleIDForGameURL:url];
    if (!tid) {
        [self showMessage:NSLocalizedString(@"cover.failed", nil)];
        return;
    }
    self.coverTitleID = tid;
    self.coverGameURL = url;
    PHPickerConfiguration *config = [PHPickerConfiguration new];
    config.filter = [PHPickerFilter imagesFilter];
    config.selectionLimit = 1;
    PHPickerViewController *picker =
        [[PHPickerViewController alloc] initWithConfiguration:config];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)picker:(PHPickerViewController *)picker
    didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *provider = results.firstObject.itemProvider;
    uint64_t tid = self.coverTitleID;
    NSURL *gameURL = self.coverGameURL;
    self.coverTitleID = 0;
    self.coverGameURL = nil;
    if (!provider || !tid) return;
    if (![provider canLoadObjectOfClass:UIImage.class]) {
        [self showMessage:NSLocalizedString(@"cover.failed", nil)];
        return;
    }
    __weak MKLibraryViewController *weakSelf = self;
    [provider loadObjectOfClass:UIImage.class
              completionHandler:^(__kindof id<NSItemProviderReading> object,
                                  NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            MKLibraryViewController *self_ = weakSelf;
            UIImage *image = [object isKindOfClass:UIImage.class]
                                 ? (UIImage *)object : nil;
            if (!self_ || !image || image.size.width < 1 ||
                image.size.height < 1) {
                [self_ showMessage:NSLocalizedString(@"cover.failed", nil)];
                return;
            }
            // Center-crop to a square 48pt icon (96px) so library
            // rows keep their layout whatever the source aspect is.
            CGSize size = CGSizeMake(48, 48);
            UIGraphicsImageRendererFormat *format =
                [UIGraphicsImageRendererFormat defaultFormat];
            format.scale = 2;
            UIGraphicsImageRenderer *renderer =
                [[UIGraphicsImageRenderer alloc] initWithSize:size
                                                       format:format];
            UIImage *square = [renderer
                imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
                    CGFloat scale = MAX(size.width / image.size.width,
                                        size.height / image.size.height);
                    CGSize draw = CGSizeMake(image.size.width * scale,
                                             image.size.height * scale);
                    [image drawInRect:CGRectMake((size.width - draw.width) / 2,
                                                 (size.height - draw.height) / 2,
                                                 draw.width, draw.height)];
                }];
            [MKLibrary.sharedLibrary prepareDirectories];
            NSURL *dest = [MKLibrary.sharedLibrary coverURLForTitleID:tid];
            BOOL ok = [UIImagePNGRepresentation(square)
                writeToURL:dest atomically:YES];
            if (ok && gameURL)
                [self_.iconCache removeObjectForKey:gameURL.path];
            if (ok) [self_ reload];
            else [self_ showMessage:NSLocalizedString(@"cover.failed", nil)];
        });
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
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.ok", nil)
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
