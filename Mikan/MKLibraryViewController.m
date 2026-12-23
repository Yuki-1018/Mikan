#import "MKLibraryViewController.h"
#import "MKLibrary.h"
#import "MKCore.h"
#import "MKPlayViewController.h"
#import "MKRetroPlayViewController.h"
#import "MKCemuPlayViewController.h"
#import "MKSystem.h"
#import "MKWelcomeViewController.h"
#import "MKSaveArchive.h"
#import "MKGameAddonsViewController.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <PhotosUI/PhotosUI.h>

typedef NS_ENUM(NSInteger, MKLibrarySort) {
    MKLibrarySortSystem = 0, // grouped by system, then name (default)
    MKLibrarySortName,
    MKLibrarySortRecentlyPlayed,
    MKLibrarySortRecentlyAdded,
};

@interface MKLibraryViewController ()
    <UIDocumentPickerDelegate, PHPickerViewControllerDelegate, UISearchResultsUpdating>
@property (nonatomic, copy) NSArray<NSURL *> *games;
@property (nonatomic, copy) NSArray<NSURL *> *allGames;
@property (nonatomic, copy) NSString *systemFilter; // nil = all systems
@property (nonatomic, copy) NSString *searchText;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, strong) UIBarButtonItem *importButton;
/// Sort order persists; system/favorites filters and search are
/// session-only so the library never opens apparently empty.
@property (nonatomic, assign) MKLibrarySort sortMode;
@property (nonatomic, assign) BOOL favoritesOnly;
/// Favorites and last-played dates, keyed by libraryKeyForURL:
/// (path relative to Documents, so installed .app titles with the
/// same file name never collide and container moves keep them).
@property (nonatomic, strong) NSMutableSet<NSString *> *favorites;
@property (nonatomic, strong)
    NSMutableDictionary<NSString *, NSNumber *> *lastPlayed;
/// Paths whose title/publisher parse already ran in the background
/// (suffixed with the keys state, so importing aes_keys.txt lets
/// previously unreadable titles resolve on the next pass).
@property (nonatomic, strong) NSMutableSet<NSString *> *warmedPaths;
@property (nonatomic, assign) BOOL warmingTitles;
@property (nonatomic, assign) uint64_t saveImportTitleID;
@property (nonatomic, assign) BOOL saveImportPending;
@property (nonatomic, strong) MKAddonsImportHelper *importHelper;
@property (nonatomic, strong) UIBarButtonItem *savedRightBarButtonItem;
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
    _importButton =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                      target:self
                                                      action:@selector(importTapped)];
    _importButton.accessibilityLabel =
        NSLocalizedString(@"library.importGames", nil);
    self.navigationItem.rightBarButtonItem = _importButton;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    _sortMode = (MKLibrarySort)[defaults integerForKey:@"MKLibrarySort"];
    if (_sortMode < MKLibrarySortSystem ||
        _sortMode > MKLibrarySortRecentlyAdded)
        _sortMode = MKLibrarySortSystem;
    _favorites = [NSMutableSet setWithArray:
        [defaults arrayForKey:@"MKLibraryFavorites"] ?: @[]];
    _lastPlayed = [NSMutableDictionary dictionaryWithDictionary:
        [defaults dictionaryForKey:@"MKLibraryLastPlayed"] ?: @{}];
    _warmedPaths = [NSMutableSet set];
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
    self.searchController = search;
    self.navigationItem.searchController = search;
    // One pull-down menu holds system filter, sort order and the
    // favorites toggle: no extra toolbar buttons to learn.
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithImage:[UIImage systemImageNamed:
                           @"line.3.horizontal.decrease.circle"]
                 menu:[self filterMenu]];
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

- (NSString *)libraryKeyForURL:(NSURL *)url {
    NSString *docs = MKLibrary.sharedLibrary.documentsDirectory.path;
    if ([url.path hasPrefix:[docs stringByAppendingString:@"/"]])
        return [url.path substringFromIndex:docs.length + 1];
    return url.lastPathComponent;
}

- (BOOL)isFavoriteURL:(NSURL *)url {
    return [self.favorites containsObject:[self libraryKeyForURL:url]];
}

- (void)saveFavorites {
    [NSUserDefaults.standardUserDefaults
        setObject:self.favorites.allObjects forKey:@"MKLibraryFavorites"];
}

- (void)toggleFavoriteForURL:(NSURL *)url {
    NSString *key = [self libraryKeyForURL:url];
    if ([self.favorites containsObject:key])
        [self.favorites removeObject:key];
    else
        [self.favorites addObject:key];
    [self saveFavorites];
    [self reload];
}

