#import "MKWelcomeViewController.h"
#import <math.h>
#import "MKPrefs.h"

@implementation MKWelcomeViewController {
    UIScrollView *_scroll;
    UIPageControl *_pages;
    UIButton *_nextButton;
    CGSize _lastPageSize;
}

+ (void)presentIfNeededFrom:(UIViewController *)presenter {
    if ([NSUserDefaults.standardUserDefaults boolForKey:@"MKWelcomeShown"]) return;
    MKWelcomeViewController *welcome = [MKWelcomeViewController new];
    welcome.modalPresentationStyle = UIModalPresentationFullScreen;
    [presenter presentViewController:welcome animated:YES completion:nil];
}

- (NSArray<NSDictionary *> *)pageData {
    return @[
        @{@"icon": @"gamecontroller.fill",
          @"title": NSLocalizedString(@"welcome.title", nil),
          @"body": NSLocalizedString(@"welcome.body", nil)},
        @{@"icon": @"square.and.arrow.down.fill",
          @"title": NSLocalizedString(@"welcome.import.title", nil),
          @"body": NSLocalizedString(@"welcome.import.body", nil)},
        @{@"icon": @"key.fill",
          @"title": NSLocalizedString(@"welcome.keys.title", nil),
          @"body": NSLocalizedString(@"welcome.keys.body", nil)},
        @{@"icon": @"hand.tap.fill",
          @"title": NSLocalizedString(@"welcome.controls.title", nil),
          @"body": NSLocalizedString(@"welcome.controls.body", nil)},
    ];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    _scroll = [UIScrollView new];
    _scroll.pagingEnabled = YES;
    _scroll.showsHorizontalScrollIndicator = NO;
    _scroll.delegate = self;
    _scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_scroll];

    _pages = [UIPageControl new];
    _pages.numberOfPages = (NSInteger)self.pageData.count;
    _pages.currentPageIndicatorTintColor =
        MKPrefs.accentColor;
    _pages.pageIndicatorTintColor = UIColor.systemGray4Color;
    _pages.accessibilityLabel = NSLocalizedString(@"welcome.title", nil);
    [_pages addTarget:self action:@selector(pageControlChanged)
     forControlEvents:UIControlEventValueChanged];
    _pages.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_pages];

    _nextButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _nextButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    _nextButton.titleLabel.adjustsFontForContentSizeCategory = YES;
    [_nextButton setTitle:NSLocalizedString(@"welcome.next", nil)
                 forState:UIControlStateNormal];
    [_nextButton addTarget:self action:@selector(nextTapped)
          forControlEvents:UIControlEventTouchUpInside];
    _nextButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_nextButton.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [_nextButton.widthAnchor constraintGreaterThanOrEqualToConstant:120].active = YES;
    [self.view addSubview:_nextButton];

    UIButton *skip = [UIButton buttonWithType:UIButtonTypeSystem];
    skip.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    skip.titleLabel.adjustsFontForContentSizeCategory = YES;
    [skip setTitle:NSLocalizedString(@"welcome.skip", nil) forState:UIControlStateNormal];
    [skip addTarget:self action:@selector(finish) forControlEvents:UIControlEventTouchUpInside];
    skip.translatesAutoresizingMaskIntoConstraints = NO;
    [skip.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [skip.widthAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [self.view addSubview:skip];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [_scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_scroll.bottomAnchor constraintEqualToAnchor:_pages.topAnchor constant:-12],
        [_pages.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_pages.bottomAnchor constraintEqualToAnchor:_nextButton.topAnchor constant:-16],
        [_nextButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_nextButton.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-24],
        [skip.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [skip.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
    ]];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize size = _scroll.bounds.size;
    if (size.width == 0 || size.height == 0) return;
    // Rebuild on resize (iPad Stage Manager / Split View / rotation):
    // page frames and contentSize are tied to the scroll view's width.
    if (fabs(size.width - _lastPageSize.width) < 0.5 &&
        fabs(size.height - _lastPageSize.height) < 0.5) return;
    NSInteger currentPage = _pages.currentPage;
    _lastPageSize = size;
    for (UIView *subview in [_scroll.subviews copy]) [subview removeFromSuperview];
    NSArray<NSDictionary *> *pages = self.pageData;
    for (NSUInteger i = 0; i < pages.count; ++i) {
        UIView *page = [[UIView alloc] initWithFrame:CGRectMake(size.width * i, 0,
                                                                size.width, size.height)];
        UIImageView *icon = [[UIImageView alloc]
            initWithImage:[UIImage systemImageNamed:pages[i][@"icon"]]];
        icon.tintColor = MKPrefs.accentColor;
        icon.contentMode = UIViewContentModeScaleAspectFit;
        icon.isAccessibilityElement = NO;
        icon.translatesAutoresizingMaskIntoConstraints = NO;
        UILabel *title = [UILabel new];
        title.text = pages[i][@"title"];
        title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle1];
        title.textAlignment = NSTextAlignmentCenter;
        title.numberOfLines = 0;
        title.adjustsFontForContentSizeCategory = YES;
        title.translatesAutoresizingMaskIntoConstraints = NO;
        UILabel *body = [UILabel new];
        body.text = pages[i][@"body"];
        body.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        body.textColor = UIColor.secondaryLabelColor;
        body.textAlignment = NSTextAlignmentCenter;
        body.numberOfLines = 0;
        body.adjustsFontForContentSizeCategory = YES;
        body.translatesAutoresizingMaskIntoConstraints = NO;
        [page addSubview:icon];
        [page addSubview:title];
        [page addSubview:body];
        // Centered when there is room; yields in short landscape
        // windows so the icon never leaves the page.
        NSLayoutConstraint *iconCenterY =
            [icon.centerYAnchor constraintEqualToAnchor:page.centerYAnchor
                                               constant:-110];
        iconCenterY.priority = UILayoutPriorityDefaultHigh;
        iconCenterY.active = YES;
        [NSLayoutConstraint activateConstraints:@[
            [icon.centerXAnchor constraintEqualToAnchor:page.centerXAnchor],
            [icon.topAnchor constraintGreaterThanOrEqualToAnchor:page.topAnchor
                                                        constant:16],
            [icon.widthAnchor constraintEqualToConstant:84],
            [icon.heightAnchor constraintEqualToConstant:84],
            [title.topAnchor constraintEqualToAnchor:icon.bottomAnchor constant:28],
            [title.leadingAnchor constraintEqualToAnchor:page.leadingAnchor constant:32],
            [title.trailingAnchor constraintEqualToAnchor:page.trailingAnchor constant:-32],
            [body.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:14],
            [body.leadingAnchor constraintEqualToAnchor:page.leadingAnchor constant:40],
            [body.trailingAnchor constraintEqualToAnchor:page.trailingAnchor constant:-40],
            [body.bottomAnchor constraintLessThanOrEqualToAnchor:page.bottomAnchor
                                                         constant:-16],
        ]];
        [_scroll addSubview:page];
    }
    _scroll.contentSize = CGSizeMake(size.width * pages.count, size.height);
    _scroll.contentOffset = CGPointMake(size.width * currentPage, 0);
}

- (void)pageControlChanged {
    [_scroll setContentOffset:CGPointMake(_scroll.bounds.size.width * _pages.currentPage, 0)
                     animated:YES];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    NSInteger page = (NSInteger)lround(scrollView.contentOffset.x /
                                       MAX(scrollView.bounds.size.width, 1));
    page = MAX(0, MIN(page, (NSInteger)self.pageData.count - 1));
    _pages.currentPage = page;
    BOOL last = page >= (NSInteger)self.pageData.count - 1;
    [_nextButton setTitle:NSLocalizedString(last ? @"welcome.start" : @"welcome.next", nil)
                 forState:UIControlStateNormal];
}

- (void)nextTapped {
    NSInteger page = _pages.currentPage;
    if (page >= (NSInteger)self.pageData.count - 1) {
        [self finish];
        return;
    }
    [_scroll setContentOffset:CGPointMake(_scroll.bounds.size.width * (page + 1), 0)
                     animated:YES];
}

- (void)finish {
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"MKWelcomeShown"];
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end
