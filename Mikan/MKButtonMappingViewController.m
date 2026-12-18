#import "MKButtonMappingViewController.h"
#import "MKPrefs.h"
#import "MKCore.h"

@interface MKButtonMappingViewController ()
    <UIAdaptivePresentationControllerDelegate>
@property (nonatomic, assign) MKButtonMappingMode mode;
@property (nonatomic, assign) BOOL finished;
@end

@implementation MKButtonMappingViewController

- (instancetype)initWithMode:(MKButtonMappingMode)mode {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        _mode = mode;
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
    return (NSInteger)MKPrefs.touchButtonSlots.count;
}

- (NSString *)tableView:(UITableView *)tableView
    titleForFooterInSection:(NSInteger)section {
    if (section == 0)
        return NSLocalizedString(@"mapping.touch.footer", nil);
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
    cell.textLabel.textColor = UIColor.labelColor;
    if (indexPath.section == 1) {
        cell.textLabel.text = NSLocalizedString(@"mapping.reset", nil);
        cell.textLabel.textColor = UIColor.systemRedColor;
        cell.detailTextLabel.text = nil;
        return cell;
    }
    NSString *slot = MKPrefs.touchButtonSlots[(NSUInteger)indexPath.row];
    NSInteger button = [MKPrefs touchButtonForSlot:slot];
    cell.textLabel.text = [self displayNameForSlot:slot];
    cell.detailTextLabel.text = [MKPrefs nameForButton:button];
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

- (void)tableView:(UITableView *)tableView
    didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1) {
        [MKPrefs resetTouchButtonMap];
        [tableView reloadData];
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

@end