- (void)recordPlayedURL:(NSURL *)url {
    self.lastPlayed[[self libraryKeyForURL:url]] =
        @([NSDate date].timeIntervalSince1970);
    [NSUserDefaults.standardUserDefaults setObject:self.lastPlayed
                                            forKey:@"MKLibraryLastPlayed"];
}

- (UIMenu *)filterMenu {
    __weak MKLibraryViewController *weakSelf = self;
    UIAction *favorites = [UIAction
        actionWithTitle:NSLocalizedString(@"library.favoritesOnly", nil)
                  image:[UIImage systemImageNamed:@"star"]
             identifier:nil
                handler:^(__kindof UIAction *action) {
                    weakSelf.favoritesOnly = !weakSelf.favoritesOnly;
                    [weakSelf refreshFilterButton];
                    [weakSelf reload];
                }];
    favorites.state = self.favoritesOnly ? UIMenuElementStateOn
                                         : UIMenuElementStateOff;

    NSArray<NSString *> *sortKeys = @[@"library.sort.system",
                                      @"library.sort.name",
                                      @"library.sort.recentlyPlayed",
                                      @"library.sort.recentlyAdded"];
    NSMutableArray<UIMenuElement *> *sortActions = [NSMutableArray array];
    for (NSUInteger i = 0; i < sortKeys.count; i++) {
        UIAction *action = [UIAction
            actionWithTitle:NSLocalizedString(sortKeys[i], nil)
                      image:nil identifier:nil
                    handler:^(__kindof UIAction *a) {
                        weakSelf.sortMode = (MKLibrarySort)i;
                        [NSUserDefaults.standardUserDefaults
                            setInteger:(NSInteger)i
                                forKey:@"MKLibrarySort"];
                        [weakSelf refreshFilterButton];
                        [weakSelf reload];
                    }];
        action.state = (MKLibrarySort)i == self.sortMode
                           ? UIMenuElementStateOn : UIMenuElementStateOff;
        [sortActions addObject:action];
    }
    UIMenu *sortMenu = [UIMenu
        menuWithTitle:NSLocalizedString(@"library.sort", nil)
                image:[UIImage systemImageNamed:@"arrow.up.arrow.down"]
           identifier:nil options:0 children:sortActions];

    NSMutableArray<UIMenuElement *> *systemActions = [NSMutableArray array];
    UIAction *all = [UIAction
        actionWithTitle:NSLocalizedString(@"library.allSystems", nil)
                  image:nil identifier:nil
                handler:^(__kindof UIAction *a) {
                    weakSelf.systemFilter = nil;
                    [weakSelf refreshFilterButton];
                    [weakSelf reload];
                }];
    all.state = self.systemFilter == nil ? UIMenuElementStateOn
                                         : UIMenuElementStateOff;
    [systemActions addObject:all];
    for (MKSystem *system in MKSystemRegistry.allSystems) {
        UIAction *action = [UIAction
            actionWithTitle:system.displayName
                      image:nil identifier:nil
                    handler:^(__kindof UIAction *a) {
                        weakSelf.systemFilter = system.identifier;
                        [weakSelf refreshFilterButton];
                        [weakSelf reload];
                    }];
        action.state = [system.identifier isEqualToString:self.systemFilter]
                           ? UIMenuElementStateOn : UIMenuElementStateOff;
        [systemActions addObject:action];
    }
    UIMenu *systemMenu = [UIMenu
        menuWithTitle:NSLocalizedString(@"library.filter", nil)
                image:[UIImage systemImageNamed:
                           @"line.3.horizontal.decrease.circle"]
           identifier:nil options:0 children:systemActions];

    return [UIMenu menuWithTitle:@"" children:@[favorites, sortMenu,
                                                systemMenu]];
}

/// Rebuild the menu (checkmarks) and fill the icon while a filter
/// is active, so a filtered library is never a mystery.
- (void)refreshFilterButton {
    BOOL filtering = self.systemFilter != nil || self.favoritesOnly;
    UIBarButtonItem *item = self.navigationItem.leftBarButtonItem;
    item.image = [UIImage systemImageNamed:filtering
        ? @"line.3.horizontal.decrease.circle.fill"
        : @"line.3.horizontal.decrease.circle"];
    item.menu = [self filterMenu];
}

- (void)clearFiltersTapped {
    self.systemFilter = nil;
    self.favoritesOnly = NO;
    self.searchText = nil;
    self.searchController.searchBar.text = nil;
    [self.searchController setActive:NO];
    [self refreshFilterButton];
    [self reload];
}

