#import "MKCemuPlayViewController.h"
#import "MKCemu.h"
#import "MKPrefs.h"
#import "MKButtonMappingViewController.h"
#import <GameController/GameController.h>
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>

// Render surface for the core: the core expects a CAMetalLayer-backed
// view and renders TV/GamePad frames into it directly.
@interface MKCemuRenderView : UIView
@property (nonatomic, copy, nullable) void (^touchHandler)(CGPoint, BOOL);
@end
@implementation MKCemuRenderView
+ (Class)layerClass { return [CAMetalLayer class]; }
- (void)handleTouches:(NSSet<UITouch *> *)touches down:(BOOL)down {
    if (!self.touchHandler) return;
    UITouch *touch = touches.anyObject;
    self.touchHandler([touch locationInView:self], down);
}
- (void)touchesBegan:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
    [self handleTouches:t down:YES];
}
- (void)touchesMoved:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
    [self handleTouches:t down:YES];
}
- (void)touchesEnded:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
    [self handleTouches:t down:NO];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
    [self handleTouches:t down:NO];
}
@end

// Analog stick pad for the GamePad touch layout.
@interface MKCemuStickView : UIView
@property (nonatomic, copy, nullable) void (^stickHandler)(CGPoint);
@property (nonatomic, strong) UIView *knob;
@end
@implementation MKCemuStickView
- (instancetype)initWithFrame:(CGRect)frame {
    if (self = [super initWithFrame:frame]) {
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
        self.layer.cornerRadius = frame.size.width / 2;
        self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.35].CGColor;
        self.layer.borderWidth = 1;
        _knob = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 44, 44)];
        _knob.backgroundColor = [UIColor colorWithWhite:1 alpha:0.35];
        _knob.layer.cornerRadius = 22;
        _knob.userInteractionEnabled = NO;
        [self addSubview:_knob];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = self.bounds.size.width / 2;
    if (!self.knob.center.x && !self.knob.center.y)
        self.knob.center = CGPointMake(CGRectGetMidX(self.bounds),
                                       CGRectGetMidY(self.bounds));
}
- (void)updateWithTouch:(UITouch *)touch {
    CGPoint center = CGPointMake(CGRectGetMidX(self.bounds),
                                 CGRectGetMidY(self.bounds));
    CGPoint point = [touch locationInView:self];
    CGFloat radius = self.bounds.size.width / 2 - 8;
    CGFloat dx = point.x - center.x, dy = point.y - center.y;
    CGFloat length = hypot(dx, dy);
    if (length > radius && length > 0) {
        dx *= radius / length; dy *= radius / length;
    }
    self.knob.center = CGPointMake(center.x + dx, center.y + dy);
    if (self.stickHandler)
        self.stickHandler(CGPointMake(dx / radius, -dy / radius));
}
- (void)resetStick {
    self.knob.center = CGPointMake(CGRectGetMidX(self.bounds),
                                   CGRectGetMidY(self.bounds));
    if (self.stickHandler) self.stickHandler(CGPointZero);
}
- (void)touchesBegan:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
    [self updateWithTouch:t.anyObject];
}
- (void)touchesMoved:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
    [self updateWithTouch:t.anyObject];
}
- (void)touchesEnded:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
    [self resetStick];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
    [self resetStick];
}
@end

@interface MKCemuPlayViewController ()
@property (nonatomic, strong) NSURL *gameURL;
@property (nonatomic, strong) MKCemuSession *session;
@property (nonatomic, strong) MKCemuRenderView *tvView;
@property (nonatomic, strong) MKCemuRenderView *padView;
@property (nonatomic, strong) UIView *controlsView;
@property (nonatomic) BOOL swapped;
@property (nonatomic) BOOL started;
@property (nonatomic) CGPoint leftStick, rightStick;
// Drag-to-position GamePad layout (system "wiiu", per orientation).
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIView *> *layoutControls;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSValue *> *layoutDefaults;
@property (nonatomic, strong) NSMutableArray<UIPanGestureRecognizer *> *editPans;
@property (nonatomic) BOOL editingLayout;
@property (nonatomic, strong) UIView *layoutEditBarView;
@property (nonatomic, strong) UIButton *menuButton;
@property (nonatomic, strong) NSMutableSet<NSString *> *keyboardKeys;
@end

