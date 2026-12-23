#import "MKSkinListViewController.h"
#import "MKSkin.h"
#import "MKSystem.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>

static const void *MKSkinBackgroundPickerKey = &MKSkinBackgroundPickerKey;

@interface MKSkinListViewController () <UIDocumentPickerDelegate>
@property (nonatomic, strong) MKSystem *system;
@property (nonatomic, strong) NSArray<MKSkin *> *skins;
@end

@implementation MKSkinListViewController

- (instancetype)initWithSystem:(MKSystem *)system {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        _system = system;
        self.title = NSLocalizedString(@"skins.title", nil);
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                             target:self
                             action:@selector(importTapped)];
    self.navigationItem.rightBarButtonItem.accessibilityLabel =
        NSLocalizedString(@"skins.import", nil);
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reload];
}

- (void)reload {
    self.skins = [MKSkinStore skinsForSystem:self.system.identifier];
    [self.tableView reloadData];
}

- (NSString *)currentSelection {
    NSString *selection =
        [MKSkinStore selectionForSystem:self.system.identifier];
    if (selection) return selection;
    // Unset: the legacy background image applies when present.
    return [MKSkinStore hasBackgroundImageForSystem:self.system.identifier]
        ? @"__background__" : @"__default__";
}

#pragma mark - Table

// Section 0: default / background / imported skins for this system.
// Section 1: import actions.
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}
- (NSInteger)tableView:(UITableView *)tableView
    numberOfRowsInSection:(NSInteger)section {
    if (section == 1) return 2;
    return 1 + ([MKSkinStore hasBackgroundImageForSystem:
                     self.system.identifier] ? 1 : 0) +
           (NSInteger)self.skins.count;
}
- (NSString *)tableView:(UITableView *)tableView
    titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? self.system.displayName : nil;
}
- (NSString *)tableView:(UITableView *)tableView
    titleForFooterInSection:(NSInteger)section {
    return section == 0
        ? NSLocalizedString(@"skins.footer", nil) : nil;
}

- (NSString *)formatNameForSkin:(MKSkin *)skin {
    switch (skin.format) {
    case MKSkinFormatManic:
        return NSLocalizedString(@"skins.format.manic", nil);
    case MKSkinFormatRetroArch:
        return NSLocalizedString(@"skins.format.retroarch", nil);
    default:
        return NSLocalizedString(@"skins.format.delta", nil);
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell =
        [tableView dequeueReusableCellWithIdentifier:@"skin"];
    if (!cell)
        cell = [[UITableViewCell alloc]
            initWithStyle:UITableViewCellStyleSubtitle
          reuseIdentifier:@"skin"];
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.textLabel.textColor = UIColor.labelColor;
    NSString *selection = self.currentSelection;
    BOOL hasBackground = [MKSkinStore
        hasBackgroundImageForSystem:self.system.identifier];

    if (indexPath.section == 1) {
        cell.detailTextLabel.text = nil;
        cell.textLabel.text = NSLocalizedString(
            indexPath.row == 0 ? @"skins.import" : @"skins.importBackground",
            nil);
        cell.imageView.image = [UIImage systemImageNamed:
            indexPath.row == 0 ? @"square.and.arrow.down" : @"photo"];
        return cell;
    }
    cell.imageView.image = nil;
    if (indexPath.row == 0) {
        cell.textLabel.text = NSLocalizedString(@"skins.default", nil);
        cell.detailTextLabel.text =
            NSLocalizedString(@"skins.default.detail", nil);
        if ([selection isEqualToString:@"__default__"])
            cell.accessoryType = UITableViewCellAccessoryCheckmark;
        return cell;
    }
    NSInteger skinIndex = indexPath.row - 1;
    if (hasBackground && skinIndex == 0) {
        cell.textLabel.text =
            NSLocalizedString(@"skins.background", nil);
        cell.detailTextLabel.text =
            NSLocalizedString(@"skins.background.detail", nil);
        if ([selection isEqualToString:@"__background__"])
            cell.accessoryType = UITableViewCellAccessoryCheckmark;
        return cell;
    }
    if (hasBackground) skinIndex--;
    MKSkin *skin = self.skins[(NSUInteger)skinIndex];
    cell.textLabel.text = skin.name;
    NSMutableString *detail = [NSMutableString stringWithString:
        [self formatNameForSkin:skin]];
    if (skin.unsupportedInputCount)
        [detail appendFormat:@" · %@",
            [NSString stringWithFormat:
                NSLocalizedString(@"skins.unsupportedButtons", nil),
                (unsigned long)skin.unsupportedInputCount]];
    cell.detailTextLabel.text = detail;
    if ([selection isEqualToString:skin.identifier])
        cell.accessoryType = UITableViewCellAccessoryCheckmark;
    return cell;
}

- (void)tableView:(UITableView *)tableView
    didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1) {
        if (indexPath.row == 0) [self importTapped];
        else [self importBackgroundTapped];
        return;
    }
    BOOL hasBackground = [MKSkinStore
        hasBackgroundImageForSystem:self.system.identifier];
    NSString *selection = nil;
    if (indexPath.row == 0) {
        selection = @"__default__";
    } else {
        NSInteger skinIndex = indexPath.row - 1;
        if (hasBackground && skinIndex == 0) {
            selection = @"__background__";
        } else {
            if (hasBackground) skinIndex--;
            selection = self.skins[(NSUInteger)skinIndex].identifier;
        }
    }
    [MKSkinStore setSelection:selection forSystem:self.system.identifier];
    [self reload];
    if (self.onSelectionChanged) self.onSelectionChanged();
}

- (BOOL)tableView:(UITableView *)tableView
    canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section != 0 || indexPath.row == 0) return NO;
    BOOL hasBackground = [MKSkinStore
        hasBackgroundImageForSystem:self.system.identifier];
    return !(hasBackground && indexPath.row == 1);
}