- (void)reload {
    self.allGames = [MKLibrary.sharedLibrary gameFiles];
    // Drop favorites / last-played entries for games that are gone,
    // so re-importing a same-named file later starts clean.
    NSMutableSet<NSString *> *present = [NSMutableSet set];
    for (NSURL *url in self.allGames)
        [present addObject:[self libraryKeyForURL:url]];
    NSUInteger favoriteCount = self.favorites.count;
    [self.favorites intersectSet:present];
    if (self.favorites.count != favoriteCount) [self saveFavorites];
    NSMutableArray<NSString *> *stalePlayed = [NSMutableArray array];
    for (NSString *key in self.lastPlayed)
        if (![present containsObject:key]) [stalePlayed addObject:key];
    if (stalePlayed.count) {
        [self.lastPlayed removeObjectsForKeys:stalePlayed];
        [NSUserDefaults.standardUserDefaults setObject:self.lastPlayed
                                                forKey:@"MKLibraryLastPlayed"];
    }

    NSMutableArray<NSURL *> *filtered = [NSMutableArray array];
    for (NSURL *url in self.allGames) {
        MKSystem *system = [MKSystemRegistry systemForFileURL:url];
        if (self.systemFilter && ![system.identifier isEqualToString:self.systemFilter]) continue;
        if (self.favoritesOnly && ![self isFavoriteURL:url]) continue;
        if (self.searchText.length && ![self url:url
                                   matchesSearch:self.searchText
                                          system:system]) continue;
        [filtered addObject:url];
    }
    [self sortGames:filtered];
    self.games = filtered;
    [self.tableView reloadData];
    [self warmTitleCache];
    if (self.games.count == 0) {
        BOOL filtering = self.allGames.count > 0 &&
                         (self.searchText.length > 0 ||
                          self.systemFilter != nil || self.favoritesOnly);
        BOOL noFavorites = self.favoritesOnly &&
                           self.searchText.length == 0 &&
                           self.systemFilter == nil &&
                           self.allGames.count > 0;
        UILabel *empty = [UILabel new];
        empty.text = NSLocalizedString(
            noFavorites ? @"library.noFavorites"
            : filtering ? @"library.noResults" : @"library.empty", nil);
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
            UILabel *hint = [UILabel new];
            hint.text = NSLocalizedString(@"library.empty.filesHint", nil);
            hint.numberOfLines = 0;
            hint.textAlignment = NSTextAlignmentCenter;
            hint.textColor = UIColor.secondaryLabelColor;
            hint.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
            hint.adjustsFontForContentSizeCategory = YES;
            [stack addArrangedSubview:hint];
        } else {
            UIButton *clearButton =
                [UIButton buttonWithType:UIButtonTypeSystem];
            [clearButton setTitle:NSLocalizedString(@"library.clearFilters", nil)
                         forState:UIControlStateNormal];
            clearButton.titleLabel.font =
                [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
            clearButton.titleLabel.adjustsFontForContentSizeCategory = YES;
            [clearButton addTarget:self action:@selector(clearFiltersTapped)
                  forControlEvents:UIControlEventTouchUpInside];
            [clearButton.heightAnchor constraintGreaterThanOrEqualToConstant:44]
                .active = YES;
            [stack addArrangedSubview:clearButton];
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

/// Search matches the file name, the cached game title and
/// publisher (filled in the background, see warmTitleCache), and
/// the system name. Cache peeks only: a keystroke never parses a
/// game file on the main thread.
- (BOOL)url:(NSURL *)url matchesSearch:(NSString *)search
                             system:(MKSystem *)system {
    NSStringCompareOptions options =
        NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch;
    NSArray<NSString *> *fields = @[
        url.lastPathComponent,
        [self peekTitleForGameURL:url] ?: @"",
        [self peekPublisherForGameURL:url] ?: @"",
        system.displayName ?: @"",
    ];
    for (NSString *field in fields)
        if ([field rangeOfString:search options:options].location !=
            NSNotFound)
            return YES;
    return NO;
}

- (NSString *)displayNameForGameURL:(NSURL *)url {
    return [self peekTitleForGameURL:url]
               ?: url.lastPathComponent.stringByDeletingPathExtension;
}

- (void)sortGames:(NSMutableArray<NSURL *> *)games {
    __weak MKLibraryViewController *weakSelf = self;
    NSComparisonResult (^byName)(NSURL *, NSURL *) =
        ^NSComparisonResult(NSURL *a, NSURL *b) {
            NSComparisonResult byTitle =
                [[weakSelf displayNameForGameURL:a]
                    localizedStandardCompare:
                        [weakSelf displayNameForGameURL:b]];
            return byTitle != NSOrderedSame ? byTitle
                : [a.lastPathComponent
                      localizedStandardCompare:b.lastPathComponent];
        };
    // if/else rather than switch: the RecentlyAdded branch declares
    // and initialises a dictionary, and jumping from a switch to a
    // later case label past that initialisation is a compile error.
    if (self.sortMode == MKLibrarySortName) {
        [games sortUsingComparator:byName];
    } else if (self.sortMode == MKLibrarySortRecentlyPlayed) {
        [games sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
            NSNumber *da = weakSelf.lastPlayed[[weakSelf libraryKeyForURL:a]];
            NSNumber *db = weakSelf.lastPlayed[[weakSelf libraryKeyForURL:b]];
            if (da && db) {
                NSComparisonResult byDate = [db compare:da];
                if (byDate != NSOrderedSame) return byDate;
            } else if (da || db) {
                return da ? NSOrderedAscending : NSOrderedDescending;
            }
            return byName(a, b);
        }];
    } else if (self.sortMode == MKLibrarySortRecentlyAdded) {
        // Creation date is when the file arrived in the library
        // (copying preserves the source modification date).
        NSMutableDictionary<NSString *, NSDate *> *added =
            [NSMutableDictionary dictionary];
        for (NSURL *url in games) {
            NSDate *date = nil;
            [url getResourceValue:&date forKey:NSURLCreationDateKey
                            error:nil];
            if (!date)
                [url getResourceValue:&date
                               forKey:NSURLContentModificationDateKey
                                error:nil];
            added[url.path] = date ?: NSDate.distantPast;
        }
        [games sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
            NSComparisonResult byDate = [added[b.path] compare:added[a.path]];
            return byDate != NSOrderedSame ? byDate : byName(a, b);
        }];
    } else {
        // MKLibrarySortSystem (and any unknown mode)
        // Grouped by system, then name, so multi-system libraries
        // stay tidy.
        [games sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
            NSString *sa = [MKSystemRegistry systemForFileURL:a].displayName ?: @"";
            NSString *sb = [MKSystemRegistry systemForFileURL:b].displayName ?: @"";
            NSComparisonResult bySystem = [sa compare:sb];
            return bySystem != NSOrderedSame ? bySystem : byName(a, b);
        }];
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
}

// Spinner in place of the + button while a MOD/cheat import plans or
// installs in the background, so a large zip does not look like a hang.
- (void (^)(BOOL))importBusyHandler {
    __weak MKLibraryViewController *weakSelf = self;
    return ^(BOOL busy) {
        MKLibraryViewController *self_ = weakSelf;
        if (!self_) return;
        if (busy) {
            if (!self_.savedRightBarButtonItem)
                self_.savedRightBarButtonItem =
                    self_.navigationItem.rightBarButtonItem;
            UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc]
                initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
            [spinner startAnimating];
            self_.navigationItem.rightBarButtonItem =
                [[UIBarButtonItem alloc] initWithCustomView:spinner];
        } else if (self_.savedRightBarButtonItem) {
            self_.navigationItem.rightBarButtonItem =
                self_.savedRightBarButtonItem;
            self_.savedRightBarButtonItem = nil;
        }
    };
}

