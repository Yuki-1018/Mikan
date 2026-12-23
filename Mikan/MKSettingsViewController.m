#import "MKSettingsViewController.h"
#import "MKLibrary.h"
#import "MKCloudSync.h"
#import "MKCore.h"
#import "MKPlayViewController.h"
#import "MKPrefs.h"
#import "MKButtonMappingViewController.h"
#import "MKExternalDisplay.h"
#import "MKSystem.h"
#import "MKSkin.h"
#import "MKSkinListViewController.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

/// Settings is a shallow hierarchy so the top level stays simple for
/// beginners: General / Library / Controls / per-system list / About.
/// Anything that only affects one system (all of the 3DS items: system
/// files, auto save, Room, online, rewind) lives on that system's page,
/// never duplicated at the top. Systems without user-facing options
/// show what core they run and that setup is automatic — no fake
/// toggles for options the app does not actually expose.
typedef NS_ENUM(NSInteger, MKSettingsPage) {
    MKSettingsPageTop,
    MKSettingsPageAppearance,
    MKSettingsPageCloud,
    MKSettingsPageSystem,
};

typedef NS_ENUM(NSInteger, MKSettingsSearchAction) {
    MKSettingsSearchAppearance,
    MKSettingsSearchOpenFiles,
    MKSettingsSearchCloud,
    MKSettingsSearchLayoutEditor,
    MKSettingsSearchTouchMapping,
    MKSettingsSearchControllerMapping,
    MKSettingsSearchKeyboardMapping,
    MKSettingsSearchSkins,
    MKSettingsSearchExternalDisplay,
    MKSettingsSearchLicenses,
    MKSettingsSearchSystemPage, // system identifier in the entry
    MKSettingsSearch3DSPage,    // keys / auto save / room / online / rewind
};

@interface MKSettingsViewController ()
    <UIDocumentPickerDelegate, UISearchResultsUpdating>
/// Top page only: flat search results over every settings entry,
/// so a setting is findable by name without knowing which section
/// or system page holds it. Entries are rebuilt from the same
/// localized titles the rows use, so they cannot drift from the UI.
@property (nonatomic, copy) NSString *searchText;
@property (nonatomic, copy) NSArray<NSDictionary *> *searchResults;
@property (nonatomic, assign) MKSettingsPage page;
/// Set only for MKSettingsPageSystem.
@property (nonatomic, strong) MKSystem *system;
@property (nonatomic, strong) NSTimer *roomStatusTimer;
@property (nonatomic, strong) id roomErrorObserver;
@property (nonatomic, strong) NSString *lastRoomStatusText;
@property (nonatomic, assign) MKRoomState lastRoomState;
@property (nonatomic, strong) id cloudStatusObserver;
@property (nonatomic, strong) id cloudSettingsObserver;
/// Cached at viewWillAppear so cell rendering never rescans NAND.
@property (nonatomic, strong) NSArray<NSNumber *> *installedTitles;
- (NSString *)roomStatusText;
- (void)refreshRoomSection;
- (void)refreshRoomSectionIfChanged;
@end

@implementation MKSettingsViewController

- (instancetype)init {
    return [self initWithPage:MKSettingsPageTop system:nil];
}

- (instancetype)initWithPage:(MKSettingsPage)page system:(MKSystem *)system {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        _page = page;
        _system = system;
    }
    return self;
}

- (BOOL)is3DSPage {
    return self.page == MKSettingsPageSystem && self.system.is3DS;
}

/// Controller skins apply to libretro systems; 3DS and Wii U keep
/// their own play screens and layouts.
- (BOOL)systemSupportsSkins {
    return self.page == MKSettingsPageSystem &&
           self.system.backend == MKSystemBackendLibretro;
}

- (NSString *)importedSkinCountText {
    NSUInteger count = MKSkinStore.allSkins.count;
    return count ? [NSString stringWithFormat:
                       NSLocalizedString(@"skins.count", nil),
                       (unsigned long)count]
                 : nil;
}

/// Plain core name for the per-system list/info rows (from
/// THIRD_PARTY_NOTICES / README), never the framework identifier.
- (NSString *)coreDisplayNameForSystem:(MKSystem *)system {
    if (system.is3DS) return @"Azahar";
    NSDictionary<NSString *, NSString *> *names = @{
        @"mgba": @"mGBA", @"mesen": @"Mesen", @"bsnes": @"bsnes",
        @"melonds": @"melonDS", @"mupen64": @"Mupen64Plus-Next",
        @"swanstation": @"SwanStation", @"ppsspp": @"PPSSPP",
        @"dolphin": @"Dolphin", @"melocafe": @"MeloCafe",
        @"armsx2": @"ARMSX2",
    };
    return names[system.coreFrameworkName] ?: system.coreFrameworkName ?: @"";
}

- (void)pushPage:(MKSettingsPage)page system:(MKSystem *)system {
    MKSettingsViewController *vc =
        [[MKSettingsViewController alloc] initWithPage:page system:system];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    switch (self.page) {
    case MKSettingsPageAppearance:
        self.title = NSLocalizedString(@"settings.appearance.row", nil);
        break;
    case MKSettingsPageCloud:
        self.title = NSLocalizedString(@"settings.cloud", nil);
        break;
    case MKSettingsPageSystem:
        self.title = self.system.displayName;
        break;
    default:
        self.title = NSLocalizedString(@"tab.settings", nil);
        break;
    }
    self.navigationController.navigationBar.prefersLargeTitles = YES;
    self.navigationItem.largeTitleDisplayMode =
        self.page == MKSettingsPageTop
            ? UINavigationItemLargeTitleDisplayModeAlways
            : UINavigationItemLargeTitleDisplayModeNever;
    if (self.page == MKSettingsPageTop) {
        UISearchController *search = [[UISearchController alloc]
            initWithSearchResultsController:nil];
        search.searchResultsUpdater = self;
        search.obscuresBackgroundDuringPresentation = NO;
        search.searchBar.placeholder =
            NSLocalizedString(@"settings.search", nil);
        self.navigationItem.searchController = search;
    }
}

- (BOOL)isSearching {
    return self.page == MKSettingsPageTop && self.searchText.length > 0;
}

- (void)updateSearchResultsForSearchController:
    (UISearchController *)searchController {
    self.searchText = searchController.searchBar.text;
    self.searchResults = [self buildSearchResults];
    [self.tableView reloadData];
}

/// One entry per reachable setting. Destructive actions (reset
/// layout / system files) are deliberately not search results:
/// finding them should still go through their section, where the
/// surrounding context and confirmation live.
- (NSArray<NSDictionary *> *)buildSearchResults {
    if (!self.isSearching) return @[];
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    void (^add)(NSString *, NSString *, NSString *,
                MKSettingsSearchAction, NSString *) =
        ^(NSString *title, NSString *detail, NSString *keywords,
          MKSettingsSearchAction action, NSString *systemID) {
            [entries addObject:@{
                @"title": title ?: @"", @"detail": detail ?: @"",
                @"keywords": keywords ?: @"",
                @"action": @(action),
                @"system": systemID ?: @"",
            }];
        };
    NSString *general = NSLocalizedString(@"settings.general", nil);
    NSString *appearance =
        NSLocalizedString(@"settings.appearance.row", nil);
    NSString *library = NSLocalizedString(@"tab.library", nil);
    NSString *controls = NSLocalizedString(@"settings.controls", nil);
    NSString *systems = NSLocalizedString(@"settings.systems", nil);
    NSString *about = NSLocalizedString(@"settings.about", nil);
    add(appearance, general, @"appearance theme color",
        MKSettingsSearchAppearance, nil);
    add(NSLocalizedString(@"settings.accent", nil), appearance,
        @"accent color orange theme", MKSettingsSearchAppearance, nil);
    add(NSLocalizedString(@"settings.controllerOpacity", nil), appearance,
        @"opacity transparency controller",
        MKSettingsSearchAppearance, nil);
    add(NSLocalizedString(@"settings.controllerSize", nil), appearance,
        @"size scale controller buttons", MKSettingsSearchAppearance, nil);
    add(NSLocalizedString(@"settings.openInFiles", nil), library,
        @"files documents folder games", MKSettingsSearchOpenFiles, nil);
    add(NSLocalizedString(@"settings.cloud", nil), library,
        @"icloud sync backup", MKSettingsSearchCloud, nil);
    add(NSLocalizedString(@"play.editLayout", nil), controls,
        @"layout position drag controller",
        MKSettingsSearchLayoutEditor, nil);
    add(NSLocalizedString(@"mapping.touch.title", nil), controls,
        @"touch button mapping remap", MKSettingsSearchTouchMapping, nil);
    add(NSLocalizedString(@"mapping.controller.title", nil), controls,
        @"gamepad controller button mapping remap",
        MKSettingsSearchControllerMapping, nil);
    add(NSLocalizedString(@"mapping.keyboard.title", nil), controls,
        @"keyboard key mapping remap", MKSettingsSearchKeyboardMapping, nil);
    add(NSLocalizedString(@"skins.title", nil), controls,
        @"skin controller overlay deltaskin manicskin retroarch",
        MKSettingsSearchSkins, nil);
    add(NSLocalizedString(@"external.title", nil),
        [NSString stringWithFormat:@"%@ · %@", controls,
            NSLocalizedString(
                MKPrefs.externalDisplayMode ==
                        MKExternalDisplayModeBothScreens
                    ? @"external.bothScreens" : @"external.topScreen",
                nil)],
        @"external display hdmi airplay tv",
        MKSettingsSearchExternalDisplay, nil);
    for (MKSystem *system in MKSystemRegistry.allSystems)
        add(system.displayName,
            [NSString stringWithFormat:@"%@ · %@", systems,
                [self coreDisplayNameForSystem:system]],
            [self coreDisplayNameForSystem:system],
            MKSettingsSearchSystemPage, system.identifier);
    NSString *ds = @"Nintendo 3DS";
    add(@"aes_keys.txt", ds, @"aes keys encrypted system files",
        MKSettingsSearch3DSPage, nil);
    add(NSLocalizedString(@"settings.autoSave", nil), ds,
        @"auto save state", MKSettingsSearch3DSPage, nil);
    add(NSLocalizedString(@"settings.room", nil), ds,
        @"room local multiplayer wifi host join",
        MKSettingsSearch3DSPage, nil);
    add(NSLocalizedString(@"settings.online", nil), ds,
        @"online pretendo nimbus artic system files",
        MKSettingsSearch3DSPage, nil);
    add(NSLocalizedString(@"settings.rewind", nil), ds,
        @"rewind snapshot", MKSettingsSearch3DSPage, nil);
    add(NSLocalizedString(@"settings.licenses", nil), about,
        @"license open source gpl", MKSettingsSearchLicenses, nil);

    NSStringCompareOptions options =
        NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch;
    NSMutableArray<NSDictionary *> *matches = [NSMutableArray array];
    for (NSDictionary *entry in entries) {
        NSString *haystack = [NSString stringWithFormat:@"%@ %@ %@",
            entry[@"title"], entry[@"detail"], entry[@"keywords"]];
        if ([haystack rangeOfString:self.searchText
                            options:options].location != NSNotFound)
            [matches addObject:entry];
    }
    return matches;
}

