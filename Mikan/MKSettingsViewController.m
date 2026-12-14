#import "MKSettingsViewController.h"
#import "MKLibrary.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface MKSettingsViewController () <UIDocumentPickerDelegate>
@end

@implementation MKSettingsViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"設定";
    self.navigationController.navigationBar.prefersLargeTitles = YES;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 2 : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return @[@"システムファイル", @"このアプリについて"][(NSUInteger)section];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"aes_keys.txt は同梱されません。自分の実機から用意したファイルを取り込んでください。";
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
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    if (indexPath.section == 0 && indexPath.row == 0) {
        cell.textLabel.text = @"aes_keys.txt";
        cell.detailTextLabel.text = MKLibrary.sharedLibrary.hasAESKeys ? @"取り込み済み" : @"未取り込み";
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (indexPath.section == 0) {
        cell.textLabel.text = @"ファイルAppで開く";
        cell.detailTextLabel.text = nil;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else {
        cell.textLabel.text = @"Mikan3D 0.1.0 (開発中)";
        cell.detailTextLabel.text = @"GPLv3+";
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    return cell;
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
    }
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    NSError *error = nil;
    if ([MKLibrary.sharedLibrary importAESKeysAtURL:url error:&error]) {
        [self.tableView reloadData];
    } else {
        UIAlertController *alert =
            [UIAlertController alertControllerWithTitle:@"取り込めませんでした"
                                                message:error.localizedDescription
                                         preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                                  style:UIAlertActionStyleDefault
                                                handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}

@end