static const void *MKCemuLayoutIDKey = &MKCemuLayoutIDKey;

@implementation MKCemuPlayViewController

- (instancetype)initWithGameURL:(NSURL *)url {
    if (self = [super init]) { _gameURL = url; }
    return self;
}

- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return YES; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.session = [[MKCemuSession alloc] initWithGameURL:self.gameURL];
    self.tvView = [MKCemuRenderView new];
    self.padView = [MKCemuRenderView new];
    __weak typeof(self) weakSelf = self;
    self.padView.touchHandler = ^(CGPoint point, BOOL down) {
        [weakSelf.session setPadTouchPoint:point down:down];
    };
    [self.view addSubview:self.tvView];
    [self.view addSubview:self.padView];
    [self buildControls];
    UIButton *menu = [UIButton buttonWithType:UIButtonTypeSystem];
    self.menuButton = menu;
    self.keyboardKeys = [NSMutableSet set];
    [menu setImage:[UIImage systemImageNamed:@"ellipsis.circle.fill"]
          forState:UIControlStateNormal];
    menu.tintColor = [UIColor colorWithWhite:1 alpha:0.8];
    menu.accessibilityLabel = NSLocalizedString(@"play.menu", nil);
    menu.frame = CGRectMake(8, 8, 44, 44);
    menu.autoresizingMask = UIViewAutoresizingFlexibleRightMargin |
                            UIViewAutoresizingFlexibleBottomMargin;
    [menu addTarget:self action:@selector(menuTapped)
        forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:menu];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(controllersChanged)
        name:GCControllerDidConnectNotification object:nil];
    [center addObserver:self selector:@selector(controllersChanged)
        name:GCControllerDidDisconnectNotification object:nil];
    [center addObserver:self selector:@selector(appWillResignActive)
        name:UIApplicationWillResignActiveNotification object:nil];
    [self controllersChanged];
}

- (BOOL)canBecomeFirstResponder { return YES; }

// Touch GamePad hides while an external pad is connected (the
// GamePad screen itself stays for touch input); it returns on
// disconnect. Held virtual state is cleared either way.
- (void)controllersChanged {
    BOOL external = NO;
    for (GCController *controller in GCController.controllers)
        if (controller.extendedGamepad) external = YES;
    [self.session clearVirtualInput];
    self.leftStick = CGPointZero;
    self.rightStick = CGPointZero;
    self.controlsView.hidden = external && !self.editingLayout;
    if (self.menuButton) [self.view bringSubviewToFront:self.menuButton];
}

- (void)appWillResignActive {
    [self.keyboardKeys removeAllObjects];
    [self.session clearVirtualInput];
    [self.session setPadTouchPoint:CGPointZero down:NO];
}

// Hardware keyboard with real key-down/up; per-system assignments
// in MKPrefs (system "wiiu"), JP/US swap applied.
- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    for (UIPress *press in presses) {
        if (!press.key) continue;
        NSString *keyID = @(press.key.keyCode).stringValue;
        [self.keyboardKeys addObject:keyID];
        NSInteger target = [MKPrefs targetForInput:keyID system:@"wiiu"
                                              kind:MKInputKindKeyboard];
        target = [MKPrefs swappedTarget:target system:@"wiiu"];
        if (target >= 0)
            [self.session setKeyboardButton:target pressed:YES];
    }
}
- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    for (UIPress *press in presses) {
        if (!press.key) continue;
        NSString *keyID = @(press.key.keyCode).stringValue;
        [self.keyboardKeys removeObject:keyID];
        NSInteger target = [MKPrefs targetForInput:keyID system:@"wiiu"
                                              kind:MKInputKindKeyboard];
        target = [MKPrefs swappedTarget:target system:@"wiiu"];
        if (target >= 0)
            [self.session setKeyboardButton:target pressed:NO];
    }
}
- (void)pressesCancelled:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    [self pressesEnded:presses withEvent:event];
}