- (void)tableView:(UITableView *)tableView
    commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
     forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete) return;
    BOOL hasBackground = [MKSkinStore
        hasBackgroundImageForSystem:self.system.identifier];
    NSInteger skinIndex = indexPath.row - 1 - (hasBackground ? 1 : 0);
    if (skinIndex < 0 || skinIndex >= (NSInteger)self.skins.count) return;
    MKSkin *skin = self.skins[(NSUInteger)skinIndex];
    UIAlertController *confirm = [UIAlertController
        alertControllerWithTitle:
            NSLocalizedString(@"skins.delete.title", nil)
        message:[NSString stringWithFormat:
            NSLocalizedString(@"skins.delete.message", nil), skin.name]
        preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [confirm addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                  style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.delete", nil)
                  style:UIAlertActionStyleDestructive
                handler:^(__unused UIAlertAction *action) {
                    [MKSkinStore deleteSkin:skin];
                    [weakSelf reload];
                    if (weakSelf.onSelectionChanged)
                        weakSelf.onSelectionChanged();
                }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

#pragma mark - Import

- (void)importTapped {
    // UTTypeData: .deltaskin/.manicskin/.cfg have no system type, and
    // the importer sniffs the content and explains failures.
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc]
            initForOpeningContentTypes:@[UTTypeData] asCopy:YES];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)importBackgroundTapped {
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc]
            initForOpeningContentTypes:@[UTTypeImage] asCopy:YES];
    picker.delegate = self;
    objc_setAssociatedObject(picker, MKSkinBackgroundPickerKey, @YES,
                             OBJC_ASSOCIATION_RETAIN);
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)showAlertWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:title message:message
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.ok", nil)
                  style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    if (objc_getAssociatedObject(controller, MKSkinBackgroundPickerKey)) {
        NSURL *dest = [MKSkinStore
            backgroundImageURLForSystem:self.system.identifier];
        [NSFileManager.defaultManager
            createDirectoryAtURL:dest.URLByDeletingLastPathComponent
            withIntermediateDirectories:YES attributes:nil error:nil];
        [NSFileManager.defaultManager removeItemAtURL:dest error:nil];
        NSError *error = nil;
        if (![NSFileManager.defaultManager copyItemAtURL:url
                                                   toURL:dest
                                                   error:&error]) {
            [self showAlertWithTitle:
                      NSLocalizedString(@"skins.importFailed", nil)
                             message:error.localizedDescription];
            return;
        }
        [MKSkinStore setSelection:@"__background__"
                        forSystem:self.system.identifier];
        [self reload];
        if (self.onSelectionChanged) self.onSelectionChanged();
        return;
    }

    NSError *error = nil;
    MKSkin *skin = [MKSkinStore importSkinAtURL:url
                                preferredSystem:self.system.identifier
                                          error:&error];
    if (!skin) {
        [self showAlertWithTitle:
                  NSLocalizedString(@"skins.importFailed", nil)
                         message:error.localizedDescription];
        return;
    }
    [self reload];
    if ([skin.systemIdentifiers containsObject:self.system.identifier]) {
        [MKSkinStore setSelection:skin.identifier
                        forSystem:self.system.identifier];
        [self reload];
        if (self.onSelectionChanged) self.onSelectionChanged();
        if (skin.unsupportedInputCount)
            [self showAlertWithTitle:skin.name
                             message:[NSString stringWithFormat:
                NSLocalizedString(@"skins.importedUnsupported", nil),
                (unsigned long)skin.unsupportedInputCount]];
    } else {
        // Imported, but for another system: say where to select it
        // instead of silently doing nothing here.
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (NSString *systemID in skin.systemIdentifiers) {
            MKSystem *system =
                [MKSystemRegistry systemWithIdentifier:systemID];
            [names addObject:system.displayName ?: systemID];
        }
        [self showAlertWithTitle:skin.name
                         message:[NSString stringWithFormat:
            NSLocalizedString(@"skins.importedOtherSystem", nil),
            [names componentsJoinedByString:@", "]]];
    }
}

@end

#pragma mark - System picker

@interface MKSkinSystemListViewController ()
@property (nonatomic, strong) NSArray<MKSystem *> *systems;
@end

@implementation MKSkinSystemListViewController

- (instancetype)init {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        self.title = NSLocalizedString(@"skins.title", nil);
        // Libretro systems only: 3DS and Wii U keep their own play
        // screens and layouts.
        NSMutableArray<MKSystem *> *systems = [NSMutableArray array];
        for (MKSystem *system in MKSystemRegistry.allSystems)
            if (system.backend == MKSystemBackendLibretro)
                [systems addObject:system];
        _systems = systems;
    }
    return self;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView
    numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.systems.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell =
        [tableView dequeueReusableCellWithIdentifier:@"system"];
    if (!cell)
        cell = [[UITableViewCell alloc]
            initWithStyle:UITableViewCellStyleValue1
          reuseIdentifier:@"system"];
    MKSystem *system = self.systems[(NSUInteger)indexPath.row];
    cell.textLabel.text = system.displayName;
    MKSkin *selected = [MKSkinStore selectedSkinForSystem:system.identifier];
    NSString *selection = [MKSkinStore selectionForSystem:system.identifier];
    cell.detailTextLabel.text = selected ? selected.name
        : [selection isEqualToString:@"__background__"]
            ? NSLocalizedString(@"skins.background", nil)
            : NSLocalizedString(@"skins.default", nil);
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView
    didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    MKSkinListViewController *list = [[MKSkinListViewController alloc]
        initWithSystem:self.systems[(NSUInteger)indexPath.row]];
    [self.navigationController pushViewController:list animated:YES];
}

@end