- (MKAddonsImportHelper *)addonsImportHelper {
    if (!self.importHelper) self.importHelper = [MKAddonsImportHelper new];
    return self.importHelper;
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
    // freeze the UI. Progress is visible (spinner in place of the
    // + button, "Importing n of m" prompt, plus a progress alert for
    // CIA installs) because a silent multi-gigabyte copy/install
    // otherwise looks like nothing happened.
    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc]
        initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    [spinner startAnimating];
    spinner.accessibilityLabel =
        NSLocalizedString(@"library.importGames", nil);
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithCustomView:spinner];
    NSInteger total = (NSInteger)urls.count;
    self.navigationItem.prompt = [NSString stringWithFormat:
        NSLocalizedString(@"import.progress", nil), (long)1, (long)total];
    NSUInteger ciaTotal = 0;
    for (NSURL *url in urls) {
        NSString *ext = url.pathExtension.lowercaseString;
        if ([ext isEqualToString:@"cia"] || [ext isEqualToString:@"bcia"] ||
            [ext isEqualToString:@"zcia"])
            ciaTotal++;
    }
    __block UIAlertController *progressAlert = nil;
    __block UIProgressView *progressView = nil;
    if (ciaTotal > 0) {
        progressAlert = [UIAlertController
            alertControllerWithTitle:NSLocalizedString(@"import.cia.installing", nil)
                             message:@"0%\n\n"  // blank lines reserve room for the progress bar
                      preferredStyle:UIAlertControllerStyleAlert];
        progressView = [[UIProgressView alloc]
            initWithProgressViewStyle:UIProgressViewStyleDefault];
        progressView.translatesAutoresizingMaskIntoConstraints = NO;
        [progressAlert.view addSubview:progressView];
        [NSLayoutConstraint activateConstraints:@[
            [progressView.leadingAnchor
                constraintEqualToAnchor:progressAlert.view.leadingAnchor
                               constant:20],
            [progressView.trailingAnchor
                constraintEqualToAnchor:progressAlert.view.trailingAnchor
                               constant:-20],
            [progressView.bottomAnchor
                constraintEqualToAnchor:progressAlert.view.bottomAnchor
                               constant:-20],
        ]];
        [self presentViewController:progressAlert animated:YES completion:nil];
    }
    __weak MKLibraryViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        // Per-file results with the real reason/message, not bare
        // filenames: a CIA failure says why (missing keys, verification,
        // ...), a CIA success names the installed update/DLC version.
        NSMutableArray<NSString *> *failures = [NSMutableArray array];
        NSMutableArray<NSString *> *successes = [NSMutableArray array];
        BOOL sawUnsupported = NO;
        NSUInteger ciaDone = 0;
        NSInteger imported = 0;
        NSInteger index = 0;
        for (NSURL *url in urls) {
            index++;
            NSInteger current = index;
            dispatch_async(dispatch_get_main_queue(), ^{
                weakSelf.navigationItem.prompt =
                    [NSString stringWithFormat:
                        NSLocalizedString(@"import.progress", nil),
                        (long)current, (long)total];
            });
            if (![MKLibrary isGameFileURL:url]) {
                [failures addObject:url.lastPathComponent];
                sawUnsupported = YES;
                continue;
            }
            NSString *ext = url.pathExtension.lowercaseString;
            if ([ext isEqualToString:@"cia"] || [ext isEqualToString:@"bcia"] ||
                [ext isEqualToString:@"zcia"]) {
                // CIA = install (game/update/DLC), not a plain copy.
                dispatch_semaphore_t done = dispatch_semaphore_create(0);
                __block BOOL ok = NO;
                __block NSString *message = nil;
                NSUInteger ciaIndex = ciaDone;
                [MKCoreSession installCIAAtURL:url
                                      progress:^(double fraction) {
                                          double overall =
                                              (ciaIndex + fraction) / ciaTotal;
                                          progressView.progress = (float)overall;
                                          progressAlert.message = [NSString
                                              stringWithFormat:@"%@\n%d%%\n\n",
                                                  url.lastPathComponent,
                                                  (int)(overall * 100)];
                                      }
                                    completion:^(BOOL success, NSString *msg) {
                                        ok = success;
                                        message = msg;
                                        dispatch_semaphore_signal(done);
                                    }];
                dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
                ciaDone++;
                if (ok) {
                    imported++;
                    if (message.length)
                        [successes addObject:[NSString stringWithFormat:@"%@: %@",
                                                  url.lastPathComponent, message]];
                } else {
                    [failures addObject:message.length
                        ? [NSString stringWithFormat:@"%@: %@",
                              url.lastPathComponent, message]
                        : url.lastPathComponent];
                }
                continue;
            }
            NSError *error = nil;
            if ([MKLibrary.sharedLibrary importGameFileAtURL:url error:&error]) {
                imported++;
            } else {
                [failures addObject:error.localizedDescription.length
                    ? [NSString stringWithFormat:@"%@: %@",
                          url.lastPathComponent, error.localizedDescription]
                    : url.lastPathComponent];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            MKLibraryViewController *self_ = weakSelf;
            if (!self_) return;
            self_.navigationItem.rightBarButtonItem = self_.importButton;
            self_.navigationItem.prompt = nil;
            [self_ reload];
            UIAccessibilityPostNotification(
                UIAccessibilityAnnouncementNotification,
                failures.count == 0
                    ? [NSString stringWithFormat:
                          NSLocalizedString(@"import.result", nil),
                          (long)imported]
                    : NSLocalizedString(@"import.failed", nil));
            void (^showResults)(void) = ^{
                if (failures.count > 0) {
                    NSMutableString *body = [NSMutableString string];
                    // Partial success says so, instead of only listing
                    // the failures as if nothing was imported.
                    if (imported > 0)
                        [body appendFormat:@"%@\n\n",
                            [NSString stringWithFormat:
                                NSLocalizedString(@"import.result", nil),
                                (long)imported]];
                    if (sawUnsupported) {
                        [body appendFormat:@"%@\n\n",
                            NSLocalizedString(@"import.failed.hint", nil)];
                    }
                    [body appendString:[failures componentsJoinedByString:@"\n"]];
                    if (successes.count > 0) {
                        [body appendFormat:@"\n\n%@",
                            [successes componentsJoinedByString:@"\n"]];
                    }
                    UIAlertController *alert = [UIAlertController
                        alertControllerWithTitle:NSLocalizedString(@"import.failed", nil)
                                         message:body
                                  preferredStyle:UIAlertControllerStyleAlert];
                    [alert addAction:[UIAlertAction
                        actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                                  style:UIAlertActionStyleCancel
                                handler:nil]];
                    [alert addAction:[UIAlertAction
                        actionWithTitle:NSLocalizedString(@"common.tryAgain", nil)
                                  style:UIAlertActionStyleDefault
                                handler:^(__unused UIAlertAction *a) {
                                    [weakSelf importTapped];
                                }]];
                    [self_ presentViewController:alert animated:YES completion:nil];
                } else if (successes.count > 0) {
                    UIAlertController *alert = [UIAlertController
                        alertControllerWithTitle:NSLocalizedString(@"import.completed", nil)
                                         message:[successes componentsJoinedByString:@"\n"]
                                  preferredStyle:UIAlertControllerStyleAlert];
                    [alert addAction:[UIAlertAction
                        actionWithTitle:NSLocalizedString(@"common.ok", nil)
                                  style:UIAlertActionStyleDefault
                                handler:nil]];
                    [self_ presentViewController:alert animated:YES completion:nil];
                }
            };
            if (progressAlert) {
                [progressAlert dismissViewControllerAnimated:YES
                                                  completion:showResults];
            } else {
                showResults();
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
    // Peek only: parsing happens in warmTitleCache, never here, so
    // scrolling cannot stall on a game file. The file name shows
    // until the real title arrives and the row updates in place.
    cell.textLabel.text = [self displayNameForGameURL:url];
    NSNumber *size = nil;
    [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    NSString *publisher = [self peekPublisherForGameURL:url];
    MKSystem *gameSystem = [MKSystemRegistry systemForFileURL:url];
    NSString *experimental = gameSystem.experimental
        ? [NSString stringWithFormat:@" · %@",
              NSLocalizedString(@"retro.experimental", nil)] : @"";
    static NSByteCountFormatter *byteFormatter;
    static dispatch_once_t byteOnce;
    dispatch_once(&byteOnce, ^{
        byteFormatter = [NSByteCountFormatter new];
        byteFormatter.countStyle = NSByteCountFormatterCountStyleFile;
    });
    BOOL favorite = [self isFavoriteURL:url];
    NSString *played = @"";
    if (self.sortMode == MKLibrarySortRecentlyPlayed) {
        NSNumber *stamp = self.lastPlayed[[self libraryKeyForURL:url]];
        if (stamp) {
            static NSRelativeDateTimeFormatter *relativeFormatter;
            static dispatch_once_t relativeOnce;
            dispatch_once(&relativeOnce, ^{
                relativeFormatter = [NSRelativeDateTimeFormatter new];
                relativeFormatter.unitsStyle =
                    NSRelativeDateTimeFormatterUnitsStyleShort;
            });
            played = [NSString stringWithFormat:@" · %@",
                [relativeFormatter localizedStringForDate:
                    [NSDate dateWithTimeIntervalSince1970:stamp.doubleValue]
                    relativeToDate:NSDate.date]];
        }
    }
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@%@%@ · %@%@%@",
        favorite ? @"★ " : @"",
        publisher ? [publisher stringByAppendingString:@" · "] : @"",
        url.pathExtension.uppercaseString,
        [byteFormatter stringFromByteCount:size.longLongValue],
        experimental, played];
    // VoiceOver: one label with everything the row shows, plus a
    // custom action for the favorite toggle (long-press menu and
    // leading swipe are not reachable with VoiceOver).
    cell.accessibilityLabel = [NSString stringWithFormat:@"%@, %@, %@%@",
        cell.textLabel.text,
        gameSystem.displayName ?: url.pathExtension.uppercaseString,
        cell.detailTextLabel.text,
        favorite ? [NSString stringWithFormat:@", %@",
                        NSLocalizedString(@"library.favorite", nil)]
                 : @""];
    __weak MKLibraryViewController *weakSelf = self;
    cell.accessibilityCustomActions = @[[[UIAccessibilityCustomAction alloc]
        initWithName:NSLocalizedString(
            favorite ? @"library.favorite.remove"
                     : @"library.favorite.add", nil)
        actionHandler:^BOOL(UIAccessibilityCustomAction *action) {
            [weakSelf toggleFavoriteForURL:url];
            return YES;
        }]];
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
        [self recordPlayedURL:url];
        MKCemuPlayViewController *wiiu =
            [[MKCemuPlayViewController alloc] initWithGameURL:url];
        wiiu.modalPresentationStyle = UIModalPresentationFullScreen;
        [self presentViewController:wiiu animated:YES completion:nil];
        return;
    }
    if (system && system.backend == MKSystemBackendLibretro) {
        [self recordPlayedURL:url];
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
        [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                                                  style:UIAlertActionStyleCancel
                                                handler:nil]];
        __weak MKLibraryViewController *weakSelf = self;
        [alert addAction:[UIAlertAction
            actionWithTitle:NSLocalizedString(@"library.openSettings", nil)
                      style:UIAlertActionStyleDefault
                    handler:^(__unused UIAlertAction *a) {
                        // Settings is the second tab; the keys row is
                        // under By System > Nintendo 3DS there.
                        weakSelf.tabBarController.selectedIndex = 1;
                    }]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    [self recordPlayedURL:url];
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
            NSString *name = [weakSelf peekTitleForGameURL:url]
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

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
    leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.row < 0 ||
        indexPath.row >= (NSInteger)self.games.count) return nil;
    NSURL *url = self.games[(NSUInteger)indexPath.row];
    BOOL favorite = [self isFavoriteURL:url];
    __weak MKLibraryViewController *weakSelf = self;
    UIContextualAction *toggle = [UIContextualAction
        contextualActionWithStyle:UIContextualActionStyleNormal
                            title:NSLocalizedString(
                                favorite ? @"library.favorite.remove"
                                         : @"library.favorite.add", nil)
                          handler:^(UIContextualAction *action,
                                    UIView *sourceView,
                                    void (^completion)(BOOL)) {
                              [weakSelf toggleFavoriteForURL:url];
                              completion(YES);
                          }];
    toggle.image = [UIImage systemImageNamed:favorite ? @"star.slash"
                                                       : @"star.fill"];
    toggle.backgroundColor = UIColor.systemOrangeColor;
    UISwipeActionsConfiguration *config =
        [UISwipeActionsConfiguration configurationWithActions:@[toggle]];
    config.performsFirstActionWithFullSwipe = YES;
    return config;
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
    // Every action below is 3DS-specific (title ID, save archive,
    // MODs, cheats, cover art). Other systems get no menu instead of
    // dead-end actions that can only fail.
    if (![MKSystemRegistry systemForFileURL:url].is3DS) return nil;
    __weak MKLibraryViewController *weakSelf = self;
    return [UIContextMenuConfiguration
        configurationWithIdentifier:nil
                    previewProvider:nil
                     actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
        BOOL favorite = [weakSelf isFavoriteURL:url];
        UIAction *toggleFavorite = [UIAction
            actionWithTitle:NSLocalizedString(
                favorite ? @"library.favorite.remove"
                         : @"library.favorite.add", nil)
                      image:[UIImage systemImageNamed:
                                 favorite ? @"star.slash" : @"star"]
                 identifier:nil
                    handler:^(__kindof UIAction *action) {
                        [weakSelf toggleFavoriteForURL:url];
                    }];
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
        UIAction *addons = [UIAction
            actionWithTitle:NSLocalizedString(@"addons.title", nil)
                      image:[UIImage systemImageNamed:@"wand.and.stars"]
                 identifier:nil
                    handler:^(__kindof UIAction *action) {
                        MKGameAddonsViewController *vc =
                            [[MKGameAddonsViewController alloc]
                                initWithGameURL:url];
                        [weakSelf.navigationController
                            pushViewController:vc animated:YES];
                    }];
        UIAction *importMod = [UIAction
            actionWithTitle:NSLocalizedString(@"mod.import", nil)
                      image:[UIImage systemImageNamed:@"wrench.and.screwdriver"]
                 identifier:nil
                    handler:^(__kindof UIAction *action) {
                        [weakSelf.addonsImportHelper
                            importModForTitleID:
                                [MKCoreSession titleIDForGameURL:url]
                             fromViewController:weakSelf
                                    busyHandler:[weakSelf importBusyHandler]
                                     completion:nil];
                    }];
        UIAction *importCheats = [UIAction
            actionWithTitle:NSLocalizedString(@"library.importCheats", nil)
                      image:[UIImage systemImageNamed:@"list.bullet.rectangle"]
                 identifier:nil
                    handler:^(__kindof UIAction *action) {
                        [weakSelf.addonsImportHelper
                            importCheatsForTitleID:
                                [MKCoreSession titleIDForGameURL:url]
                                fromViewController:weakSelf
                                       busyHandler:[weakSelf importBusyHandler]
                                        completion:nil];
                    }];
        UIAction *setCover = [UIAction
            actionWithTitle:NSLocalizedString(@"library.setCover", nil)
                      image:[UIImage systemImageNamed:@"photo"]
                 identifier:nil
                    handler:^(__kindof UIAction *action) {
                        [weakSelf pickCoverForGameURL:url];
                    }];
        NSMutableArray<UIMenuElement *> *children =
            [NSMutableArray arrayWithArray:@[toggleFavorite, info, addons,
                                              exportSave, importSave,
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

- (NSString *)peekTitleForGameURL:(NSURL *)url {
    @synchronized (self.titleCache) { return self.titleCache[url.path]; }
}

- (NSString *)peekPublisherForGameURL:(NSURL *)url {
    @synchronized (self.publisherCache) {
        return self.publisherCache[url.path];
    }
}

/// Parse titles/publishers for every game once, off the main
/// thread, visible games first. Cells and search only peek at the
/// cache, so neither scrolling nor typing ever waits on parsing a
/// (possibly encrypted) game file; rows update in place as their
/// title arrives, and a finished pass re-runs an active search /
/// name sort so results use the real titles.
- (void)warmTitleCache {
    if (self.warmingTitles) return;
    NSString *suffix = MKLibrary.sharedLibrary.hasAESKeys ? @"|k" : @"|n";
    NSMutableArray<NSURL *> *pending = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSArray<NSURL *> *visible = self.games ?: @[];
    NSArray<NSURL *> *all = self.allGames ?: @[];
    for (NSArray<NSURL *> *list in @[visible, all]) {
        for (NSURL *url in list) {
            NSString *key = [url.path stringByAppendingString:suffix];
            if ([seen containsObject:key] ||
                [self.warmedPaths containsObject:key])
                continue;
            [seen addObject:key];
            [pending addObject:url];
        }
    }
    if (pending.count == 0) return;
    self.warmingTitles = YES;
    __weak MKLibraryViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        BOOL foundAny = NO;
        for (NSURL *url in pending) {
            MKLibraryViewController *self_ = weakSelf;
            if (!self_) return;
            BOOL hadTitle = [self_ peekTitleForGameURL:url] != nil;
            NSString *title = [self_ cachedTitleForGameURL:url];
            NSString *publisher = [self_ cachedPublisherForGameURL:url];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self_.warmedPaths addObject:
                    [url.path stringByAppendingString:suffix]];
            });
            if ((title && !hadTitle) || publisher) {
                foundAny = YES;
                dispatch_async(dispatch_get_main_queue(), ^{
                    NSUInteger row = [self_.games indexOfObject:url];
                    if (row == NSNotFound) return;
                    NSIndexPath *path =
                        [NSIndexPath indexPathForRow:(NSInteger)row
                                           inSection:0];
                    if ([self_.tableView cellForRowAtIndexPath:path])
                        [self_.tableView
                            reloadRowsAtIndexPaths:@[path]
                                  withRowAnimation:
                                      UITableViewRowAnimationNone];
                });
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            MKLibraryViewController *self_ = weakSelf;
            if (!self_) return;
            self_.warmingTitles = NO;
            if (foundAny && (self_.searchText.length ||
                             self_.sortMode == MKLibrarySortName))
                [self_ reload];
            else
                [self_ warmTitleCache];
        });
    });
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
    NSNumber *playedStamp = self.lastPlayed[[self libraryKeyForURL:url]];
    if (playedStamp) {
        NSDateFormatter *formatter = [NSDateFormatter new];
        formatter.dateStyle = NSDateFormatterMediumStyle;
        formatter.timeStyle = NSDateFormatterShortStyle;
        [body appendFormat:@"\n%@",
            [NSString stringWithFormat:
                NSLocalizedString(@"library.lastPlayed", nil),
                [formatter stringFromDate:
                    [NSDate dateWithTimeIntervalSince1970:
                                playedStamp.doubleValue]]]];
    }
    // Peace of mind: importing a save keeps a timestamped backup
    // under Core/save-backups/<titleID>-<date>; say how many exist.
    if (tid) {
        NSURL *backups = [MKLibrary.sharedLibrary.coreUserDirectory
            URLByAppendingPathComponent:@"save-backups" isDirectory:YES];
        NSString *prefix = [[NSString stringWithFormat:@"%016llx-",
                             (unsigned long long)tid] lowercaseString];
        NSInteger backupCount = 0;
        for (NSString *name in [NSFileManager.defaultManager
                 contentsOfDirectoryAtPath:backups.path error:nil] ?: @[])
            if ([name.lowercaseString hasPrefix:prefix]) backupCount++;
        if (backupCount > 0)
            [body appendFormat:@"\n%@",
                [NSString stringWithFormat:
                    NSLocalizedString(@"library.saveBackups", nil),
                    (long)backupCount]];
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