- (void)showButtonMapping:(MKButtonMappingMode)mode {
    // No core pause API: suspend input so assignment presses do
    // not drive the game behind the mapping screen.
    [self.session setInputSuspended:YES];
    MKButtonMappingViewController *mapping =
        [[MKButtonMappingViewController alloc]
            initWithMode:mode systemIdentifier:@"wiiu" displayName:@"Wii U"];
    __weak typeof(self) weakSelf = self;
    mapping.onFinish = ^{
        [weakSelf.session setInputSuspended:NO];
        [weakSelf becomeFirstResponder];
    };
    UINavigationController *nav =
        [[UINavigationController alloc] initWithRootViewController:mapping];
    [self presentViewController:nav animated:YES completion:^{
        nav.presentationController.delegate = mapping;
    }];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self becomeFirstResponder];
    if (self.started) return;
    self.started = YES;
    [self.view layoutIfNeeded];
    NSError *error = nil;
    if (![self.session startWithMainView:self.tvView
                                 padView:self.padView
                                  window:self.view.window
                                   error:&error]) {
        __weak typeof(self) weakSelf = self;
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:NSLocalizedString(@"retro.loadFailed", nil)
            message:error.localizedDescription
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction
            actionWithTitle:NSLocalizedString(@"common.ok", nil)
            style:UIAlertActionStyleDefault
            handler:^(__unused UIAlertAction *a) {
                [weakSelf dismissViewControllerAnimated:YES completion:nil];
            }]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect safe = self.view.safeAreaLayoutGuide.layoutFrame;
    BOOL portrait = safe.size.height >= safe.size.width;
    CGFloat screenH;
    if (portrait) {
        // TV on top, GamePad below it, controls at the bottom.
        screenH = safe.size.width * 9.0 / 16.0;
        CGFloat maxEach = safe.size.height * 0.34;
        if (screenH > maxEach) screenH = maxEach;
        CGFloat w = screenH * 16.0 / 9.0;
        CGFloat x = safe.origin.x + (safe.size.width - w) / 2;
        CGRect first = CGRectMake(x, safe.origin.y, w, screenH);
        CGRect second = CGRectMake(x, safe.origin.y + screenH, w, screenH);
        (self.swapped ? self.padView : self.tvView).frame = first;
        (self.swapped ? self.tvView : self.padView).frame = second;
        self.controlsView.frame = CGRectMake(
            safe.origin.x, safe.origin.y + screenH * 2,
            safe.size.width, safe.size.height - screenH * 2);
    } else {
        // Landscape: primary output large, secondary at top right,
        // controls overlaid at the bottom.
        CGFloat padW = safe.size.width * 0.28;
        CGFloat padH = padW * 9.0 / 16.0;
        CGRect primary = safe;
        CGRect secondary = CGRectMake(safe.origin.x + safe.size.width - padW,
                                      safe.origin.y, padW, padH);
        (self.swapped ? self.padView : self.tvView).frame = primary;
        (self.swapped ? self.tvView : self.padView).frame = secondary;
        [self.view bringSubviewToFront:self.swapped ? self.tvView : self.padView];
        [self.view bringSubviewToFront:self.controlsView];
        self.controlsView.frame = CGRectMake(
            safe.origin.x, safe.origin.y + safe.size.height * 0.55,
            safe.size.width, safe.size.height * 0.45);
    }
    for (MKCemuRenderView *view in @[self.tvView, self.padView]) {
        CAMetalLayer *layer = (CAMetalLayer *)view.layer;
        layer.contentsScale = UIScreen.mainScreen.nativeScale;
        layer.drawableSize = CGSizeMake(
            MAX(2, view.bounds.size.width * layer.contentsScale),
            MAX(2, view.bounds.size.height * layer.contentsScale));
    }
    [self applyLayoutOffsets];
    if (self.layoutEditBarView)
        [self.view bringSubviewToFront:self.layoutEditBarView];
    if (self.started) [self.session updateViewSizes];
}

