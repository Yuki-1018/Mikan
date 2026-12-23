#import "MKButtonMappingViewController.h"
#import "MKPrefs.h"
#import "MKCore.h"
#import <GameController/GameController.h>

@interface MKButtonMappingViewController ()
    <UIAdaptivePresentationControllerDelegate>
@property (nonatomic, assign) MKButtonMappingMode mode;
@property (nonatomic, copy) NSString *systemIdentifier;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, assign) BOOL finished;
/// Game button currently listening for a physical press (-2 = none).
@property (nonatomic, assign) NSInteger listeningTarget;
@property (nonatomic, strong) UILabel *guideLabel;
@end

@implementation MKButtonMappingViewController

- (instancetype)initWithMode:(MKButtonMappingMode)mode {
    return [self initWithMode:mode
           systemIdentifier:@"3ds"
                displayName:@"Nintendo 3DS"];
}

- (instancetype)initWithMode:(MKButtonMappingMode)mode
          systemIdentifier:(NSString *)systemIdentifier
               displayName:(NSString *)displayName {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        _mode = mode;
        _systemIdentifier = [systemIdentifier copy];
        _displayName = [displayName copy];
        _listeningTarget = -2;
        NSString *base = NSLocalizedString(
            mode == MKButtonMappingModeTouch ? @"mapping.touch.title"
            : mode == MKButtonMappingModeKeyboard
                ? @"mapping.keyboard.title"
                : @"mapping.controller.title",
            nil);
        self.title = [systemIdentifier isEqualToString:@"3ds"]
            ? base
            : [NSString stringWithFormat:@"%@ — %@", displayName, base];
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
            initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                 target:self
                                 action:@selector(doneTapped)];
    }
    return self;
}

- (MKInputKind)inputKind {
    return self.mode == MKButtonMappingModeKeyboard
        ? MKInputKindKeyboard : MKInputKindController;
}

- (NSArray<NSNumber *> *)targets {
    return [MKPrefs inputTargetsForSystem:self.systemIdentifier];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    // Beginner guidance stays visible above the list; while
    // listening it turns into the "press now" prompt. It is a
    // table header (not an alert) so keyboard presses still reach
    // this view controller as first responder.
    UILabel *guide = [UILabel new];
    guide.numberOfLines = 0;
    guide.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    guide.textColor = UIColor.secondaryLabelColor;
    self.guideLabel = guide;
    [self updateGuide];
    [NSNotificationCenter.defaultCenter addObserver:self
        selector:@selector(controllerConnectedWhileListening:)
        name:GCControllerDidConnectNotification object:nil];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat width = self.tableView.bounds.size.width;
    if (width < 1) return;
    CGSize fit = [self.guideLabel sizeThatFits:
        CGSizeMake(width - 40, CGFLOAT_MAX)];
    CGRect frame = CGRectMake(20, 8, width - 40, ceil(fit.height));
    if (!CGRectEqualToRect(self.guideLabel.frame, frame)) {
        self.guideLabel.frame = frame;
        UIView *header = [[UIView alloc] initWithFrame:
            CGRectMake(0, 0, width, ceil(fit.height) + 16)];
        [header addSubview:self.guideLabel];
        self.tableView.tableHeaderView = header;
    }
}

- (void)updateGuide {
    if (self.listeningTarget >= 0) {
        NSString *button = [MKPrefs nameForInputTarget:self.listeningTarget
                                                system:self.systemIdentifier];
        BOOL noPad = self.mode == MKButtonMappingModeController &&
                     GCController.controllers.count == 0;
        self.guideLabel.text = NSLocalizedString(
            noPad ? @"mapping.noController"
            : self.mode == MKButtonMappingModeKeyboard
                ? @"mapping.pressKey"
                : @"mapping.pressButton", nil);
        if (!noPad)
            self.guideLabel.text = [NSString stringWithFormat:@"%@: %@",
                button, self.guideLabel.text];
        self.guideLabel.textColor = UIColor.labelColor;
    } else {
        self.guideLabel.text = NSLocalizedString(
            self.mode == MKButtonMappingModeTouch &&
                    [self.systemIdentifier isEqualToString:@"3ds"]
                ? @"mapping.guide.touch"
            : self.mode == MKButtonMappingModeTouch
                ? @"mapping.guide.touchGeneric"
            : self.mode == MKButtonMappingModeKeyboard
                ? @"mapping.guide.keyboard"
                : @"mapping.guide.controller", nil);
        self.guideLabel.textColor = UIColor.secondaryLabelColor;
    }
    [self.view setNeedsLayout];
}

