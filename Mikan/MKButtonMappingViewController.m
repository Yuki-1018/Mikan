#import "MKButtonMappingViewController.h"
#import "MKPrefs.h"
#import "MKCore.h"
#import <GameController/GameController.h>

@interface MKButtonMappingViewController ()
    <UIAdaptivePresentationControllerDelegate>
@property (nonatomic, assign) MKButtonMappingMode mode;
@property (nonatomic, assign) BOOL finished;
/// 3DS button currently listening for a gamepad press (-2 = none).
@property (nonatomic, assign) NSInteger listeningButton;
@property (nonatomic, strong) UIAlertController *listeningSheet;
@end

@implementation MKButtonMappingViewController

- (instancetype)initWithMode:(MKButtonMappingMode)mode {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        _mode = mode;
        _listeningButton = -2;
        self.title = NSLocalizedString(
            mode == MKButtonMappingModeTouch ? @"mapping.touch.title"
                                             : @"mapping.controller.title",
            nil);
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
            initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                 target:self
                                 action:@selector(doneTapped)];
    }
    return self;
}

- (void)finishOnce {
    if (self.finished) return;
    self.finished = YES;
    [self stopListening];
    if (self.onFinish) self.onFinish();
}

- (void)doneTapped {
    if (self.navigationController.viewControllers.firstObject == self ||
        self.presentingViewController) {
        [self dismissViewControllerAnimated:YES
                                 completion:^{ [self finishOnce]; }];
    } else {
        [self.navigationController popViewControllerAnimated:YES];
        [self finishOnce];
    }
}

- (void)presentationControllerDidDismiss:
    (UIPresentationController *)presentationController {
    [self finishOnce];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    // Pushed from Settings and popped with Back: still an exit.
    if (self.isMovingFromParentViewController) [self finishOnce];
}

// MARK: Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView
    numberOfRowsInSection:(NSInteger)section {
    if (section == 1) return 1; // reset
    if (self.mode == MKButtonMappingModeTouch)
        return (NSInteger)MKPrefs.touchButtonSlots.count;
    // One row per 3DS button, plus the stick-swap toggle.
    return (NSInteger)MKPrefs.assignableButtons.count + 1;
}