#pragma mark - GamePad touch layout

- (UIButton *)padButton:(NSString *)title bit:(NSInteger)bit frame:(CGRect)frame {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.frame = frame;
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    button.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14];
    button.layer.cornerRadius = MIN(frame.size.width, frame.size.height) / 2;
    button.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.35].CGColor;
    button.layer.borderWidth = 1;
    __weak typeof(self) weakSelf = self;
    [button addAction:[UIAction actionWithHandler:^(__unused UIAction *a) {
        if (weakSelf.editingLayout) return;
        NSInteger mapped = [MKPrefs touchTargetForSlot:bit system:@"wiiu"];
        if (mapped >= 0)
            [weakSelf.session setVirtualButton:mapped pressed:YES];
    }] forControlEvents:UIControlEventTouchDown];
    UIControlEvents upEvents[] = {UIControlEventTouchUpInside,
                                  UIControlEventTouchUpOutside,
                                  UIControlEventTouchCancel};
    for (UIControlEvents event : upEvents) {
        [button addAction:[UIAction actionWithHandler:^(__unused UIAction *a) {
            NSInteger mapped = [MKPrefs touchTargetForSlot:bit system:@"wiiu"];
            if (mapped >= 0)
                [weakSelf.session setVirtualButton:mapped pressed:NO];
        }] forControlEvents:event];
    }
    return button;
}

- (void)buildControls {
    self.controlsView = [UIView new];
    [self.view addSubview:self.controlsView];
    // Frames are relative to a 400x220 design area and scaled in layout
    // via autoresizing-friendly fixed placement at the edges. Buttons:
    // D-pad left, sticks bottom-left/right, ABXY right, shoulders top.
    struct { NSString *title; NSInteger bit; CGRect frame; } buttons[] = {
        {@"ZL", 6, CGRectMake(8, 4, 52, 36)}, {@"L", 4, CGRectMake(66, 4, 52, 36)},
        {@"R", 5, CGRectMake(282, 4, 52, 36)}, {@"ZR", 7, CGRectMake(340, 4, 52, 36)},
        {@"▲", 16, CGRectMake(52, 48, 44, 40)}, {@"▼", 17, CGRectMake(52, 128, 44, 40)},
        {@"◀", 18, CGRectMake(8, 88, 44, 40)}, {@"▶", 19, CGRectMake(96, 88, 44, 40)},
        {@"X", 2, CGRectMake(322, 44, 48, 48)}, {@"Y", 3, CGRectMake(274, 92, 48, 48)},
        {@"A", 0, CGRectMake(370, 92, 48, 48)}, {@"B", 1, CGRectMake(322, 140, 48, 48)},
        {@"-", 8, CGRectMake(158, 8, 40, 32)}, {@"+", 9, CGRectMake(202, 8, 40, 32)},
    };
    for (auto &entry : buttons) {
        UIButton *button = [self padButton:entry.title bit:entry.bit frame:entry.frame];
        button.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                                  UIViewAutoresizingFlexibleRightMargin |
                                  UIViewAutoresizingFlexibleTopMargin |
                                  UIViewAutoresizingFlexibleBottomMargin;
        [self.controlsView addSubview:button];
        [self registerLayoutControl:button
                          controlID:[NSString stringWithFormat:@"%ld-%@",
                              (long)entry.bit, entry.title]];
    }
    __weak typeof(self) weakSelf = self;
    MKCemuStickView *left = [[MKCemuStickView alloc]
        initWithFrame:CGRectMake(150, 108, 92, 92)];
    left.isAccessibilityElement = YES;
    left.accessibilityLabel = @"Left Stick";
    left.accessibilityTraits = UIAccessibilityTraitAdjustable;
    left.stickHandler = ^(CGPoint stick) {
        if (weakSelf.editingLayout) return;
        weakSelf.leftStick = stick;
        [weakSelf.session setVirtualLeftStick:stick
                                   rightStick:weakSelf.rightStick];
    };
    [self.controlsView addSubview:left];
    [self registerLayoutControl:left controlID:@"stickL"];
    MKCemuStickView *right = [[MKCemuStickView alloc]
        initWithFrame:CGRectMake(252, 108, 92, 92)];
    right.isAccessibilityElement = YES;
    right.accessibilityLabel = @"Right Stick";
    right.accessibilityTraits = UIAccessibilityTraitAdjustable;
    // Right stick sits left of ABXY in the design area; nudge in layout
    // is unnecessary because controls scale with the safe area width.
    right.stickHandler = ^(CGPoint stick) {
        if (weakSelf.editingLayout) return;
        weakSelf.rightStick = stick;
        [weakSelf.session setVirtualLeftStick:weakSelf.leftStick
                                   rightStick:stick];
    };
    [self.controlsView addSubview:right];
    [self registerLayoutControl:right controlID:@"stickR"];
}