- (void)openInFiles {
    // Open this app's Documents folder in the Files app.
    NSURL *docs = MKLibrary.sharedLibrary.documentsDirectory;
    NSString *path = [docs.path stringByAddingPercentEncodingWithAllowedCharacters:
        NSCharacterSet.URLPathAllowedCharacterSet];
    NSURL *url = [NSURL URLWithString:[@"shareddocuments://" stringByAppendingString:path]];
    [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
}

- (void)toggleExternalDisplayMode {
    [MKPrefs setExternalDisplayMode:
        MKPrefs.externalDisplayMode == MKExternalDisplayModeBothScreens
            ? MKExternalDisplayModeTopScreen
            : MKExternalDisplayModeBothScreens];
    [MKExternalDisplay.sharedDisplay refresh];
}

- (void)pushLicenses {
    UIViewController *vc = [UIViewController new];
    vc.title = NSLocalizedString(@"settings.licenses", nil);
    vc.view.backgroundColor = UIColor.systemBackgroundColor;
    UITextView *text = [[UITextView alloc] initWithFrame:vc.view.bounds];
    text.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    text.editable = NO;
    text.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    NSMutableString *combined = [NSMutableString string];
    for (NSArray<NSString *> *resource in @[
             @[@"THIRD_PARTY_NOTICES", @"md"],
             @[@"LICENSE", @""],
             @[@"ThirdPartyLicenses", @"txt"]]) {
        NSURL *url = [NSBundle.mainBundle
            URLForResource:resource[0]
             withExtension:resource[1].length ? resource[1] : nil];
        NSString *contents = url
            ? [NSString stringWithContentsOfURL:url
                                       encoding:NSUTF8StringEncoding
                                          error:nil]
            : nil;
        if (contents.length) {
            if (combined.length)
                [combined appendString:@"\n\n========================================\n\n"];
            [combined appendString:contents];
        }
    }
    text.text = combined.length ? combined : @"GPLv3+";
    [vc.view addSubview:text];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.is3DSPage)
        self.installedTitles = MKCoreSession.systemTitlesInstalled;
    [self.tableView reloadData];
    if (!self.is3DSPage && self.page != MKSettingsPageTop &&
        self.page != MKSettingsPageCloud)
        return;
    // Room state changes asynchronously (join success/failure, members);
    // refresh the status row while visible and surface join errors.
    __weak MKSettingsViewController *weakSelf = self;
    self.roomErrorObserver = [NSNotificationCenter.defaultCenter
        addObserverForName:@"MKRoomErrorNotification"
                    object:nil
                     queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *note) {
                    [weakSelf refreshRoomSection];
                    if (weakSelf.view.window)
                        [weakSelf showAlertWithTitle:NSLocalizedString(@"settings.room", nil)
                                             message:note.userInfo[@"message"]];
                }];
    // iCloud status changes asynchronously; refresh its section.
    self.cloudStatusObserver = [NSNotificationCenter.defaultCenter
        addObserverForName:MKCloudSyncStatusDidChangeNotification
                    object:nil
                     queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *note) {
                    if (weakSelf.view.window &&
                        weakSelf.page != MKSettingsPageSystem) {
                        if (weakSelf.isSearching)
                            [weakSelf.tableView reloadData];
                        else
                            [weakSelf.tableView
                                reloadSections:[NSIndexSet indexSetWithIndex:
                                    weakSelf.page == MKSettingsPageCloud ? 0 : 1]
                              withRowAnimation:UITableViewRowAnimationNone];
                    }
                }];
    self.cloudSettingsObserver = [NSNotificationCenter.defaultCenter
        addObserverForName:MKCloudSyncSettingsDidChangeNotification
                    object:nil
                     queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *note) {
                    if (weakSelf.view.window)
                        [weakSelf.tableView reloadData];
                }];
    if (!self.is3DSPage) return;
    self.lastRoomStatusText = [self roomStatusText];
    self.lastRoomState = MKCoreSession.sharedSession.roomState;
    // Refresh only the room section, and only when something actually
    // changed. Reloading the whole table every 2s recreated every
    // cell; combined with reused cells keeping a disabled (dark)
    // textLabel from the room rows, unrelated labels flickered
    // white/dark.
    self.roomStatusTimer =
        [NSTimer scheduledTimerWithTimeInterval:2.0
                                        repeats:YES
                                          block:^(__unused NSTimer *timer) {
                                              [weakSelf refreshRoomSectionIfChanged];
                                          }];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.roomStatusTimer invalidate];
    self.roomStatusTimer = nil;
    if (self.roomErrorObserver)
        [NSNotificationCenter.defaultCenter removeObserver:self.roomErrorObserver];
    self.roomErrorObserver = nil;
    if (self.cloudStatusObserver)
        [NSNotificationCenter.defaultCenter removeObserver:self.cloudStatusObserver];
    self.cloudStatusObserver = nil;
    if (self.cloudSettingsObserver)
        [NSNotificationCenter.defaultCenter removeObserver:self.cloudSettingsObserver];
    self.cloudSettingsObserver = nil;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    if (self.isSearching) return 1;
    switch (self.page) {
    case MKSettingsPageTop: return 5;
    case MKSettingsPageSystem:
        // 3DS: files/auto-save/room/online/rewind. Other systems:
        // info, online, per-system mapping, plus skins on libretro.
        return self.is3DSPage ? 5 : self.systemSupportsSkins ? 4 : 3;
    default: return 1; // appearance, cloud
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (self.isSearching)
        return MAX(1, (NSInteger)self.searchResults.count);
    switch (self.page) {
    case MKSettingsPageAppearance:
        return 3; // accent, controller opacity, controller size
    case MKSettingsPageCloud:
        return 3; // toggle, status, sync now
    case MKSettingsPageSystem:
        if (!self.is3DSPage) {
            // 0 info (core, file types), 1 online (per-system rows),
            // 2 mapping (touch/controller/keyboard), 3 skins (libretro)
            if (section == 0) return 2;
            if (section == 1) return (NSInteger)self.onlineRowKinds.count;
            if (section == 2) return 3;
            return self.systemSupportsSkins ? 1 : 0;
        }
        // 0 system files, 1 auto save, 2 room, 3 online, 4 rewind
        if (section < 0 || section > 4) return 0;
        return [@[@1, @1, @6, @9, @3][(NSUInteger)section] integerValue];
    default:
        // 0 general, 1 library, 2 controls, 3 systems, 4 about
        if (section == 3)
            return (NSInteger)MKSystemRegistry.allSystems.count;
        if (section < 0 || section > 4) return 0;
        return [@[@1, @2, @7, @0, @2][(NSUInteger)section] integerValue];
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (self.isSearching) return nil;
    switch (self.page) {
    case MKSettingsPageAppearance:
        return NSLocalizedString(@"settings.appearance", nil);
    case MKSettingsPageCloud:
        return NSLocalizedString(@"settings.cloud", nil);
    case MKSettingsPageSystem:
        if (!self.is3DSPage) {
            switch (section) {
            case 1: return NSLocalizedString(@"online.section", nil);
            case 2: return NSLocalizedString(@"settings.controls", nil);
            case 3: return NSLocalizedString(@"skins.title", nil);
            default: return nil;
            }
        }
        return @[NSLocalizedString(@"settings.systemFiles", nil),
                 NSLocalizedString(@"settings.autoSave", nil),
                 NSLocalizedString(@"settings.room", nil),
                 NSLocalizedString(@"settings.online", nil),
                 NSLocalizedString(@"settings.rewind", nil)][(NSUInteger)section];
    default:
        return @[NSLocalizedString(@"settings.general", nil),
                 NSLocalizedString(@"tab.library", nil),
                 NSLocalizedString(@"settings.controls", nil),
                 NSLocalizedString(@"settings.systems", nil),
                 NSLocalizedString(@"settings.about", nil)][(NSUInteger)section];
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (self.isSearching) return nil;
    switch (self.page) {
    case MKSettingsPageAppearance:
        return NSLocalizedString(@"settings.appearance.footer", nil);
    case MKSettingsPageCloud:
        return NSLocalizedString(@"settings.cloud.footer", nil);
    case MKSettingsPageSystem:
        if (!self.is3DSPage) {
            if (section == 1)
                return NSLocalizedString(@"online.footer", nil);
            if (section == 2)
                return NSLocalizedString(@"settings.controls.footer", nil);
            if (section == 3)
                return NSLocalizedString(@"skins.footer", nil);
            NSString *footer =
                NSLocalizedString(@"settings.system.autoFooter", nil);
            if (self.system.experimental)
                footer = [NSString stringWithFormat:@"%@\n%@",
                    NSLocalizedString(@"retro.experimental", nil), footer];
            return footer;
        }
        return @[NSLocalizedString(@"settings.keys.footer", nil),
                 NSLocalizedString(@"settings.autoSave.footer", nil),
                 NSLocalizedString(@"settings.room.footer", nil),
                 NSLocalizedString(@"settings.online.footer", nil),
                 NSLocalizedString(@"settings.rewind.footer", nil)][(NSUInteger)section];
    default:
        if (section == 2)
            return NSLocalizedString(@"settings.controls.footer", nil);
        if (section == 3)
            return NSLocalizedString(@"settings.systems.footer", nil);
        return nil;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.page == MKSettingsPageAppearance && indexPath.row > 0)
        return [self sliderCellForRow:indexPath.row];
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1
                                      reuseIdentifier:@"cell"];
    }
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    // Reused cells may carry a disabled (dark) label from the room
    // rows; always reset so unrelated rows never inherit it.
    cell.textLabel.enabled = YES;
    cell.textLabel.numberOfLines = 1;
    cell.detailTextLabel.enabled = YES;
    cell.textLabel.textColor = UIColor.labelColor;
    cell.textLabel.numberOfLines = 1;
    cell.imageView.image = nil;
    NSInteger section = indexPath.section, row = indexPath.row;

    if (self.isSearching) {
        if (self.searchResults.count == 0) {
            cell.textLabel.text =
                NSLocalizedString(@"settings.search.noResults", nil);
            cell.textLabel.numberOfLines = 0;
            cell.textLabel.textColor = UIColor.secondaryLabelColor;
            cell.detailTextLabel.text = nil;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            return cell;
        }
        NSDictionary *entry = self.searchResults[(NSUInteger)row];
        cell.textLabel.text = entry[@"title"];
        cell.detailTextLabel.text = entry[@"detail"];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }

    if (self.page == MKSettingsPageAppearance) {
        cell.textLabel.text = NSLocalizedString(@"settings.accent", nil);
        cell.detailTextLabel.text = NSLocalizedString(
            MKPrefs.accentNameKeys[(NSUInteger)MKPrefs.accentIndex], nil);
        cell.imageView.image = [UIImage systemImageNamed:@"circle.fill"];
        cell.imageView.tintColor = MKPrefs.accentColor;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (self.page == MKSettingsPageCloud) {
        [self configureCloudCell:cell row:row];
    } else if (self.page == MKSettingsPageSystem && !self.is3DSPage &&
               section == 1) {
        [self configureSystemOnlineCell:cell row:row];
    } else if (self.page == MKSettingsPageSystem && !self.is3DSPage &&
               section == 2) {
        // Per-system touch/controller/keyboard mapping.
        cell.textLabel.text = NSLocalizedString(
            row == 0 ? @"mapping.touch.title"
            : row == 1 ? @"mapping.controller.title"
                     : @"mapping.keyboard.title", nil);
        cell.detailTextLabel.text = nil;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (self.page == MKSettingsPageSystem && !self.is3DSPage &&
               section == 3) {
        cell.textLabel.text = NSLocalizedString(@"skins.title", nil);
        MKSkin *selected =
            [MKSkinStore selectedSkinForSystem:self.system.identifier];
        NSString *selection =
            [MKSkinStore selectionForSystem:self.system.identifier];
        cell.detailTextLabel.text = selected ? selected.name
            : [selection isEqualToString:@"__background__"]
                ? NSLocalizedString(@"skins.background", nil)
                : NSLocalizedString(@"skins.default", nil);
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (self.page == MKSettingsPageSystem && !self.is3DSPage) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        if (row == 0) {
            cell.textLabel.text =
                NSLocalizedString(@"settings.system.core", nil);
            cell.detailTextLabel.text =
                [self coreDisplayNameForSystem:self.system];
        } else {
            cell.textLabel.text =
                NSLocalizedString(@"settings.system.fileTypes", nil);
            NSArray<NSString *> *exts = [self.system.extensions.allObjects
                sortedArrayUsingSelector:@selector(compare:)];
            NSMutableArray<NSString *> *dotted = [NSMutableArray array];
            for (NSString *ext in exts)
                [dotted addObject:[@"." stringByAppendingString:ext]];
            cell.detailTextLabel.text =
                [dotted componentsJoinedByString:@", "];
        }
    } else if (self.is3DSPage) {
        if (section == 0) {
            cell.textLabel.text = @"aes_keys.txt";
            cell.detailTextLabel.text = MKLibrary.sharedLibrary.hasImportedAESKeys
                ? NSLocalizedString(@"settings.keys.imported", nil)
                : MKLibrary.sharedLibrary.hasAESKeys
                      ? NSLocalizedString(@"settings.keys.manual", nil)
                      : NSLocalizedString(@"settings.keys.notImported", nil);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if (section == 1) {
            cell.textLabel.text = NSLocalizedString(@"settings.autoSave", nil);
            cell.detailTextLabel.text = nil;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            UISwitch *toggle = [UISwitch new];
            toggle.accessibilityLabel = cell.textLabel.text;
            NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
            toggle.on = [defaults objectForKey:@"MKAutoStateSave"]
                            ? [defaults boolForKey:@"MKAutoStateSave"] : YES;
            [toggle addTarget:self action:@selector(autoSaveToggled:)
             forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = toggle;
        } else if (section == 2) {
            [self configureRoomCell:cell row:row];
        } else if (section == 3) {
            [self configureOnlineCell:cell row:row];
        } else {
            [self configureRewindCell:cell row:row];
        }
    } else if (section == 0) { // General
        cell.textLabel.text =
            NSLocalizedString(@"settings.appearance.row", nil);
        cell.detailTextLabel.text = NSLocalizedString(
            MKPrefs.accentNameKeys[(NSUInteger)MKPrefs.accentIndex], nil);
        cell.imageView.image = [UIImage systemImageNamed:@"circle.fill"];
        cell.imageView.tintColor = MKPrefs.accentColor;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (section == 1) { // Library
        if (row == 0) {
            cell.textLabel.text = NSLocalizedString(@"settings.openInFiles", nil);
            cell.detailTextLabel.text = nil;
        } else {
            cell.textLabel.text = NSLocalizedString(@"settings.cloud", nil);
            cell.detailTextLabel.text = [self cloudStatusText];
        }
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (section == 2) { // Controls
        NSArray<NSString *> *titles = @[
            NSLocalizedString(@"play.editLayout", nil),
            NSLocalizedString(@"mapping.touch.title", nil),
            NSLocalizedString(@"mapping.controller.title", nil),
            NSLocalizedString(@"mapping.keyboard.title", nil),
            NSLocalizedString(@"external.title", nil),
            NSLocalizedString(@"skins.title", nil),
            NSLocalizedString(@"layout.resetAll", nil)];
        cell.textLabel.text = titles[(NSUInteger)row];
        cell.detailTextLabel.text = row == 4
            ? NSLocalizedString(
                  MKPrefs.externalDisplayMode ==
                          MKExternalDisplayModeBothScreens
                      ? @"external.bothScreens"
                      : @"external.topScreen",
                  nil)
            : row == 5 ? [self importedSkinCountText] : nil;
        if (row == 6) {
            cell.textLabel.textColor = MKPrefs.hasCustomControlLayout
                ? UIColor.systemRedColor : UIColor.secondaryLabelColor;
        } else {
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    } else if (section == 3) { // Per-system list
        MKSystem *system = MKSystemRegistry.allSystems[(NSUInteger)row];
        cell.textLabel.text = system.displayName;
        cell.detailTextLabel.text = [self coreDisplayNameForSystem:system];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (row == 1) { // About
        cell.textLabel.text = NSLocalizedString(@"settings.licenses", nil);
        cell.detailTextLabel.text = nil;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else {
        cell.textLabel.text = NSLocalizedString(@"settings.version", nil);
        cell.detailTextLabel.text = @"GPLv3+";
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    return cell;
}

// MARK: Appearance & controller customization (all free)

- (UITableViewCell *)sliderCellForRow:(NSInteger)row {
    // row 1 = controller opacity, row 2 = controller size.
    UITableViewCell *cell =
        [self.tableView dequeueReusableCellWithIdentifier:@"sliderCell"];
    UILabel *title = nil, *value = nil;
    UISlider *slider = nil;
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:@"sliderCell"];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        title = [UILabel new];
        title.tag = 11;
        title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        title.adjustsFontForContentSizeCategory = YES;
        value = [UILabel new];
        value.tag = 12;
        value.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        value.textColor = UIColor.secondaryLabelColor;
        value.textAlignment = NSTextAlignmentRight;
        slider = [UISlider new];
        slider.tag = 13;
        for (UIView *view in @[title, value, slider]) {
            view.translatesAutoresizingMaskIntoConstraints = NO;
            [cell.contentView addSubview:view];
        }
        UILayoutGuide *margins = cell.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [title.topAnchor constraintEqualToAnchor:margins.topAnchor],
            [title.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
            [value.topAnchor constraintEqualToAnchor:margins.topAnchor],
            [value.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
            [value.leadingAnchor constraintGreaterThanOrEqualToAnchor:title.trailingAnchor
                                                              constant:8],
            [slider.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:4],
            [slider.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
            [slider.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
            [slider.bottomAnchor constraintEqualToAnchor:margins.bottomAnchor],
        ]];
    } else {
        title = [cell.contentView viewWithTag:11];
        value = [cell.contentView viewWithTag:12];
        slider = [cell.contentView viewWithTag:13];
    }
    BOOL opacity = row == 1;
    title.text = NSLocalizedString(opacity ? @"settings.controllerOpacity"
                                           : @"settings.controllerSize", nil);
    slider.minimumValue = opacity ? 0.3f : 0.8f;
    slider.maximumValue = opacity ? 1.0f : 1.2f;
    slider.value = (float)(opacity ? MKPrefs.controllerOpacity
                                   : MKPrefs.controllerScale);
    slider.accessibilityIdentifier = opacity ? @"opacity" : @"size";
    value.text = [NSString stringWithFormat:@"%ld%%",
                  (long)lround(slider.value * 100)];
    [slider removeTarget:self action:NULL
        forControlEvents:UIControlEventValueChanged];
    [slider addTarget:self action:@selector(appearanceSliderChanged:)
     forControlEvents:UIControlEventValueChanged];
    slider.accessibilityLabel = title.text;
    slider.accessibilityValue = value.text;
    return cell;
}

- (void)appearanceSliderChanged:(UISlider *)slider {
    if ([slider.accessibilityIdentifier isEqualToString:@"opacity"])
        [MKPrefs setControllerOpacity:slider.value];
    else
        [MKPrefs setControllerScale:slider.value];
    UIView *ancestor = slider.superview;
    while (ancestor && ![ancestor isKindOfClass:UITableViewCell.class])
        ancestor = ancestor.superview;
    UITableViewCell *cell = (UITableViewCell *)ancestor;
    UILabel *value = [cell.contentView viewWithTag:12];
    value.text = [NSString stringWithFormat:@"%ld%%",
                  (long)lround(slider.value * 100)];
    slider.accessibilityValue = value.text;
}

- (void)accentRowSelected {
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:NSLocalizedString(@"settings.accent", nil)
                         message:nil
                  preferredStyle:UIAlertControllerStyleActionSheet];
    __weak MKSettingsViewController *weakSelf = self;
    NSArray<NSString *> *keys = MKPrefs.accentNameKeys;
    for (NSUInteger i = 0; i < keys.count; i++) {
        NSString *title = [NSString stringWithFormat:@"%@%@",
            (NSInteger)i == MKPrefs.accentIndex ? @"✓ " : @"　",
            NSLocalizedString(keys[i], nil)];
        [sheet addAction:[UIAlertAction
            actionWithTitle:title
                      style:UIAlertActionStyleDefault
                    handler:^(__unused UIAlertAction *a) {
                        [MKPrefs setAccentIndex:(NSInteger)i];
                        [weakSelf.tableView
                            reloadRowsAtIndexPaths:@[[NSIndexPath
                                indexPathForRow:0 inSection:0]]
                                  withRowAnimation:UITableViewRowAnimationNone];
                    }]];
    }
    [sheet addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                  style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect =
        CGRectMake(CGRectGetMidX(self.view.bounds),
                   CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)autoSaveToggled:(UISwitch *)toggle {
    [NSUserDefaults.standardUserDefaults setBool:toggle.on forKey:@"MKAutoStateSave"];
}

// MARK: iCloud sync

- (NSString *)cloudStatusText {
    MKCloudSync *sync = MKCloudSync.sharedSync;
    switch (sync.status) {
    case MKCloudSyncStatusUnavailable:
        return NSLocalizedString(@"settings.cloud.status.unavailable", nil);
    case MKCloudSyncStatusSyncing:
        return NSLocalizedString(@"settings.cloud.status.syncing", nil);
    case MKCloudSyncStatusWaiting:
        return NSLocalizedString(@"settings.cloud.status.waiting", nil);
    case MKCloudSyncStatusError:
        return [NSString stringWithFormat:
                    NSLocalizedString(@"settings.cloud.status.error", nil),
                    sync.lastErrorMessage ?: @""];
    case MKCloudSyncStatusIdle:
        if (!sync.lastSyncDate)
            return NSLocalizedString(@"settings.cloud.status.never", nil);
        return [NSString stringWithFormat:
                    NSLocalizedString(@"settings.cloud.status.idle", nil),
                    [NSDateFormatter localizedStringFromDate:sync.lastSyncDate
                                                   dateStyle:NSDateFormatterMediumStyle
                                                   timeStyle:NSDateFormatterShortStyle]];
    default:
        return NSLocalizedString(@"settings.cloud.status.off", nil);
    }
}

- (void)configureCloudCell:(UITableViewCell *)cell row:(NSInteger)row {
    MKCloudSync *sync = MKCloudSync.sharedSync;
    if (row == 0) {
        cell.textLabel.text = NSLocalizedString(@"settings.cloud", nil);
        cell.detailTextLabel.text = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *toggle = [UISwitch new];
        toggle.accessibilityLabel = cell.textLabel.text;
        toggle.on = sync.enabled;
        [toggle addTarget:self action:@selector(cloudSyncToggled:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
    } else if (row == 1) {
        cell.textLabel.text =
            NSLocalizedString(@"settings.cloud.status", nil);
        cell.detailTextLabel.text = [self cloudStatusText];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        BOOL canSync = sync.enabled &&
                       sync.status != MKCloudSyncStatusSyncing;
        cell.textLabel.text =
            NSLocalizedString(@"settings.cloud.syncNow", nil);
        cell.detailTextLabel.text = nil;
        cell.textLabel.enabled = canSync;
        cell.selectionStyle = canSync
            ? UITableViewCellSelectionStyleDefault
            : UITableViewCellSelectionStyleNone;
    }
}

- (void)cloudSyncToggled:(UISwitch *)toggle {
    [MKCloudSync.sharedSync setEnabled:toggle.on];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0]
                  withRowAnimation:UITableViewRowAnimationNone];
}

// MARK: Rewind

- (void)configureRewindCell:(UITableViewCell *)cell row:(NSInteger)row {
    if (row == 0) {
        cell.textLabel.text = NSLocalizedString(@"settings.rewind", nil);
        cell.detailTextLabel.text = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *toggle = [UISwitch new];
        toggle.accessibilityLabel = cell.textLabel.text;
        toggle.on = MKPrefs.rewindEnabled;
        [toggle addTarget:self action:@selector(rewindToggled:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        return;
    }
    BOOL interval = row == 1;
    cell.textLabel.text = NSLocalizedString(
        interval ? @"settings.rewind.interval" : @"settings.rewind.length",
        nil);
    cell.detailTextLabel.text = [NSString
        stringWithFormat:NSLocalizedString(@"settings.seconds", nil),
                         (long)(interval ? MKPrefs.rewindIntervalSeconds
                                         : MKPrefs.rewindLengthSeconds)];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
}

- (void)rewindToggled:(UISwitch *)toggle {
    [MKPrefs setRewindEnabled:toggle.on];
    if (!toggle.on) [MKCoreSession.sharedSession clearRewindBuffer];
}

- (void)rewindRowSelected:(NSInteger)row {
    BOOL interval = row == 1;
    NSArray<NSNumber *> *choices =
        interval ? @[ @1, @2, @5, @10 ] : @[ @15, @30, @60, @120 ];
    NSInteger current = interval ? MKPrefs.rewindIntervalSeconds
                                 : MKPrefs.rewindLengthSeconds;
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:NSLocalizedString(
                                     interval ? @"settings.rewind.interval"
                                              : @"settings.rewind.length",
                                     nil)
                         message:nil
                  preferredStyle:UIAlertControllerStyleActionSheet];
    __weak MKSettingsViewController *weakSelf = self;
    for (NSNumber *choice in choices) {
        NSString *title = [NSString
            stringWithFormat:@"%@%@",
                choice.integerValue == current ? @"✓ " : @"　",
                [NSString stringWithFormat:
                              NSLocalizedString(@"settings.seconds", nil),
                              (long)choice.integerValue]];
        [sheet addAction:[UIAlertAction
            actionWithTitle:title
                      style:UIAlertActionStyleDefault
                    handler:^(__unused UIAlertAction *a) {
                        if (interval)
                            [MKPrefs setRewindIntervalSeconds:choice.integerValue];
                        else
                            [MKPrefs setRewindLengthSeconds:choice.integerValue];
                        [weakSelf.tableView
                            reloadSections:[NSIndexSet indexSetWithIndex:4]
                          withRowAnimation:UITableViewRowAnimationNone];
                    }]];
    }
    [sheet addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                  style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect =
        CGRectMake(CGRectGetMidX(self.view.bounds),
                   CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSInteger section = indexPath.section, row = indexPath.row;

    if (self.isSearching) {
        if (row < 0 || row >= (NSInteger)self.searchResults.count) return;
        NSDictionary *entry = self.searchResults[(NSUInteger)row];
        switch ((MKSettingsSearchAction)[entry[@"action"] integerValue]) {
        case MKSettingsSearchAppearance:
            [self pushPage:MKSettingsPageAppearance system:nil];
            break;
        case MKSettingsSearchOpenFiles:
            [self openInFiles];
            break;
        case MKSettingsSearchCloud:
            [self pushPage:MKSettingsPageCloud system:nil];
            break;
        case MKSettingsSearchLayoutEditor: {
            MKPlayViewController *editor =
                [[MKPlayViewController alloc] initForLayoutEditing];
            [self presentViewController:editor animated:YES completion:nil];
            break;
        }
        case MKSettingsSearchTouchMapping: {
            MKButtonMappingViewController *mapping =
                [[MKButtonMappingViewController alloc]
                    initWithMode:MKButtonMappingModeTouch];
            [self.navigationController pushViewController:mapping
                                                 animated:YES];
            break;
        }
        case MKSettingsSearchControllerMapping: {
            MKButtonMappingViewController *mapping =
                [[MKButtonMappingViewController alloc]
                    initWithMode:MKButtonMappingModeController];
            [self.navigationController pushViewController:mapping
                                                 animated:YES];
            break;
        }
        case MKSettingsSearchKeyboardMapping: {
            MKButtonMappingViewController *mapping =
                [[MKButtonMappingViewController alloc]
                    initWithMode:MKButtonMappingModeKeyboard];
            [self.navigationController pushViewController:mapping
                                                 animated:YES];
            break;
        }
        case MKSettingsSearchSkins: {
            MKSkinSystemListViewController *list =
                [MKSkinSystemListViewController new];
            [self.navigationController pushViewController:list
                                                 animated:YES];
            break;
        }
        case MKSettingsSearchExternalDisplay:
            [self toggleExternalDisplayMode];
            // Refresh the row's detail so the toggle is visible.
            self.searchResults = [self buildSearchResults];
            [self.tableView reloadData];
            break;
        case MKSettingsSearchLicenses:
            [self pushLicenses];
            break;
        case MKSettingsSearchSystemPage:
            [self pushPage:MKSettingsPageSystem
                    system:[MKSystemRegistry
                               systemWithIdentifier:entry[@"system"]]];
            break;
        case MKSettingsSearch3DSPage:
            [self pushPage:MKSettingsPageSystem
                    system:[MKSystemRegistry systemWithIdentifier:@"3ds"]];
            break;
        }
        return;
    }

    if (self.page == MKSettingsPageAppearance) {
        if (row == 0) [self accentRowSelected];
        return;
    }
    if (self.page == MKSettingsPageCloud) {
        if (row == 2) [MKCloudSync.sharedSync syncNow];
        return;
    }
    if (self.page == MKSettingsPageSystem) {
        if (!self.is3DSPage) {
            if (section == 1) {
                [self systemOnlineRowSelected:row];
            } else if (section == 2) {
                MKButtonMappingViewController *mapping =
                    [[MKButtonMappingViewController alloc]
                        initWithMode:row == 0
                            ? MKButtonMappingModeTouch
                            : row == 1 ? MKButtonMappingModeController
                            : MKButtonMappingModeKeyboard
                        systemIdentifier:self.system.identifier
                             displayName:self.system.displayName];
                [self.navigationController pushViewController:mapping
                                                     animated:YES];
            } else if (section == 3) {
                MKSkinListViewController *list =
                    [[MKSkinListViewController alloc]
                        initWithSystem:self.system];
                [self.navigationController pushViewController:list
                                                     animated:YES];
            }
            return;
        }
        if (section == 0) {
            UIDocumentPickerViewController *picker =
                [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypePlainText, UTTypeData]
                                                                             asCopy:YES];
            picker.delegate = self;
            [self presentViewController:picker animated:YES completion:nil];
        } else if (section == 2) {
            [self roomRowSelected:row];
        } else if (section == 3) {
            [self onlineRowSelected:row];
        } else if (section == 4 && row > 0) {
            [self rewindRowSelected:row];
        }
        return;
    }

    // Top level.
    if (section == 0) {
        [self pushPage:MKSettingsPageAppearance system:nil];
    } else if (section == 1 && row == 0) {
        [self openInFiles];
    } else if (section == 1) {
        [self pushPage:MKSettingsPageCloud system:nil];
    } else if (section == 2 && row == 0) {
        MKPlayViewController *editor =
            [[MKPlayViewController alloc] initForLayoutEditing];
        [self presentViewController:editor animated:YES completion:nil];
    } else if (section == 2 && row == 1) {
        MKButtonMappingViewController *mapping =
            [[MKButtonMappingViewController alloc]
                initWithMode:MKButtonMappingModeTouch];
        [self.navigationController pushViewController:mapping animated:YES];
    } else if (section == 2 && row == 2) {
        MKButtonMappingViewController *mapping =
            [[MKButtonMappingViewController alloc]
                initWithMode:MKButtonMappingModeController];
        [self.navigationController pushViewController:mapping animated:YES];
    } else if (section == 2 && row == 3) {
        MKButtonMappingViewController *mapping =
            [[MKButtonMappingViewController alloc]
                initWithMode:MKButtonMappingModeKeyboard];
        [self.navigationController pushViewController:mapping animated:YES];
    } else if (section == 2 && row == 4) {
        [self toggleExternalDisplayMode];
        [tableView reloadRowsAtIndexPaths:@[indexPath]
                         withRowAnimation:UITableViewRowAnimationNone];
    } else if (section == 2 && row == 5) {
        MKSkinSystemListViewController *list =
            [MKSkinSystemListViewController new];
        [self.navigationController pushViewController:list animated:YES];
    } else if (section == 2 && row == 6) {
        // Destructive and previously unconfirmed, unlike every
        // other reset/delete in the app.
        if (!MKPrefs.hasCustomControlLayout) return;
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:
                NSLocalizedString(@"confirm.resetLayout.title", nil)
                             message:NSLocalizedString(
                                         @"confirm.resetLayout.message", nil)
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction
            actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                      style:UIAlertActionStyleCancel handler:nil]];
        __weak MKSettingsViewController *weakSelf = self;
        [alert addAction:[UIAlertAction
            actionWithTitle:NSLocalizedString(@"layout.resetAll", nil)
                      style:UIAlertActionStyleDestructive
                    handler:^(__unused UIAlertAction *a) {
                        [MKPrefs resetAllControlLayouts];
                        [weakSelf.tableView
                            reloadRowsAtIndexPaths:@[indexPath]
                                  withRowAnimation:
                                      UITableViewRowAnimationNone];
                    }]];
        [self presentViewController:alert animated:YES completion:nil];
    } else if (section == 3) {
        [self pushPage:MKSettingsPageSystem
                system:MKSystemRegistry.allSystems[(NSUInteger)row]];
    } else if (section == 4 && row == 1) {
        [self pushLicenses];
    }
}


- (void)showAlertWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:title
                                            message:message
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                              style:UIAlertActionStyleDefault
                                            handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)promptTextWithTitle:(NSString *)title
                    message:(NSString *)message
                placeholder:(NSString *)placeholder
                    initial:(NSString *)initial
                    handler:(void (^)(NSString *))handler {
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:title
                                            message:message
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = placeholder;
        field.text = initial;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [alert addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                  style:UIAlertActionStyleCancel
                handler:nil]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction
        actionWithTitle:@"OK"
                  style:UIAlertActionStyleDefault
                handler:^(__unused UIAlertAction *action) {
                    handler(weakAlert.textFields.firstObject.text ?: @"");
                }]];
    [self presentViewController:alert animated:YES completion:nil];
}

/// Alert with several text fields; handler receives their texts in order.
- (void)promptFieldsWithTitle:(NSString *)title
                       message:(NSString *)message
                        fields:(NSArray<NSDictionary<NSString *, NSString *> *> *)fields
                       handler:(void (^)(NSArray<NSString *> *))handler {
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:title
                                            message:message
                                     preferredStyle:UIAlertControllerStyleAlert];
    for (NSDictionary<NSString *, NSString *> *field in fields) {
        [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
            textField.placeholder = field[@"placeholder"];
            textField.text = field[@"initial"];
            textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
            textField.autocorrectionType = UITextAutocorrectionTypeNo;
            if ([field[@"secure"] isEqualToString:@"1"])
                textField.secureTextEntry = YES;
            if ([field[@"numeric"] isEqualToString:@"1"])
                textField.keyboardType = UIKeyboardTypeNumberPad;
        }];
    }
    [alert addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                  style:UIAlertActionStyleCancel
                handler:nil]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction
        actionWithTitle:@"OK"
                  style:UIAlertActionStyleDefault
                handler:^(__unused UIAlertAction *action) {
                    NSMutableArray<NSString *> *texts = [NSMutableArray array];
                    for (UITextField *field in weakAlert.textFields)
                        [texts addObject:field.text ?: @""];
                    handler(texts);
                }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)refreshRoomSection {
    self.lastRoomStatusText = [self roomStatusText];
    self.lastRoomState = MKCoreSession.sharedSession.roomState;
    // Room rows only exist on the 3DS page (section 2 there); on the
    // top level section 2 is Controls and must not be reloaded here.
    if (!self.is3DSPage) return;
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:2]
                  withRowAnimation:UITableViewRowAnimationNone];
}

- (void)refreshRoomSectionIfChanged {
    if (MKCoreSession.sharedSession.roomState != self.lastRoomState) {
        [self refreshRoomSection];
        return;
    }
    NSString *status = [self roomStatusText];
    if ([status isEqualToString:self.lastRoomStatusText]) return;
    self.lastRoomStatusText = status;
    // Only the status detail changed: update that cell in place.
    UITableViewCell *cell = [self.tableView
        cellForRowAtIndexPath:[NSIndexPath indexPathForRow:4 inSection:2]];
    if (cell) {
        cell.detailTextLabel.text = status;
    } else {
        [self refreshRoomSection];
    }
}

- (NSString *)roomStatusText {
    switch (MKCoreSession.sharedSession.roomState) {
    case MKRoomStateHosting:
        return [NSString stringWithFormat:NSLocalizedString(@"room.status.hosting", nil),
                                          MKCoreSession.localIPAddress ?: @"-",
                                          24872,
                                          (long)MKCoreSession.sharedSession.roomMemberCount];
    case MKRoomStateJoining:
        return NSLocalizedString(@"room.status.joining", nil);
    case MKRoomStateJoined:
        return [NSString stringWithFormat:NSLocalizedString(@"room.status.joined", nil),
                                          (long)MKCoreSession.sharedSession.roomMemberCount];
    default:
        return NSLocalizedString(@"room.status.idle", nil);
    }
}

- (void)configureRoomCell:(UITableViewCell *)cell row:(NSInteger)row {
    NSArray<NSString *> *titles = @[@"room.username", @"room.host", @"room.join",
                                    @"room.leave", @"room.status",
                                    @"room.participants"];
    cell.textLabel.text = NSLocalizedString(titles[(NSUInteger)row], nil);
    cell.detailTextLabel.text = nil;
    if (row == 0) {
        cell.textLabel.enabled = YES;
        cell.detailTextLabel.text = MKCoreSession.roomUsername;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (row == 5) {
        NSInteger count = MKCoreSession.sharedSession.roomMemberCount;
        cell.textLabel.enabled = count > 0;
        cell.detailTextLabel.text = count > 0
            ? [NSString stringWithFormat:@"%ld", (long)count] : nil;
        cell.accessoryType = count > 0
            ? UITableViewCellAccessoryDisclosureIndicator
            : UITableViewCellAccessoryNone;
        cell.selectionStyle = count > 0
            ? UITableViewCellSelectionStyleDefault
            : UITableViewCellSelectionStyleNone;
    } else if (row == 4) {
        cell.textLabel.enabled = YES;
        cell.detailTextLabel.text = [self roomStatusText];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        // Host/join only when idle; leave only when in a room.
        BOOL idle = MKCoreSession.sharedSession.roomState == MKRoomStateIdle;
        BOOL enabled = (row == 3) ? !idle : idle;
        cell.textLabel.enabled = enabled;
        cell.selectionStyle = enabled ? UITableViewCellSelectionStyleDefault
                                      : UITableViewCellSelectionStyleNone;
        cell.accessoryType = enabled ? UITableViewCellAccessoryDisclosureIndicator
                                     : UITableViewCellAccessoryNone;
    }
}

- (void)roomRowSelected:(NSInteger)row {
    __weak MKSettingsViewController *weakSelf = self;
    BOOL idle = MKCoreSession.sharedSession.roomState == MKRoomStateIdle;
    if ((row == 1 || row == 2) && !idle) return;
    if (row == 3 && idle) return;
    if (row == 0) {
        [self promptTextWithTitle:NSLocalizedString(@"room.username", nil)
                          message:NSLocalizedString(@"room.username.invalid", nil)
                      placeholder:@"Mikan"
                          initial:MKCoreSession.roomUsername
                          handler:^(NSString *text) {
                              if (![MKCoreSession setRoomUsername:text]) {
                                  [weakSelf showAlertWithTitle:
                                      NSLocalizedString(@"room.username", nil)
                                      message:NSLocalizedString(
                                          @"room.username.invalid", nil)];
                              }
                              [weakSelf refreshRoomSection];
                          }];
    } else if (row == 1) {
        NSString *defaultName = [NSString stringWithFormat:@"%@ (Mikan)",
                                                           MKCoreSession.roomUsername];
        [self promptFieldsWithTitle:NSLocalizedString(@"room.host", nil)
                            message:nil
                             fields:@[
            @{@"placeholder": NSLocalizedString(@"room.name", nil),
              @"initial": defaultName},
            @{@"placeholder": NSLocalizedString(@"room.password", nil),
              @"secure": @"1"},
            @{@"placeholder": NSLocalizedString(@"room.maxPlayers", nil),
              @"initial": @"16", @"numeric": @"1"},
        ] handler:^(NSArray<NSString *> *texts) {
            NSInteger maxPlayers = texts[2].integerValue;
            if (maxPlayers < 2) maxPlayers = 2;
            if (maxPlayers > 16) maxPlayers = 16;
            NSString *error = nil;
            BOOL ok = [MKCoreSession.sharedSession
                hostRoomWithName:texts[0]
                        password:texts[1]
                            port:24872
                      maxPlayers:maxPlayers
                           error:&error];
            if (!ok) {
                [weakSelf showAlertWithTitle:NSLocalizedString(@"room.host", nil)
                                     message:error];
            }
            [weakSelf refreshRoomSection];
        }];
    } else if (row == 2) {
        [self promptFieldsWithTitle:NSLocalizedString(@"room.join", nil)
                            message:NSLocalizedString(@"room.join.message", nil)
                             fields:@[
            @{@"placeholder": @"192.168.1.10",
              @"initial": [NSUserDefaults.standardUserDefaults
                              stringForKey:@"MKRoomLastAddress"] ?: @""},
            @{@"placeholder": NSLocalizedString(@"room.password", nil),
              @"secure": @"1"},
        ] handler:^(NSArray<NSString *> *texts) {
            NSString *error = nil;
            BOOL ok = [MKCoreSession.sharedSession
                joinRoomAtAddress:texts[0] password:texts[1]
                             port:24872 error:&error];
            if (ok) {
                [NSUserDefaults.standardUserDefaults
                    setObject:texts[0] forKey:@"MKRoomLastAddress"];
            } else {
                [weakSelf showAlertWithTitle:
                              NSLocalizedString(@"room.join", nil)
                                     message:error];
            }
            [weakSelf refreshRoomSection];
        }];
    } else if (row == 5) {
        NSArray<NSString *> *names =
            MKCoreSession.sharedSession.roomParticipantNames;
        [self showAlertWithTitle:NSLocalizedString(@"room.participants", nil)
                         message:names.count
                             ? [names componentsJoinedByString:@"\n"]
                             : NSLocalizedString(@"room.participants.empty", nil)];
    } else if (row == 3) {
        // Leaving as host closes the room for everyone; confirm either way.
        BOOL hosting =
            MKCoreSession.sharedSession.roomState == MKRoomStateHosting;
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:NSLocalizedString(@"confirm.leaveRoom.title", nil)
                             message:NSLocalizedString(
                                         hosting ? @"confirm.leaveRoom.hostMessage"
                                                 : @"confirm.leaveRoom.message",
                                         nil)
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction
                             actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                                       style:UIAlertActionStyleCancel
                                     handler:nil]];
        [alert addAction:[UIAlertAction
                             actionWithTitle:NSLocalizedString(@"room.leave", nil)
                                       style:UIAlertActionStyleDestructive
                                     handler:^(__unused UIAlertAction *a) {
                                         [MKCoreSession.sharedSession leaveRoom];
                                         [weakSelf refreshRoomSection];
                                     }]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}

/// Localized one-line explanation for a system-file issue code.
- (NSString *)systemFileIssueText:(NSString *)code {
    return NSLocalizedString([@"syscheck." stringByAppendingString:code], nil);
}

- (NSArray<NSDictionary<NSString *, NSString *> *> *)systemFileErrors {
    NSMutableArray *errors = [NSMutableArray array];
    for (NSDictionary *issue in MKLibrary.sharedLibrary.systemFileIssues) {
        if ([issue[@"severity"] isEqualToString:@"error"]) [errors addObject:issue];
    }
    return errors;
}

- (NSString *)systemFileStatusText {
    if (MKLibrary.sharedLibrary.systemFilesNotPlaced)
        return NSLocalizedString(@"syscheck.status.notPlaced", nil);
    return self.systemFileErrors.count > 0
               ? NSLocalizedString(@"syscheck.status.problem", nil)
               : NSLocalizedString(@"syscheck.status.ok", nil);
}

- (NSString *)systemFileIssuesDetailText {
    NSArray *issues = MKLibrary.sharedLibrary.systemFileIssues;
    if (issues.count == 0)
        return NSLocalizedString(@"syscheck.allOk", nil);
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSDictionary *issue in issues) {
        NSString *prefix = [issue[@"severity"] isEqualToString:@"warning"]
                               ? NSLocalizedString(@"syscheck.warningPrefix", nil)
                               : @"";
        [lines addObject:[prefix stringByAppendingString:
                                     [self systemFileIssueText:issue[@"code"]]]];
    }
    return [lines componentsJoinedByString:@"\n\n"];
}

- (void)showSystemFileIssues {
    [self showAlertWithTitle:NSLocalizedString(@"syscheck.title", nil)
                     message:[self systemFileIssuesDetailText]];
}

// MARK: Per-system online (custom servers / netplay guide)
//
// Only rows the pinned core actually supports are shown as controls
// (evidence in docs/ONLINE.md). Systems whose core exposes no online
// setting get an honest status row + guide instead of a fake toggle.
// NSUserDefaults keys here must stay in sync with
// MKLibretroSession.applyOnlineCoreOptions.

- (NSArray<NSString *> *)onlineRowKinds {
    NSString *system = self.system.identifier;
    if ([system isEqualToString:@"nds"])
        return @[@"ndsMode", @"ndsDNS", @"guide"];
    if ([system isEqualToString:@"psp"])
        return @[@"pspWLAN", @"pspServer", @"pspBuiltin", @"pspUPnP", @"guide"];
    if ([system isEqualToString:@"gc"])
        return @[@"gcBBA", @"gcBBADNS", @"guide"];
    if ([@[@"nes", @"snes", @"n64", @"psx"] containsObject:system])
        return @[@"guide"]; // lockstep netplay, started from the play menu
    return @[@"status", @"guide"]; // wii, gb/gbc/gba, ps2, wiiu
}

- (NSString *)onlineGuideBodyKey {
    NSString *system = self.system.identifier;
    if ([@[@"nes", @"snes", @"n64", @"psx"] containsObject:system])
        return @"online.guide.lockstep.body";
    if ([@[@"gb", @"gbc", @"gba"] containsObject:system])
        return @"online.guide.gb.body";
    return [NSString stringWithFormat:@"online.guide.%@.body", system];
}

- (void)pushGuideWithTitleKey:(NSString *)titleKey bodyKey:(NSString *)bodyKey {
    UIViewController *vc = [UIViewController new];
    vc.title = NSLocalizedString(titleKey, nil);
    vc.view.backgroundColor = UIColor.systemBackgroundColor;
    UITextView *text = [[UITextView alloc] initWithFrame:vc.view.bounds];
    text.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    text.editable = NO;
    text.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    text.text = NSLocalizedString(bodyKey, nil);
    [vc.view addSubview:text];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)configureSystemOnlineCell:(UITableViewCell *)cell row:(NSInteger)row {
    NSString *kind = self.onlineRowKinds[(NSUInteger)row];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    cell.detailTextLabel.text = nil;
    if ([kind isEqualToString:@"guide"]) {
        cell.textLabel.text = NSLocalizedString(@"online.guide", nil);
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if ([kind isEqualToString:@"status"]) {
        NSString *key = [NSString stringWithFormat:@"online.status.%@",
                         [@[@"gb", @"gbc", @"gba"] containsObject:
                              self.system.identifier]
                             ? @"gb" : self.system.identifier];
        cell.textLabel.text = NSLocalizedString(key, nil);
        cell.textLabel.numberOfLines = 0;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([kind isEqualToString:@"ndsMode"]) {
        cell.textLabel.text = NSLocalizedString(@"online.nds.mode", nil);
        cell.detailTextLabel.text = NSLocalizedString(
            [[defaults stringForKey:@"MKOnlineNDSMode"]
                isEqualToString:@"disabled"]
                ? @"online.off" : @"online.nds.mode.indirect", nil);
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if ([kind isEqualToString:@"ndsDNS"]) {
        cell.textLabel.text = NSLocalizedString(@"online.nds.dns", nil);
        NSString *dns = [defaults stringForKey:@"MKOnlineNDSDNS"]
            ?: @"178.62.43.212";
        NSDictionary<NSString *, NSString *> *names = @{
            @"178.62.43.212": @"Kaeru WFC",
            @"172.104.88.237": @"AltWFC",
            @"95.217.77.181": @"Wiimmfi",
        };
        cell.detailTextLabel.text = [dns isEqualToString:@"default"]
            ? NSLocalizedString(@"online.nds.dns.none", nil)
            : (names[dns] ?: dns);
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if ([kind isEqualToString:@"pspServer"]) {
        cell.textLabel.text = NSLocalizedString(@"online.psp.server", nil);
        cell.detailTextLabel.text =
            [defaults stringForKey:@"MKOnlinePSPServer"] ?: @"socom.cc";
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if ([kind isEqualToString:@"gcBBADNS"]) {
        cell.textLabel.text = NSLocalizedString(@"online.gc.dns", nil);
        cell.detailTextLabel.text =
            [defaults stringForKey:@"MKOnlineGCBBADNS"] ?: @"3.18.217.27";
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else { // toggles: pspWLAN, pspBuiltin, pspUPnP, gcBBA
        NSDictionary<NSString *, NSArray<NSString *> *> *info = @{
            @"pspWLAN": @[@"online.psp.wlan", @"MKOnlinePSPWLAN"],
            @"pspBuiltin": @[@"online.psp.builtin", @"MKOnlinePSPBuiltinServer"],
            @"pspUPnP": @[@"online.psp.upnp", @"MKOnlinePSPUPnP"],
            @"gcBBA": @[@"online.gc.bba", @"MKOnlineGCBBA"],
        };
        cell.textLabel.text = NSLocalizedString(info[kind][0], nil);
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *toggle = [UISwitch new];
        toggle.accessibilityIdentifier = info[kind][1];
        toggle.on = [defaults boolForKey:info[kind][1]];
        [toggle addTarget:self action:@selector(systemOnlineToggled:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
    }
}

- (void)systemOnlineToggled:(UISwitch *)toggle {
    [NSUserDefaults.standardUserDefaults setBool:toggle.on
        forKey:toggle.accessibilityIdentifier];
}

- (BOOL)isValidIPv4Address:(NSString *)value {
    NSArray<NSString *> *parts = [value componentsSeparatedByString:@"."];
    if (parts.count != 4) return NO;
    for (NSString *part in parts) {
        if (!part.length || part.length > 3) return NO;
        if ([part rangeOfCharacterFromSet:
                NSCharacterSet.decimalDigitCharacterSet.invertedSet].location
                != NSNotFound)
            return NO;
        if (part.integerValue > 255) return NO;
    }
    return YES;
}

- (BOOL)isValidHostname:(NSString *)value {
    if (!value.length || value.length > 253) return NO;
    NSCharacterSet *allowed = [NSCharacterSet
        characterSetWithCharactersInString:
            @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-."];
    return [value rangeOfCharacterFromSet:allowed.invertedSet].location
               == NSNotFound &&
           ![value hasPrefix:@"."] && ![value hasSuffix:@"."] &&
           ![value containsString:@".."];
}

/// Choice sheet: titles[i] stores values[i] under defaultsKey; a nil
/// value means "ask for a custom entry" handled by customHandler.
- (void)showOnlineChoicesWithTitleKey:(NSString *)titleKey
                               titles:(NSArray<NSString *> *)titles
                               values:(NSArray<NSString *> *)values
                          defaultsKey:(NSString *)defaultsKey
                        customHandler:(void (^)(void))customHandler {
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:NSLocalizedString(titleKey, nil)
                         message:nil
                  preferredStyle:UIAlertControllerStyleActionSheet];
    // Unset means the first choice (each list starts with the core
    // default), so mark that one.
    NSString *current = [NSUserDefaults.standardUserDefaults
        stringForKey:defaultsKey] ?: values.firstObject;
    __weak typeof(self) weakSelf = self;
    for (NSUInteger i = 0; i < titles.count; i++) {
        NSString *value = values[i];
        NSString *title = [NSString stringWithFormat:@"%@%@",
            [value isEqualToString:current] ? @"✓ " : @"　",
            titles[i]];
        [sheet addAction:[UIAlertAction actionWithTitle:title
            style:UIAlertActionStyleDefault
            handler:^(__unused UIAlertAction *a) {
                if ([value isEqualToString:@"__custom__"]) {
                    if (customHandler) customHandler();
                } else {
                    [NSUserDefaults.standardUserDefaults setObject:value
                        forKey:defaultsKey];
                    [weakSelf.tableView reloadData];
                }
            }]];
    }
    [sheet addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.cancel", nil)
        style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect =
        CGRectMake(CGRectGetMidX(self.view.bounds),
                   CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)promptCustomOnlineValueWithTitleKey:(NSString *)titleKey
                                placeholder:(NSString *)placeholder
                                defaultsKey:(NSString *)defaultsKey
                                     ipv4Only:(BOOL)ipv4Only {
    __weak typeof(self) weakSelf = self;
    [self promptTextWithTitle:NSLocalizedString(titleKey, nil)
        message:NSLocalizedString(@"online.custom.message", nil)
        placeholder:placeholder
        initial:[NSUserDefaults.standardUserDefaults stringForKey:defaultsKey]
        handler:^(NSString *text) {
            NSString *value = [text stringByTrimmingCharactersInSet:
                NSCharacterSet.whitespaceAndNewlineCharacterSet];
            BOOL valid = ipv4Only ? [weakSelf isValidIPv4Address:value]
                                  : [weakSelf isValidHostname:value];
            if (!valid) {
                [weakSelf showAlertWithTitle:
                    NSLocalizedString(titleKey, nil)
                    message:NSLocalizedString(@"online.invalid", nil)];
                return;
            }
            [NSUserDefaults.standardUserDefaults setObject:value
                forKey:defaultsKey];
            [weakSelf.tableView reloadData];
        }];
}

- (void)systemOnlineRowSelected:(NSInteger)row {
    NSString *kind = self.onlineRowKinds[(NSUInteger)row];
    __weak typeof(self) weakSelf = self;
    if ([kind isEqualToString:@"guide"]) {
        [self pushGuideWithTitleKey:@"online.guide"
                            bodyKey:self.onlineGuideBodyKey];
    } else if ([kind isEqualToString:@"ndsMode"]) {
        [self showOnlineChoicesWithTitleKey:@"online.nds.mode"
            titles:@[NSLocalizedString(@"online.nds.mode.indirect", nil),
                     NSLocalizedString(@"online.off", nil)]
            values:@[@"indirect", @"disabled"]
            defaultsKey:@"MKOnlineNDSMode" customHandler:nil];
    } else if ([kind isEqualToString:@"ndsDNS"]) {
        [self showOnlineChoicesWithTitleKey:@"online.nds.dns"
            titles:@[@"Kaeru WFC (178.62.43.212)", @"AltWFC (172.104.88.237)",
                     @"Wiimmfi (95.217.77.181)",
                     NSLocalizedString(@"online.nds.dns.none", nil),
                     NSLocalizedString(@"online.custom", nil)]
            values:@[@"178.62.43.212", @"172.104.88.237", @"95.217.77.181",
                     @"default", @"__custom__"]
            defaultsKey:@"MKOnlineNDSDNS"
            customHandler:^{
                [weakSelf promptCustomOnlineValueWithTitleKey:@"online.nds.dns"
                    placeholder:@"192.0.2.1" defaultsKey:@"MKOnlineNDSDNS"
                    ipv4Only:YES];
            }];
    } else if ([kind isEqualToString:@"pspServer"]) {
        [self showOnlineChoicesWithTitleKey:@"online.psp.server"
            titles:@[@"socom.cc", @"psp.gameplayer.club",
                     @"myneighborsushicat.com", @"localhost",
                     NSLocalizedString(@"online.custom", nil)]
            values:@[@"socom.cc", @"psp.gameplayer.club",
                     @"myneighborsushicat.com", @"localhost", @"__custom__"]
            defaultsKey:@"MKOnlinePSPServer"
            customHandler:^{
                [weakSelf promptCustomOnlineValueWithTitleKey:@"online.psp.server"
                    placeholder:@"example.com" defaultsKey:@"MKOnlinePSPServer"
                    ipv4Only:NO];
            }];
    } else if ([kind isEqualToString:@"gcBBADNS"]) {
        [self showOnlineChoicesWithTitleKey:@"online.gc.dns"
            titles:@[@"3.18.217.27 (Schthack)",
                     NSLocalizedString(@"online.custom", nil)]
            values:@[@"3.18.217.27", @"__custom__"]
            defaultsKey:@"MKOnlineGCBBADNS"
            customHandler:^{
                [weakSelf promptCustomOnlineValueWithTitleKey:@"online.gc.dns"
                    placeholder:@"192.0.2.1" defaultsKey:@"MKOnlineGCBBADNS"
                    ipv4Only:YES];
            }];
    }
    // status and toggle rows need no selection handling.
}

- (void)configureOnlineCell:(UITableViewCell *)cell row:(NSInteger)row {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (row == 0) {
        cell.textLabel.text = NSLocalizedString(@"syscheck.title", nil);
        cell.detailTextLabel.text = [self systemFileStatusText];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return;
    }
    if (row == 1 || row == 2) {
        cell.textLabel.text = NSLocalizedString(
            row == 1 ? @"online.lleApplets" : @"online.lleModules", nil);
        cell.detailTextLabel.text = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *toggle = [UISwitch new];
        toggle.tag = row;
        toggle.on = [defaults boolForKey:row == 1 ? @"MKLLEApplets"
                                                  : @"MKOnlineLLEModules"];
        [toggle addTarget:self
                   action:@selector(onlineToggled:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        return;
    }
    NSArray<NSNumber *> *installed =
        self.installedTitles ?: MKCoreSession.systemTitlesInstalled;
    if (row == 3 || row == 4) {
        cell.textLabel.text = NSLocalizedString(
            row == 3 ? @"online.articOld" : @"online.articNew", nil);
        // New 3DS setup is disabled until the Old setup is installed:
        // running it first leaves an incomplete system-file set.
        BOOL newBlocked = row == 4 && !installed[0].boolValue;
        cell.textLabel.enabled = !newBlocked;
        cell.detailTextLabel.enabled = !newBlocked;
        cell.detailTextLabel.text = newBlocked
            ? NSLocalizedString(@"online.artic.newNeedsOld", nil)
            : (installed[(NSUInteger)(row - 3)].boolValue
                   ? NSLocalizedString(@"online.installed", nil)
                   : NSLocalizedString(@"online.notInstalled", nil));
        cell.selectionStyle = newBlocked
            ? UITableViewCellSelectionStyleNone
            : UITableViewCellSelectionStyleDefault;
        cell.accessoryType = newBlocked
            ? UITableViewCellAccessoryNone
            : UITableViewCellAccessoryDisclosureIndicator;
        return;
    }
    if (row == 5) {
        cell.textLabel.text = NSLocalizedString(@"online.homeMenu", nil);
        cell.detailTextLabel.text = nil;
    } else if (row == 6) {
        cell.textLabel.text = NSLocalizedString(@"online.pretendoGuide", nil);
        cell.detailTextLabel.text = nil;
    } else if (row == 7) {
        cell.textLabel.text = NSLocalizedString(@"online.region", nil);
        NSInteger region = MKCoreSession.systemRegion;
        NSArray<NSString *> *regions = @[@"JPN", @"USA", @"EUR", @"AUS",
                                         @"CHN", @"KOR", @"TWN"];
        cell.detailTextLabel.text = region < 0
            ? NSLocalizedString(@"online.region.auto", nil)
            : regions[(NSUInteger)region];
    } else {
        cell.textLabel.text = NSLocalizedString(@"online.resetSystem", nil);
        cell.detailTextLabel.text = nil;
        cell.textLabel.textColor = UIColor.systemRedColor;
    }
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
}

- (void)onlineToggled:(UISwitch *)toggle {
    NSString *key = toggle.tag == 1 ? @"MKLLEApplets" : @"MKOnlineLLEModules";
    // Enabling online LLE with broken/missing system files will fail at
    // game start; explain first and let the user decide.
    if (toggle.on && toggle.tag == 2 && self.systemFileErrors.count > 0) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:NSLocalizedString(@"syscheck.title", nil)
                             message:[self systemFileIssuesDetailText]
                      preferredStyle:UIAlertControllerStyleAlert];
        __weak UISwitch *weakToggle = toggle;
        [alert addAction:[UIAlertAction
            actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                      style:UIAlertActionStyleCancel
                    handler:^(__unused UIAlertAction *a) {
                        [weakToggle setOn:NO animated:YES];
                    }]];
        [alert addAction:[UIAlertAction
            actionWithTitle:NSLocalizedString(@"syscheck.enableAnyway", nil)
                      style:UIAlertActionStyleDefault
                    handler:^(__unused UIAlertAction *a) {
                        [NSUserDefaults.standardUserDefaults setBool:YES
                                                              forKey:key];
                    }]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    [NSUserDefaults.standardUserDefaults setBool:toggle.on forKey:key];
}

- (void)onlineRowSelected:(NSInteger)row {
    __weak MKSettingsViewController *weakSelf = self;
    if (row == 0) {
        [self showSystemFileIssues];
    } else if (row == 3 || row == 4) {
        BOOL new3DS = row == 4;
        NSArray<NSNumber *> *installed =
            self.installedTitles ?: MKCoreSession.systemTitlesInstalled;
        if (new3DS && !installed[0].boolValue) {
            [self showAlertWithTitle:NSLocalizedString(@"online.articNew", nil)
                             message:NSLocalizedString(
                                         @"online.artic.newNeedsOld", nil)];
            return;
        }
        // Pre-Artic warning: console-unique data, no simultaneous
        // online use with the real console, Luma requirement, tool.
        UIAlertController *warning = [UIAlertController
            alertControllerWithTitle:NSLocalizedString(
                                         new3DS ? @"online.articNew"
                                                : @"online.articOld", nil)
                             message:NSLocalizedString(
                                         @"online.artic.warning", nil)
                      preferredStyle:UIAlertControllerStyleAlert];
        [warning addAction:[UIAlertAction
            actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                      style:UIAlertActionStyleCancel handler:nil]];
        [warning addAction:[UIAlertAction
            actionWithTitle:NSLocalizedString(@"online.artic.continue", nil)
                      style:UIAlertActionStyleDefault
                    handler:^(__unused UIAlertAction *a) {
                        [weakSelf promptArticAddressNew3DS:new3DS];
                    }]];
        [self presentViewController:warning animated:YES completion:nil];
    } else if (row == 5) {
        NSArray<NSString *> *regions = @[@"JPN", @"USA", @"EUR", @"AUS",
                                         @"CHN", @"KOR", @"TWN"];
        NSMutableArray<NSString *> *paths = [NSMutableArray array];
        BOOL anyRegion = NO;
        for (NSInteger i = 0; i < (NSInteger)regions.count; i++) {
            NSString *path = [MKCoreSession homeMenuPathForRegion:i] ?: @"";
            [paths addObject:path];
            if (path.length) anyRegion = YES;
        }
        UIAlertController *sheet = [UIAlertController
            alertControllerWithTitle:NSLocalizedString(@"online.homeMenu", nil)
                             message:anyRegion ? nil
                                               : [self systemFileIssuesDetailText]
                      preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSInteger i = 0; i < (NSInteger)regions.count; i++) {
            NSString *path = paths[(NSUInteger)i];
            UIAlertAction *action = [UIAlertAction
                actionWithTitle:regions[(NSUInteger)i]
                          style:UIAlertActionStyleDefault
                        handler:^(__unused UIAlertAction *a) {
                            MKPlayViewController *play =
                                [[MKPlayViewController alloc] initWithBootPath:path];
                            [weakSelf presentViewController:play
                                                   animated:YES
                                                 completion:nil];
                        }];
            action.enabled = path.length > 0;
            [sheet addAction:action];
        }
        [sheet addAction:[UIAlertAction
            actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                      style:UIAlertActionStyleCancel
                    handler:nil]];
        sheet.popoverPresentationController.sourceView = self.view;
        sheet.popoverPresentationController.sourceRect =
            CGRectMake(CGRectGetMidX(self.view.bounds),
                       CGRectGetMidY(self.view.bounds), 1, 1);
        [self presentViewController:sheet animated:YES completion:nil];
    } else if (row == 6) {
        UIViewController *vc = [UIViewController new];
        vc.title = NSLocalizedString(@"online.pretendoGuide", nil);
        vc.view.backgroundColor = UIColor.systemBackgroundColor;
        UITextView *text = [[UITextView alloc] initWithFrame:vc.view.bounds];
        text.autoresizingMask =
            UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        text.editable = NO;
        text.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        text.text = NSLocalizedString(@"online.pretendoGuide.body", nil);
        [vc.view addSubview:text];
        [self.navigationController pushViewController:vc animated:YES];
    } else if (row == 7) {
        NSArray<NSString *> *regions = @[@"JPN", @"USA", @"EUR", @"AUS",
                                         @"CHN", @"KOR", @"TWN"];
        UIAlertController *sheet = [UIAlertController
            alertControllerWithTitle:NSLocalizedString(@"online.region", nil)
                             message:nil
                      preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSInteger i = -1; i < (NSInteger)regions.count; i++) {
            NSString *title = i < 0
                ? NSLocalizedString(@"online.region.auto", nil)
                : regions[(NSUInteger)i];
            NSString *marked = [NSString stringWithFormat:@"%@%@",
                i == MKCoreSession.systemRegion ? @"✓ " : @"　", title];
            [sheet addAction:[UIAlertAction
                actionWithTitle:marked
                          style:UIAlertActionStyleDefault
                        handler:^(__unused UIAlertAction *a) {
                            [MKCoreSession setSystemRegion:i];
                            [weakSelf.tableView
                                reloadRowsAtIndexPaths:@[[NSIndexPath
                                    indexPathForRow:7 inSection:3]]
                                      withRowAnimation:
                                          UITableViewRowAnimationNone];
                        }]];
        }
        [sheet addAction:[UIAlertAction
            actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                      style:UIAlertActionStyleCancel
                    handler:nil]];
        sheet.popoverPresentationController.sourceView = self.view;
        sheet.popoverPresentationController.sourceRect =
            CGRectMake(CGRectGetMidX(self.view.bounds),
                       CGRectGetMidY(self.view.bounds), 1, 1);
        [self presentViewController:sheet animated:YES completion:nil];
    } else if (row == 8) {
        if (MKCoreSession.sharedSession.running) {
            [self showAlertWithTitle:NSLocalizedString(@"online.resetSystem", nil)
                             message:NSLocalizedString(
                                         @"online.resetSystem.failed", nil)];
            return;
        }
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:NSLocalizedString(@"online.resetSystem", nil)
                             message:NSLocalizedString(
                                         @"online.resetSystem.message", nil)
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction
            actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                      style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction
            actionWithTitle:NSLocalizedString(@"online.resetSystem", nil)
                      style:UIAlertActionStyleDestructive
                    handler:^(__unused UIAlertAction *a) {
                        NSString *backup =
                            [MKLibrary.sharedLibrary resetSystemFiles];
                        [MKCoreSession invalidateSystemTitlesCache];
                        weakSelf.installedTitles =
                            MKCoreSession.systemTitlesInstalled;
                        [weakSelf.tableView
                            reloadSections:[NSIndexSet indexSetWithIndex:3]
                          withRowAnimation:UITableViewRowAnimationNone];
                        [weakSelf showAlertWithTitle:
                            NSLocalizedString(@"online.resetSystem", nil)
                            message:backup
                                ? [NSString stringWithFormat:
                                      NSLocalizedString(
                                          @"online.resetSystem.done", nil),
                                      backup]
                                : NSLocalizedString(
                                      @"online.resetSystem.failed", nil)];
                    }]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}

- (void)promptArticAddressNew3DS:(BOOL)new3DS {
    __weak MKSettingsViewController *weakSelf = self;
    [self promptTextWithTitle:NSLocalizedString(
                                  new3DS ? @"online.articNew" : @"online.articOld", nil)
                      message:NSLocalizedString(@"online.artic.message", nil)
                  placeholder:@"192.168.1.10"
                      initial:[NSUserDefaults.standardUserDefaults
                                  stringForKey:@"MKArticLastAddress"]
                      handler:^(NSString *text) {
                          NSString *host =
                              [MKCoreSession normalizedHostAddress:text];
                          NSString *path = host
                              ? [MKCoreSession articSetupPathForAddress:host
                                                                 new3DS:new3DS]
                              : nil;
                          if (!path) {
                              [weakSelf showAlertWithTitle:
                                  NSLocalizedString(
                                      new3DS ? @"online.articNew"
                                             : @"online.articOld", nil)
                                  message:NSLocalizedString(
                                      @"online.artic.invalidAddress", nil)];
                              return;
                          }
                          [NSUserDefaults.standardUserDefaults
                              setObject:host forKey:@"MKArticLastAddress"];
                          MKPlayViewController *play =
                              [[MKPlayViewController alloc] initWithBootPath:path];
                          [weakSelf presentViewController:play
                                                 animated:YES
                                               completion:nil];
                      }];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    if (MKLibrary.sharedLibrary.hasAESKeys) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:NSLocalizedString(@"confirm.overwriteImport.title", nil)
                             message:[NSString stringWithFormat:
                                          NSLocalizedString(@"confirm.overwriteImport.message", nil),
                                          @"aes_keys.txt"]
                      preferredStyle:UIAlertControllerStyleAlert];
        __weak MKSettingsViewController *weakSelf = self;
        [alert addAction:[UIAlertAction
                             actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                                       style:UIAlertActionStyleCancel
                                     handler:nil]];
        [alert addAction:[UIAlertAction
                             actionWithTitle:NSLocalizedString(@"confirm.overwrite", nil)
                                       style:UIAlertActionStyleDestructive
                                     handler:^(__unused UIAlertAction *a) {
                                         [weakSelf importKeysAtURL:url];
                                     }]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    [self importKeysAtURL:url];
}

- (void)importKeysAtURL:(NSURL *)url {
    NSError *error = nil;
    if ([MKLibrary.sharedLibrary importAESKeysAtURL:url error:&error]) {
        // Copy into sysdata and reload the in-core keys now, so the new
        // keys work without restarting the app.
        [MKCoreSession reloadAESKeys];
        [self.tableView
            reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0
                                                        inSection:0]]
                  withRowAnimation:UITableViewRowAnimationNone];
    } else {
        UIAlertController *alert =
            [UIAlertController alertControllerWithTitle:NSLocalizedString(@"import.failed", nil)
                                                message:error.localizedDescription
                                         preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                                  style:UIAlertActionStyleDefault
                                                handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}

@end