- (NSString *)tableView:(UITableView *)tableView
    titleForFooterInSection:(NSInteger)section {
    if (section == 0)
        return NSLocalizedString(
            self.mode == MKButtonMappingModeTouch
                ? @"mapping.touch.footer"
                : @"mapping.controller.footer",
            nil);
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell =
        [tableView dequeueReusableCellWithIdentifier:@"mappingCell"];
    if (!cell) {
        cell = [[UITableViewCell alloc]
            initWithStyle:UITableViewCellStyleValue1
          reuseIdentifier:@"mappingCell"];
    }
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.textLabel.textColor = UIColor.labelColor;
    if (indexPath.section == 1) {
        cell.textLabel.text = NSLocalizedString(@"mapping.reset", nil);
        cell.textLabel.textColor = UIColor.systemRedColor;
        cell.detailTextLabel.text = nil;
        return cell;
    }
    if (self.mode == MKButtonMappingModeTouch) {
        NSString *slot = MKPrefs.touchButtonSlots[(NSUInteger)indexPath.row];
        NSInteger button = [MKPrefs touchButtonForSlot:slot];
        cell.textLabel.text = [self displayNameForSlot:slot];
        cell.detailTextLabel.text = [MKPrefs nameForButton:button];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (indexPath.row == (NSInteger)MKPrefs.assignableButtons.count) {
        cell.textLabel.text = NSLocalizedString(@"mapping.stickSwap", nil);
        cell.detailTextLabel.text = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *toggle = [UISwitch new];
        toggle.on = MKPrefs.controllerStickSwap;
        [toggle addTarget:self
                   action:@selector(stickSwapToggled:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        return cell;
    }
    NSInteger button =
        MKPrefs.assignableButtons[(NSUInteger)indexPath.row].integerValue;
    NSString *input = [MKPrefs controllerInputForButton:button];
    cell.textLabel.text = [MKPrefs nameForButton:button];
    cell.detailTextLabel.text = input
        ? [MKPrefs nameForControllerInput:input]
        : NSLocalizedString(@"mapping.none", nil);
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (NSString *)displayNameForSlot:(NSString *)slot {
    // D-pad directions read better as arrows; the rest are the
    // labels printed on the on-screen controls themselves.
    NSDictionary<NSString *, NSString *> *arrows = @{
        @"UP" : @"↑", @"DOWN" : @"↓", @"LEFT" : @"←", @"RIGHT" : @"→"};
    return arrows[slot] ?: slot;
}

- (void)stickSwapToggled:(UISwitch *)toggle {
    [MKPrefs setControllerStickSwap:toggle.on];
}

- (void)tableView:(UITableView *)tableView
    didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1) {
        if (self.mode == MKButtonMappingModeTouch)
            [MKPrefs resetTouchButtonMap];
        else
            [MKPrefs resetControllerButtonMap];
        [tableView reloadData];
        return;
    }
    if (self.mode == MKButtonMappingModeController) {
        if (indexPath.row ==
            (NSInteger)MKPrefs.assignableButtons.count)
            return; // stick-swap toggle row
        NSInteger button =
            MKPrefs.assignableButtons[(NSUInteger)indexPath.row].integerValue;
        [self startListeningForButton:button];
        return;
    }
    NSString *slot = MKPrefs.touchButtonSlots[(NSUInteger)indexPath.row];
    NSInteger current = [MKPrefs touchButtonForSlot:slot];
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:[self displayNameForSlot:slot]
                         message:nil
                  preferredStyle:UIAlertControllerStyleActionSheet];
    __weak MKButtonMappingViewController *weakSelf = self;
    NSMutableArray<NSNumber *> *choices =
        [MKPrefs.assignableButtons mutableCopy];
    [choices addObject:@(-1)]; // none / disabled
    for (NSNumber *choice in choices) {
        NSInteger button = choice.integerValue;
        NSString *title = [NSString
            stringWithFormat:@"%@%@",
                             button == current ? @"✓ " : @"　",
                             [MKPrefs nameForButton:button]];
        [sheet addAction:[UIAlertAction
            actionWithTitle:title
                      style:UIAlertActionStyleDefault
                    handler:^(__unused UIAlertAction *action) {
                        [MKPrefs setTouchButton:button forSlot:slot];
                        [weakSelf.tableView reloadData];
                    }]];
    }
    [sheet addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                  style:UIAlertActionStyleCancel
                handler:nil]];
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    sheet.popoverPresentationController.sourceView = cell ?: self.view;
    sheet.popoverPresentationController.sourceRect =
        cell ? cell.bounds : self.view.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

// MARK: Press-to-assign (external gamepad)

- (NSDictionary<NSString *, GCControllerButtonInput *> *)
    gamepadInputs:(GCExtendedGamepad *)pad {
    NSMutableDictionary *inputs = [@{
        @"A" : pad.buttonA, @"B" : pad.buttonB,
        @"X" : pad.buttonX, @"Y" : pad.buttonY,
        @"L" : pad.leftShoulder, @"R" : pad.rightShoulder,
        @"ZL" : pad.leftTrigger, @"ZR" : pad.rightTrigger,
        @"dpadUp" : pad.dpad.up, @"dpadDown" : pad.dpad.down,
        @"dpadLeft" : pad.dpad.left, @"dpadRight" : pad.dpad.right,
    } mutableCopy];
    if (@available(iOS 15.0, *)) {
        if (pad.buttonMenu) inputs[@"menu"] = pad.buttonMenu;
        if (pad.buttonOptions) inputs[@"options"] = pad.buttonOptions;
    }
    return inputs;
}

- (void)startListeningForButton:(NSInteger)button {
    [self stopListening];
    self.listeningButton = button;
    GCExtendedGamepad *pad =
        GCController.controllers.firstObject.extendedGamepad;
    BOOL connected = pad != nil;
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:[MKPrefs nameForButton:button]
                         message:NSLocalizedString(
                             connected ? @"mapping.pressButton"
                                       : @"mapping.noController",
                             nil)
                  preferredStyle:UIAlertControllerStyleActionSheet];
    __weak MKButtonMappingViewController *weakSelf = self;
    [sheet addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"mapping.unassign", nil)
                  style:UIAlertActionStyleDestructive
                handler:^(__unused UIAlertAction *action) {
                    [weakSelf unassignButton:button];
                }]];
    [sheet addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                  style:UIAlertActionStyleCancel
                handler:^(__unused UIAlertAction *action) {
                    [weakSelf stopListening];
                }]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect =
        CGRectMake(CGRectGetMidX(self.view.bounds),
                   CGRectGetMidY(self.view.bounds), 1, 1);
    self.listeningSheet = sheet;
    [self presentViewController:sheet animated:YES completion:nil];
    if (!connected) return;
    // Capture the next physical press. These handlers replace the
    // play screen's while listening; finishOnce -> onFinish makes
    // the play screen rebind (or, from Settings, they are cleared
    // in stopListening).
    NSDictionary<NSString *, GCControllerButtonInput *> *inputs =
        [self gamepadInputs:pad];
    for (NSString *inputID in inputs) {
        inputs[inputID].pressedChangedHandler =
            ^(GCControllerButtonInput *input, float value, BOOL pressed) {
                if (!pressed) return;
                dispatch_async(dispatch_get_main_queue(), ^{
                    MKButtonMappingViewController *self_ = weakSelf;
                    if (!self_ || self_.listeningButton < 0) return;
                    [MKPrefs setControllerButton:self_.listeningButton
                                        forInput:inputID];
                    [self_ stopListening];
                    [self_.listeningSheet
                        dismissViewControllerAnimated:YES completion:nil];
                    self_.listeningSheet = nil;
                    [self_.tableView reloadData];
                });
            };
    }
}

- (void)unassignButton:(NSInteger)button {
    // Every physical input sending this button stops sending it.
    for (NSString *input in MKPrefs.controllerInputs)
        if ([MKPrefs controllerButtonForInput:input] == button)
            [MKPrefs setControllerButton:-1 forInput:input];
    [self stopListening];
    [self.tableView reloadData];
}

- (void)stopListening {
    self.listeningButton = -2;
    GCExtendedGamepad *pad =
        GCController.controllers.firstObject.extendedGamepad;
    if (!pad) return;
    for (GCControllerButtonInput *input in [self gamepadInputs:pad].allValues)
        input.pressedChangedHandler = nil;
}

@end