#pragma mark - Controller layout editing (Wii U GamePad)

- (BOOL)layoutPortrait {
    CGSize size = self.view.bounds.size;
    return size.height >= size.width;
}
- (void)registerLayoutControl:(UIView *)view controlID:(NSString *)controlID {
    if (!self.layoutControls) {
        self.layoutControls = [NSMutableDictionary dictionary];
        self.layoutDefaults = [NSMutableDictionary dictionary];
        self.editPans = [NSMutableArray array];
    }
    objc_setAssociatedObject(view, MKCemuLayoutIDKey, controlID,
                             OBJC_ASSOCIATION_COPY_NONATOMIC);
    self.layoutControls[controlID] = view;
    self.layoutDefaults[controlID] = [NSValue valueWithCGPoint:view.center];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(editDragged:)];
    pan.enabled = NO;
    [view addGestureRecognizer:pan];
    [self.editPans addObject:pan];
    UILongPressGestureRecognizer *drag = [[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(longPressDragged:)];
    drag.minimumPressDuration = 0.6;
    [view addGestureRecognizer:drag];
}
- (void)applyLayoutOffsets {
    CGSize size = self.controlsView.bounds.size;
    if (size.width < 1 || size.height < 1) return;
    for (NSString *controlID in self.layoutControls) {
        UIView *view = self.layoutControls[controlID];
        if (view.superview != self.controlsView) continue;
        CGPoint def = self.layoutDefaults[controlID].CGPointValue;
        CGPoint offset = [MKPrefs controlLayoutOffsetForSystem:@"wiiu"
                                                     controlID:controlID
                                                      portrait:[self layoutPortrait]];
        view.center = CGPointMake(def.x + offset.x * size.width,
                                  def.y + offset.y * size.height);
    }
}
- (void)saveLayoutForControl:(UIView *)view {
    NSString *controlID = objc_getAssociatedObject(view, MKCemuLayoutIDKey);
    NSValue *def = self.layoutDefaults[controlID];
    CGSize size = self.controlsView.bounds.size;
    if (!controlID || !def || size.width < 1 || size.height < 1) return;
    CGPoint d = def.CGPointValue;
    [MKPrefs setControlLayoutOffset:
        CGPointMake((view.center.x - d.x) / size.width,
                    (view.center.y - d.y) / size.height)
                          forSystem:@"wiiu"
                          controlID:controlID
                           portrait:[self layoutPortrait]];
}
- (void)resetControllerLayout {
    [MKPrefs resetControlLayoutForSystem:@"wiiu" portrait:[self layoutPortrait]];
    [self applyLayoutOffsets];
}
- (void)editDragged:(UIPanGestureRecognizer *)gesture {
    if (!self.editingLayout) return;
    UIView *view = gesture.view;
    CGPoint t = [gesture translationInView:self.controlsView];
    view.center = CGPointMake(view.center.x + t.x, view.center.y + t.y);
    [gesture setTranslation:CGPointZero inView:self.controlsView];
    if (gesture.state == UIGestureRecognizerStateEnded ||
        gesture.state == UIGestureRecognizerStateCancelled)
        [self saveLayoutForControl:view];
}
- (void)longPressDragged:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateChanged ||
        gesture.state == UIGestureRecognizerStateEnded) {
        gesture.view.center = [gesture locationInView:self.controlsView];
    }
    if (gesture.state == UIGestureRecognizerStateEnded ||
        gesture.state == UIGestureRecognizerStateCancelled)
        [self saveLayoutForControl:gesture.view];
}
- (void)enterLayoutEditing {
    self.editingLayout = YES;
    self.controlsView.hidden = NO;
    for (UIPanGestureRecognizer *pan in self.editPans) pan.enabled = YES;
    UIView *bar = [UIView new];
    bar.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
    bar.frame = CGRectMake(0, 0, self.view.bounds.size.width, 104);
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UILabel *hint = [UILabel new];
    hint.text = NSLocalizedString(@"layout.hint", nil);
    hint.textColor = UIColor.whiteColor;
    hint.font = [UIFont systemFontOfSize:13];
    hint.numberOfLines = 2;
    hint.frame = CGRectMake(12, 8, bar.bounds.size.width - 24, 44);
    hint.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [bar addSubview:hint];
    UIButton *reset = [UIButton buttonWithType:UIButtonTypeSystem];
    [reset setTitle:NSLocalizedString(@"layout.reset", nil)
           forState:UIControlStateNormal];
    reset.frame = CGRectMake(12, 54, 110, 44);
    [reset addTarget:self action:@selector(resetControllerLayout)
        forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:reset];
    UIButton *done = [UIButton buttonWithType:UIButtonTypeSystem];
    [done setTitle:NSLocalizedString(@"layout.done", nil)
          forState:UIControlStateNormal];
    done.frame = CGRectMake(bar.bounds.size.width - 122, 54, 110, 44);
    done.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [done addTarget:self action:@selector(exitLayoutEditing)
        forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:done];
    [self.view addSubview:bar];
    self.layoutEditBarView = bar;
}
- (void)exitLayoutEditing {
    self.editingLayout = NO;
    [self controllersChanged];
    for (UIPanGestureRecognizer *pan in self.editPans) pan.enabled = NO;
    [self.layoutEditBarView removeFromSuperview];
    self.layoutEditBarView = nil;
}

