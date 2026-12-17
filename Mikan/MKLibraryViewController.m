#import "MKLibraryViewController.h"
#import "MKLibrary.h"
#import "MKCore.h"
#import "MKPlayViewController.h"
#import "MKWelcomeViewController.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface MKLibraryViewController () <UIDocumentPickerDelegate>
@property (nonatomic, copy) NSArray<NSURL *> *games;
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
            if ([ext isEqualToString:@"cia"] || [ext isEqualToString:@"bcia"]) {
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
    dispatch_once(&once, ^{ iconCache = [NSCache new]; });
    UIImage *icon = [iconCache objectForKey:url.path];
    cell.imageView.image = icon;
    cell.imageView.layer.cornerRadius = 8;
    cell.imageView.clipsToBounds = YES;
    if (!icon) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            UIImage *loaded = [MKCoreSession iconForGameURL:url];
            if (!loaded) return;
            [iconCache setObject:loaded forKey:url.path];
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
    UIContextualAction *delete =
        [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                title:NSLocalizedString(@"common.delete", nil)
                                              handler:^(UIContextualAction *action,
                                                        UIView *sourceView,
                                                        void (^completion)(BOOL)) {
            NSError *error = nil;
            BOOL ok = [MKLibrary.sharedLibrary removeGameFileAtURL:url error:&error];
            [self reload];
            completion(ok);
        }];
    return [UISwipeActionsConfiguration configurationWithActions:@[delete]];
}

@end