- (BOOL)canBecomeFirstResponder { return YES; }

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.mode == MKButtonMappingModeKeyboard)
        [self becomeFirstResponder];
}

- (void)finishOnce {
    if (self.finished) return;
    self.finished = YES;
    [self stopListening];
    [NSNotificationCenter.defaultCenter removeObserver:self];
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

/// Toggle rows under the button list (controller mode only):
/// stick swap where the system has sticks, JP/US swap where it
/// has A/B face buttons.
- (NSArray<NSString *> *)toggleIDs {
    if (self.mode != MKButtonMappingModeController) return @[];
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    if ([MKPrefs systemHasAnalogSticks:self.systemIdentifier])
        [ids addObject:@"stickSwap"];
    if ([MKPrefs systemSupportsSwapAB:self.systemIdentifier])
        [ids addObject:@"swapAB"];
    return ids;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView
    numberOfRowsInSection:(NSInteger)section {
    if (section == 1) return 1; // reset
    if (self.mode == MKButtonMappingModeTouch)
        return [self.systemIdentifier isEqualToString:@"3ds"]
            ? (NSInteger)MKPrefs.touchButtonSlots.count
            :
            (NSInteger)[MKPrefs touchSlotsForSystem:self.systemIdentifier].count;
    return (NSInteger)self.targets.count + (NSInteger)self.toggleIDs.count;
}

- (NSString *)tableView:(UITableView *)tableView
    titleForFooterInSection:(NSInteger)section {
    if (section == 0)
        return NSLocalizedString(
            self.mode == MKButtonMappingModeTouch &&
                    [self.systemIdentifier isEqualToString:@"3ds"]
                ? @"mapping.touch.footer"
            : self.mode == MKButtonMappingModeTouch
                ? @"mapping.touch.footerGeneric"
            : self.mode == MKButtonMappingModeKeyboard
                ? @"mapping.keyboard.footer"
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
    if (self.mode == MKButtonMappingModeTouch &&
        ![self.systemIdentifier isEqualToString:@"3ds"]) {
        NSInteger slot = [MKPrefs touchSlotsForSystem:self.systemIdentifier]
            [(NSUInteger)indexPath.row].integerValue;
        NSInteger mapped = [MKPrefs touchTargetForSlot:slot
                                                system:self.systemIdentifier];
        cell.textLabel.text = [MKPrefs nameForInputTarget:slot
                                                   system:self.systemIdentifier];
        cell.detailTextLabel.text = mapped >= 0
            ? [MKPrefs nameForInputTarget:mapped system:self.systemIdentifier]
            : NSLocalizedString(@"mapping.none", nil);
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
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
    if (indexPath.row >= (NSInteger)self.targets.count) {
        NSString *toggleID =
            self.toggleIDs[(NSUInteger)(indexPath.row -
                                        (NSInteger)self.targets.count)];
        BOOL stick = [toggleID isEqualToString:@"stickSwap"];
        cell.textLabel.text = NSLocalizedString(
            stick ? @"mapping.stickSwap" : @"mapping.swapAB", nil);
        cell.detailTextLabel.text = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *toggle = [UISwitch new];
        toggle.on = stick
            ? [MKPrefs stickSwapForSystem:self.systemIdentifier]
            : [MKPrefs swapABForSystem:self.systemIdentifier];
        toggle.tag = stick ? 1 : 2;
        [toggle addTarget:self
                   action:@selector(toggleChanged:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        return cell;
    }
    NSInteger target = self.targets[(NSUInteger)indexPath.row].integerValue;
    NSArray<NSString *> *inputs = [MKPrefs inputsForTarget:target
                                                    system:self.systemIdentifier
                                                      kind:self.inputKind];
    cell.textLabel.text = [MKPrefs nameForInputTarget:target
                                               system:self.systemIdentifier];
    if (self.listeningTarget == target) {
        cell.detailTextLabel.text =
            NSLocalizedString(@"mapping.listening", nil);
    } else {
        if (inputs.count) {
            NSMutableArray<NSString *> *names = [NSMutableArray array];
            for (NSString *input in inputs)
                [names addObject:[MKPrefs nameForPhysicalInput:input
                                                          kind:self.inputKind]];
            cell.detailTextLabel.text = [names componentsJoinedByString:@" + "];
        } else {
            cell.detailTextLabel.text =
                NSLocalizedString(@"mapping.none", nil);
        }
    }
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (NSString *)displayNameForSlot:(NSString *)slot {
    NSDictionary<NSString *, NSString *> *arrows = @{
        @"UP" : @"↑", @"DOWN" : @"↓", @"LEFT" : @"←", @"RIGHT" : @"→"};
    return arrows[slot] ?: slot;
}

- (void)toggleChanged:(UISwitch *)toggle {
    if (toggle.tag == 1)
        [MKPrefs setStickSwap:toggle.on forSystem:self.systemIdentifier];
    else
        [MKPrefs setSwapAB:toggle.on forSystem:self.systemIdentifier];
}

- (void)tableView:(UITableView *)tableView
    didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1) {
        [self confirmReset];
        return;
    }
    if (self.mode != MKButtonMappingModeTouch) {
        if (indexPath.row >= (NSInteger)self.targets.count) return;
        NSInteger target =
            self.targets[(NSUInteger)indexPath.row].integerValue;
        if (self.listeningTarget == target) {
            [self stopListening];
            [self updateGuide];
            [tableView reloadData];
            return;
        }
        [self startListeningForTarget:target];
        return;
    }
    BOOL is3DS = [self.systemIdentifier isEqualToString:@"3ds"];
    NSString *slot = is3DS
        ? MKPrefs.touchButtonSlots[(NSUInteger)indexPath.row] : nil;
    NSInteger slotTarget = is3DS ? -1
        : [MKPrefs touchSlotsForSystem:self.systemIdentifier]
              [(NSUInteger)indexPath.row].integerValue;
    NSInteger current = is3DS ? [MKPrefs touchButtonForSlot:slot]
        : [MKPrefs touchTargetForSlot:slotTarget system:self.systemIdentifier];
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:is3DS ? [self displayNameForSlot:slot]
            : [MKPrefs nameForInputTarget:slotTarget
                                   system:self.systemIdentifier]
                         message:nil
                  preferredStyle:UIAlertControllerStyleActionSheet];
    __weak MKButtonMappingViewController *weakSelf = self;
    NSMutableArray<NSNumber *> *choices = is3DS
        ? [MKPrefs.assignableButtons mutableCopy]
        : [self.targets mutableCopy];
    [choices addObject:@(-1)]; // none / disabled
    for (NSNumber *choice in choices) {
        NSInteger button = choice.integerValue;
        NSString *title = [NSString
            stringWithFormat:@"%@%@",
                             button == current ? @"✓ " : @"　",
                             is3DS ? [MKPrefs nameForButton:button]
                                   : (button >= 0
                                       ? [MKPrefs nameForInputTarget:button
                                                              system:self.systemIdentifier]
                                       : NSLocalizedString(@"mapping.none", nil))];
        [sheet addAction:[UIAlertAction
            actionWithTitle:title
                      style:UIAlertActionStyleDefault
                    handler:^(__unused UIAlertAction *action) {
                        if (is3DS)
                            [MKPrefs setTouchButton:button forSlot:slot];
                        else
                            [MKPrefs setTouchTarget:button forSlot:slotTarget
                                             system:weakSelf.systemIdentifier];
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

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
    trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.mode == MKButtonMappingModeTouch || indexPath.section != 0 ||
        indexPath.row >= (NSInteger)self.targets.count)
        return nil;
    NSInteger target = self.targets[(NSUInteger)indexPath.row].integerValue;
    __weak MKButtonMappingViewController *weakSelf = self;
    UIContextualAction *unassign = [UIContextualAction
        contextualActionWithStyle:UIContextualActionStyleDestructive
                            title:NSLocalizedString(@"mapping.unassign", nil)
                          handler:^(__unused UIContextualAction *action,
                                    __unused UIView *sourceView,
                                    void (^completion)(BOOL)) {
        MKButtonMappingViewController *self_ = weakSelf;
        if (self_) {
            // Every physical input sending this button stops.
            for (NSString *input in
                 [MKPrefs physicalInputsForKind:self_.inputKind])
                if ([MKPrefs targetForInput:input
                                     system:self_.systemIdentifier
                                       kind:self_.inputKind] == target)
                    [MKPrefs setTarget:-1 forInput:input
                                system:self_.systemIdentifier
                                  kind:self_.inputKind];
            [self_ stopListening];
            [self_ updateGuide];
            [self_.tableView reloadData];
        }
        completion(YES);
    }];
    return [UISwipeActionsConfiguration
        configurationWithActions:@[unassign]];
}

- (void)confirmReset {
    __weak MKButtonMappingViewController *weakSelf = self;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:NSLocalizedString(@"mapping.reset", nil)
                         message:NSLocalizedString(@"mapping.reset.confirm", nil)
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"mapping.reset", nil)
                  style:UIAlertActionStyleDestructive
                handler:^(__unused UIAlertAction *action) {
                    MKButtonMappingViewController *self_ = weakSelf;
                    if (!self_) return;
                    if (self_.mode == MKButtonMappingModeTouch &&
                        [self_.systemIdentifier isEqualToString:@"3ds"])
                        [MKPrefs resetTouchButtonMap];
                    else if (self_.mode == MKButtonMappingModeTouch)
                        [MKPrefs resetTouchMapForSystem:self_.systemIdentifier];
                    else
                        [MKPrefs resetInputMapForSystem:self_.systemIdentifier
                                                   kind:self_.inputKind];
                    [self_ stopListening];
                    [self_ updateGuide];
                    [self_.tableView reloadData];
                }]];
    [alert addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                  style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

// MARK: Press-to-assign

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
    if (pad.buttonMenu) inputs[@"menu"] = pad.buttonMenu;
    if (pad.buttonOptions) inputs[@"options"] = pad.buttonOptions;
    if (pad.buttonHome) inputs[@"home"] = pad.buttonHome;
    if (pad.leftThumbstickButton) inputs[@"L3"] = pad.leftThumbstickButton;
    if (pad.rightThumbstickButton) inputs[@"R3"] = pad.rightThumbstickButton;
    return inputs;
}

- (void)startListeningForTarget:(NSInteger)target {
    [self stopListening];
    self.listeningTarget = target;
    [self updateGuide];
    [self.tableView reloadData];
    if (self.mode == MKButtonMappingModeKeyboard) {
        [self becomeFirstResponder];
        return;
    }
    for (GCController *controller in GCController.controllers)
        [self bindController:controller];
}

- (void)controllerConnectedWhileListening:(NSNotification *)note {
    if (self.listeningTarget < 0 ||
        self.mode != MKButtonMappingModeController) return;
    [self bindController:note.object];
    [self updateGuide];
}

- (void)bindController:(GCController *)controller {
    GCExtendedGamepad *pad = controller.extendedGamepad;
    if (!pad) return;
    __weak MKButtonMappingViewController *weakSelf = self;
    NSDictionary<NSString *, GCControllerButtonInput *> *inputs =
        [self gamepadInputs:pad];
    for (NSString *inputID in inputs) {
        inputs[inputID].pressedChangedHandler =
            ^(GCControllerButtonInput *input, float value, BOOL pressed) {
                if (!pressed) return;
                dispatch_async(dispatch_get_main_queue(), ^{
                    [weakSelf capturedInput:inputID];
                });
            };
    }
    // Stick directions: a firm push past the threshold assigns
    // that direction (the dominant axis wins).
    pad.leftThumbstick.valueChangedHandler =
        ^(GCControllerDirectionPad *dpad, float x, float y) {
            NSString *inputID = [MKButtonMappingViewController
                stickInputForX:x y:y prefix:@"leftStick"];
            if (inputID)
                dispatch_async(dispatch_get_main_queue(), ^{
                    [weakSelf capturedInput:inputID];
                });
        };
    pad.rightThumbstick.valueChangedHandler =
        ^(GCControllerDirectionPad *dpad, float x, float y) {
            NSString *inputID = [MKButtonMappingViewController
                stickInputForX:x y:y prefix:@"rightStick"];
            if (inputID)
                dispatch_async(dispatch_get_main_queue(), ^{
                    [weakSelf capturedInput:inputID];
                });
        };
}

+ (NSString *)stickInputForX:(float)x y:(float)y prefix:(NSString *)prefix {
    const float threshold = 0.6f;
    if (fabsf(x) < threshold && fabsf(y) < threshold) return nil;
    if (fabsf(x) >= fabsf(y))
        return [prefix stringByAppendingString:x > 0 ? @"Right" : @"Left"];
    return [prefix stringByAppendingString:y > 0 ? @"Up" : @"Down"];
}

- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    if (self.mode != MKButtonMappingModeKeyboard ||
        self.listeningTarget < 0) {
        [super pressesBegan:presses withEvent:event];
        return;
    }
    for (UIPress *press in presses) {
        if (!press.key) continue;
        NSInteger hid = press.key.keyCode;
        if (hid == UIKeyboardHIDUsageKeyboardEscape) {
            [self stopListening];
            [self updateGuide];
            [self.tableView reloadData];
            return;
        }
        [self capturedInput:@(hid).stringValue];
        return;
    }
}

/// A physical control was pressed while listening. If it already
/// sends a different game button, that is a conflict: offer to
/// swap the two assignments, replace (the other button loses this
/// control), or cancel — never steal silently.
- (void)capturedInput:(NSString *)inputID {
    NSInteger target = self.listeningTarget;
    if (target < 0) return;
    [self stopListening];
    NSString *system = self.systemIdentifier;
    MKInputKind kind = self.inputKind;
    NSInteger existing = [MKPrefs targetForInput:inputID system:system kind:kind];
    if (existing < 0 || existing == target) {
        [MKPrefs setTarget:target forInput:inputID system:system kind:kind];
        [self updateGuide];
        [self.tableView reloadData];
        return;
    }
    NSString *inputName = [MKPrefs nameForPhysicalInput:inputID kind:kind];
    NSString *existingName = [MKPrefs nameForInputTarget:existing system:system];
    NSString *targetName = [MKPrefs nameForInputTarget:target system:system];
    NSString *previousInput = [MKPrefs inputForTarget:target
                                                system:system kind:kind];
    __weak MKButtonMappingViewController *weakSelf = self;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:NSLocalizedString(@"mapping.conflict.title", nil)
                         message:[NSString stringWithFormat:
                             NSLocalizedString(@"mapping.conflict.message", nil),
                             inputName, existingName, targetName]
                  preferredStyle:UIAlertControllerStyleAlert];
    if (previousInput && ![previousInput isEqualToString:inputID]) {
        [alert addAction:[UIAlertAction
            actionWithTitle:[NSString stringWithFormat:
                NSLocalizedString(@"mapping.conflict.swap", nil),
                existingName, targetName]
                      style:UIAlertActionStyleDefault
                    handler:^(__unused UIAlertAction *action) {
                        [MKPrefs setTarget:existing forInput:previousInput
                                    system:system kind:kind];
                        [MKPrefs setTarget:target forInput:inputID
                                    system:system kind:kind];
                        [weakSelf updateGuide];
                        [weakSelf.tableView reloadData];
                    }]];
    }
    [alert addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"mapping.conflict.replace", nil)
                  style:UIAlertActionStyleDestructive
                handler:^(__unused UIAlertAction *action) {
                    [MKPrefs setTarget:target forInput:inputID
                                system:system kind:kind];
                    [weakSelf updateGuide];
                    [weakSelf.tableView reloadData];
                }]];
    [alert addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                  style:UIAlertActionStyleCancel
                handler:^(__unused UIAlertAction *action) {
                    [weakSelf updateGuide];
                    [weakSelf.tableView reloadData];
                }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)stopListening {
    self.listeningTarget = -2;
    if (self.mode != MKButtonMappingModeController) return;
    // These handlers replaced the play screen's while listening;
    // onFinish makes the play screen rebind. From Settings there
    // is nothing to rebind, so clearing is correct there too.
    for (GCController *controller in GCController.controllers) {
        GCExtendedGamepad *pad = controller.extendedGamepad;
        if (!pad) continue;
        for (GCControllerButtonInput *input in
             [self gamepadInputs:pad].allValues)
            input.pressedChangedHandler = nil;
        pad.leftThumbstick.valueChangedHandler = nil;
        pad.rightThumbstick.valueChangedHandler = nil;
        pad.valueChangedHandler = nil;
    }
}

@end