- (void)menuTapped {
    UIAlertController *menu = [UIAlertController
        alertControllerWithTitle:nil
        message:NSLocalizedString(@"wiiu.noSaveStates", nil)
        preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [menu addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"retro.resume", nil)
        style:UIAlertActionStyleDefault handler:nil]];
    [menu addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"wiiu.swapScreens", nil)
        style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *a) {
            weakSelf.swapped = !weakSelf.swapped;
            [weakSelf.session setVisibleTV:YES pad:YES
                                drcPrimary:weakSelf.swapped];
            [weakSelf.view setNeedsLayout];
        }]];
    [menu addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"mapping.touch.title", nil)
        style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *a) {
            [weakSelf showButtonMapping:MKButtonMappingModeTouch];
        }]];
    [menu addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"mapping.controller.title", nil)
        style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *a) {
            [weakSelf showButtonMapping:MKButtonMappingModeController];
        }]];
    [menu addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"mapping.keyboard.title", nil)
        style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *a) {
            [weakSelf showButtonMapping:MKButtonMappingModeKeyboard];
        }]];
    [menu addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"play.editLayout", nil)
        style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *a) {
            [weakSelf enterLayoutEditing];
        }]];
    [menu addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"layout.reset", nil)
        style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *a) {
            [weakSelf resetControllerLayout];
        }]];
    [menu addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"retro.quit", nil)
        style:UIAlertActionStyleDestructive
        handler:^(__unused UIAlertAction *a) {
            [NSNotificationCenter.defaultCenter removeObserver:weakSelf];
            [weakSelf.session shutdown];
            [weakSelf dismissViewControllerAnimated:YES completion:nil];
        }]];
    menu.popoverPresentationController.sourceView = self.view;
    menu.popoverPresentationController.sourceRect =
        CGRectMake(8, 8, 44, 44);
    [self presentViewController:menu animated:YES completion:nil];
}

@end
