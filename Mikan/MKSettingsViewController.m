#import "MKSettingsViewController.h"
#import "MKLibrary.h"
#import "MKCore.h"
#import "MKPlayViewController.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface MKSettingsViewController () <UIDocumentPickerDelegate>
@property (nonatomic, strong) NSTimer *roomStatusTimer;
@property (nonatomic, strong) id roomErrorObserver;
@property (nonatomic, strong) NSString *lastRoomStatusText;
@property (nonatomic, assign) MKRoomState lastRoomState;
- (NSString *)roomStatusText;
- (void)refreshRoomSection;
- (void)refreshRoomSectionIfChanged;
@end

@implementation MKSettingsViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = NSLocalizedString(@"tab.settings", nil);
    self.navigationController.navigationBar.prefersLargeTitles = YES;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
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
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 5; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 2 : (section == 1 ? 1 : (section == 3 ? 6 : (section == 4 ? 2 : 5)));
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return @[NSLocalizedString(@"settings.systemFiles", nil),
             NSLocalizedString(@"settings.autoSave", nil),
             NSLocalizedString(@"settings.room", nil),
             NSLocalizedString(@"settings.online", nil),
             NSLocalizedString(@"settings.about", nil)][(NSUInteger)section];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return NSLocalizedString(@"settings.keys.footer", nil);
    }
    if (section == 1) {
        return NSLocalizedString(@"settings.autoSave.footer", nil);
    }
    if (section == 2) {
        return NSLocalizedString(@"settings.room.footer", nil);
    }
    if (section == 3) {
        return NSLocalizedString(@"settings.online.footer", nil);
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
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
    cell.imageView.image = nil;
    if (indexPath.section == 0 && indexPath.row == 0) {
        cell.textLabel.text = @"aes_keys.txt";
        cell.detailTextLabel.text = MKLibrary.sharedLibrary.hasAESKeys ? NSLocalizedString(@"settings.keys.imported", nil) : NSLocalizedString(@"settings.keys.notImported", nil);
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (indexPath.section == 0) {
        cell.textLabel.text = NSLocalizedString(@"settings.openInFiles", nil);
        cell.detailTextLabel.text = nil;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (indexPath.section == 1) {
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
    } else if (indexPath.section == 2) {
        [self configureRoomCell:cell row:indexPath.row];
    } else if (indexPath.section == 3) {
        [self configureOnlineCell:cell row:indexPath.row];
    } else if (indexPath.section == 4 && indexPath.row == 1) {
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

- (void)autoSaveToggled:(UISwitch *)toggle {
    [NSUserDefaults.standardUserDefaults setBool:toggle.on forKey:@"MKAutoStateSave"];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0 && indexPath.row == 0) {
        UIDocumentPickerViewController *picker =
            [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypePlainText, UTTypeData]
                                                                         asCopy:YES];
        picker.delegate = self;
        [self presentViewController:picker animated:YES completion:nil];
    } else if (indexPath.section == 0 && indexPath.row == 1) {
        // Open this app's Documents folder in the Files app.
        NSURL *docs = MKLibrary.sharedLibrary.documentsDirectory;
        NSString *path = [docs.path stringByAddingPercentEncodingWithAllowedCharacters:
            NSCharacterSet.URLPathAllowedCharacterSet];
        NSURL *url = [NSURL URLWithString:[@"shareddocuments://" stringByAppendingString:path]];
        [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
    } else if (indexPath.section == 2) {
        [self roomRowSelected:indexPath.row];
    } else if (indexPath.section == 3) {
        [self onlineRowSelected:indexPath.row];
    } else if (indexPath.section == 4 && indexPath.row == 1) {
        UIViewController *vc = [UIViewController new];
        vc.title = NSLocalizedString(@"settings.licenses", nil);
        vc.view.backgroundColor = UIColor.systemBackgroundColor;
        UITextView *text = [[UITextView alloc] initWithFrame:vc.view.bounds];
        text.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        text.editable = NO;
        text.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        NSURL *notices = [NSBundle.mainBundle URLForResource:@"THIRD_PARTY_NOTICES"
                                               withExtension:@"md"];
        text.text = notices
            ? [NSString stringWithContentsOfURL:notices
                                       encoding:NSUTF8StringEncoding
                                          error:nil]
            : @"GPLv3+";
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

- (void)refreshRoomSection {
    self.lastRoomStatusText = [self roomStatusText];
    self.lastRoomState = MKCoreSession.sharedSession.roomState;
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
                                    @"room.leave", @"room.status"];
    cell.textLabel.text = NSLocalizedString(titles[(NSUInteger)row], nil);
    cell.detailTextLabel.text = nil;
    if (row == 0) {
        cell.textLabel.enabled = YES;
        cell.detailTextLabel.text = MKCoreSession.roomUsername;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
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
                          message:nil
                      placeholder:@"Mikan3D"
                          initial:MKCoreSession.roomUsername
                          handler:^(NSString *text) {
                              [MKCoreSession setRoomUsername:text];
                              [weakSelf refreshRoomSection];
                          }];
    } else if (row == 1) {
        NSString *error = nil;
        BOOL ok = [MKCoreSession.sharedSession
            hostRoomWithName:[NSString stringWithFormat:@"%@ (Mikan3D)",
                                                        MKCoreSession.roomUsername]
                        port:24872
                  maxPlayers:16
                       error:&error];
        if (!ok) {
            [self showAlertWithTitle:NSLocalizedString(@"room.host", nil)
                             message:error];
        }
        [self refreshRoomSection];
    } else if (row == 2) {
        [self promptTextWithTitle:NSLocalizedString(@"room.join", nil)
                          message:NSLocalizedString(@"room.join.message", nil)
                      placeholder:@"192.168.1.10"
                          initial:[NSUserDefaults.standardUserDefaults
                                      stringForKey:@"MKRoomLastAddress"]
                          handler:^(NSString *text) {
                              [NSUserDefaults.standardUserDefaults
                                  setObject:text forKey:@"MKRoomLastAddress"];
                              NSString *error = nil;
                              BOOL ok = [MKCoreSession.sharedSession
                                  joinRoomAtAddress:text port:24872 error:&error];
                              if (!ok) {
                                  [weakSelf showAlertWithTitle:
                                                NSLocalizedString(@"room.join", nil)
                                                       message:error];
                              }
                              [weakSelf refreshRoomSection];
                          }];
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
    NSArray<NSNumber *> *installed = MKCoreSession.systemTitlesInstalled;
    if (row == 3 || row == 4) {
        cell.textLabel.text = NSLocalizedString(
            row == 3 ? @"online.articOld" : @"online.articNew", nil);
        cell.detailTextLabel.text =
            installed[(NSUInteger)(row - 3)].boolValue
                ? NSLocalizedString(@"online.installed", nil)
                : NSLocalizedString(@"online.notInstalled", nil);
    } else {
        cell.textLabel.text = NSLocalizedString(@"online.homeMenu", nil);
        cell.detailTextLabel.text = nil;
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
        [self promptTextWithTitle:NSLocalizedString(
                                      new3DS ? @"online.articNew" : @"online.articOld", nil)
                          message:NSLocalizedString(@"online.artic.message", nil)
                      placeholder:@"192.168.1.10"
                          initial:[NSUserDefaults.standardUserDefaults
                                      stringForKey:@"MKArticLastAddress"]
                          handler:^(NSString *text) {
                              [NSUserDefaults.standardUserDefaults
                                  setObject:text forKey:@"MKArticLastAddress"];
                              NSString *path = [MKCoreSession
                                  articSetupPathForAddress:text new3DS:new3DS];
                              MKPlayViewController *play =
                                  [[MKPlayViewController alloc] initWithBootPath:path];
                              [weakSelf presentViewController:play
                                                     animated:YES
                                                   completion:nil];
                          }];
    } else if (row == 5) {
        NSArray<NSString *> *regions = @[@"JPN", @"USA", @"EUR", @"AUS",
                                         @"CHN", @"KOR", @"TWN"];
        BOOL anyRegion = NO;
        for (NSInteger i = 0; i < (NSInteger)regions.count; i++)
            if ([MKCoreSession homeMenuPathForRegion:i]) anyRegion = YES;
        UIAlertController *sheet = [UIAlertController
            alertControllerWithTitle:NSLocalizedString(@"online.homeMenu", nil)
                             message:anyRegion ? nil
                                               : [self systemFileIssuesDetailText]
                      preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSInteger i = 0; i < (NSInteger)regions.count; i++) {
            NSString *path = [MKCoreSession homeMenuPathForRegion:i];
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
            action.enabled = path != nil;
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
    }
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
