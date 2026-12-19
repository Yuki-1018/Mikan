#import "MKSettingsViewController.h"
#import "MKLibrary.h"
#import "MKCloudSync.h"
#import "MKCore.h"
#import "MKPlayViewController.h"
#import "MKPrefs.h"
#import "MKButtonMappingViewController.h"
#import "MKExternalDisplay.h"
#import "MKSystem.h"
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

@interface MKSettingsViewController () <UIDocumentPickerDelegate>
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

/// Plain core name for the per-system list/info rows (from
/// THIRD_PARTY_NOTICES / README), never the framework identifier.
- (NSString *)coreDisplayNameForSystem:(MKSystem *)system {
    if (system.is3DS) return @"Azahar";
    NSDictionary<NSString *, NSString *> *names = @{
        @"mgba": @"mGBA", @"mesen": @"Mesen", @"bsnes": @"bsnes",
        @"melonds": @"melonDS", @"mupen64": @"Mupen64Plus-Next",
        @"swanstation": @"SwanStation", @"ppsspp": @"PPSSPP",
        @"dolphin": @"Dolphin", @"melocafe": @"MeloCafe",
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
                        weakSelf.page != MKSettingsPageSystem)
                        [weakSelf.tableView
                            reloadSections:[NSIndexSet indexSetWithIndex:
                                weakSelf.page == MKSettingsPageCloud ? 0 : 1]
                          withRowAnimation:UITableViewRowAnimationNone];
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
    switch (self.page) {
    case MKSettingsPageTop: return 5;
    case MKSettingsPageSystem: return self.is3DSPage ? 5 : 1;
    default: return 1; // appearance, cloud
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (self.page) {
    case MKSettingsPageAppearance:
        return 3; // accent, controller opacity, controller size
    case MKSettingsPageCloud:
        return 3; // toggle, status, sync now
    case MKSettingsPageSystem:
        if (!self.is3DSPage) return 2; // core, file types
        // 0 system files, 1 auto save, 2 room, 3 online, 4 rewind
        if (section < 0 || section > 4) return 0;
        return [@[@1, @1, @6, @9, @3][(NSUInteger)section] integerValue];
    default:
        // 0 general, 1 library, 2 controls, 3 systems, 4 about
        if (section == 3)
            return (NSInteger)MKSystemRegistry.allSystems.count;
        if (section < 0 || section > 4) return 0;
        return [@[@1, @2, @5, @0, @2][(NSUInteger)section] integerValue];
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (self.page) {
    case MKSettingsPageAppearance:
        return NSLocalizedString(@"settings.appearance", nil);
    case MKSettingsPageCloud:
        return NSLocalizedString(@"settings.cloud", nil);
    case MKSettingsPageSystem:
        if (!self.is3DSPage) return nil;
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
    switch (self.page) {
    case MKSettingsPageAppearance:
        return NSLocalizedString(@"settings.appearance.footer", nil);
    case MKSettingsPageCloud:
        return NSLocalizedString(@"settings.cloud.footer", nil);
    case MKSettingsPageSystem:
        if (!self.is3DSPage) {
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
    cell.detailTextLabel.enabled = YES;
    cell.textLabel.textColor = UIColor.labelColor;
    cell.imageView.image = nil;
    NSInteger section = indexPath.section, row = indexPath.row;

    if (self.page == MKSettingsPageAppearance) {
        cell.textLabel.text = NSLocalizedString(@"settings.accent", nil);
        cell.detailTextLabel.text = NSLocalizedString(
            MKPrefs.accentNameKeys[(NSUInteger)MKPrefs.accentIndex], nil);
        cell.imageView.image = [UIImage systemImageNamed:@"circle.fill"];
        cell.imageView.tintColor = MKPrefs.accentColor;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (self.page == MKSettingsPageCloud) {
        [self configureCloudCell:cell row:row];
    } else if (self.page == MKSettingsPageSystem && !self.is3DSPage) {
        // Info only: this system needs no setup and exposes no options.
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
            cell.detailTextLabel.text = MKLibrary.sharedLibrary.hasAESKeys ? NSLocalizedString(@"settings.keys.imported", nil) : NSLocalizedString(@"settings.keys.notImported", nil);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if (section == 1) {
            cell.textLabel.text = NSLocalizedString(@"settings.autoSave", nil);
            cell.detailTextLabel.text = nil;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            UISwitch *toggle = [UISwitch new];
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
            NSLocalizedString(@"external.title", nil),
            NSLocalizedString(@"layout.resetAll", nil)];
        cell.textLabel.text = titles[(NSUInteger)row];
        cell.detailTextLabel.text = row == 3
            ? NSLocalizedString(
                  MKPrefs.externalDisplayMode ==
                          MKExternalDisplayModeBothScreens
                      ? @"external.bothScreens"
                      : @"external.topScreen",
                  nil)
            : nil;
        if (row == 4) {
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

    if (self.page == MKSettingsPageAppearance) {
        if (row == 0) [self accentRowSelected];
        return;
    }
    if (self.page == MKSettingsPageCloud) {
        if (row == 2) [MKCloudSync.sharedSync syncNow];
        return;
    }
    if (self.page == MKSettingsPageSystem) {
        if (!self.is3DSPage) return;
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
        // Open this app's Documents folder in the Files app.
        NSURL *docs = MKLibrary.sharedLibrary.documentsDirectory;
        NSString *path = [docs.path stringByAddingPercentEncodingWithAllowedCharacters:
            NSCharacterSet.URLPathAllowedCharacterSet];
        NSURL *url = [NSURL URLWithString:[@"shareddocuments://" stringByAppendingString:path]];
        [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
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
        [MKPrefs setExternalDisplayMode:
            MKPrefs.externalDisplayMode ==
                    MKExternalDisplayModeBothScreens
                ? MKExternalDisplayModeTopScreen
                : MKExternalDisplayModeBothScreens];
        [MKExternalDisplay.sharedDisplay refresh];
        [tableView reloadRowsAtIndexPaths:@[indexPath]
                         withRowAnimation:UITableViewRowAnimationNone];
    } else if (section == 2 && row == 4) {
        [MKPrefs resetAllControlLayouts];
        [tableView reloadRowsAtIndexPaths:@[indexPath]
                         withRowAnimation:UITableViewRowAnimationNone];
    } else if (section == 3) {
        [self pushPage:MKSettingsPageSystem
                system:MKSystemRegistry.allSystems[(NSUInteger)row]];
    } else if (section == 4 && row == 1) {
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
