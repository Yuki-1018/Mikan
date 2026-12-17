#import "MKPlayViewController.h"
#import "MKCore.h"
#import <CoreMotion/CoreMotion.h>
#import <GameController/GameController.h>
#import <QuartzCore/QuartzCore.h>

// MARK: - Metal-backed view

@interface MKMetalView : UIView
@end
@implementation MKMetalView
+ (Class)layerClass { return CAMetalLayer.class; }
@end

// MARK: - Touch button

@interface MKPadButton : UIControl
@property (nonatomic, assign) MKButton button;
@property (nonatomic, strong) UILabel *label;
@end
@implementation MKPadButton
- (instancetype)initWithTitle:(NSString *)title button:(MKButton)button {
    if (self = [super initWithFrame:CGRectZero]) {
        _button = button;
        self.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.45];
        self.layer.cornerRadius = 14;
        self.layer.borderWidth = 1;
        self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.25].CGColor;
        _label = [UILabel new];
        _label.text = title;
        _label.textColor = UIColor.whiteColor;
        _label.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        _label.textAlignment = NSTextAlignmentCenter;
        _label.userInteractionEnabled = NO;
        [self addSubview:_label];
        [self addTarget:self action:@selector(down) forControlEvents:UIControlEventTouchDown];
        [self addTarget:self
                   action:@selector(up)
         forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside |
                          UIControlEventTouchCancel];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.label.frame = self.bounds;
    self.layer.cornerRadius = MIN(self.bounds.size.width, self.bounds.size.height) / 2.5;
}
- (void)down {
    self.backgroundColor = [UIColor colorWithRed:0.96 green:0.55 blue:0.10 alpha:0.75];
    [MKCoreSession.sharedSession setButton:self.button pressed:YES];
    [UIImpactFeedbackGenerator.alloc initWithStyle:UIImpactFeedbackStyleLight];
}
- (void)up {
    self.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.45];
    [MKCoreSession.sharedSession setButton:self.button pressed:NO];
}
@end

// MARK: - Analog stick

@interface MKStickView : UIControl
@property (nonatomic, assign) NSInteger index; // 0 circle pad, 1 c-stick
@property (nonatomic, strong) UIView *knob;
@end
@implementation MKStickView
- (instancetype)initWithIndex:(NSInteger)index {
    if (self = [super initWithFrame:CGRectZero]) {
        _index = index;
        self.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.35];
        self.layer.borderWidth = 1;
        self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.25].CGColor;
        _knob = [UIView new];
        _knob.backgroundColor = [UIColor colorWithWhite:1 alpha:0.55];
        _knob.userInteractionEnabled = NO;
        [self addSubview:_knob];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = self.bounds.size.width / 2;
    CGFloat knobSize = self.bounds.size.width * 0.45;
    self.knob.frame = CGRectMake((self.bounds.size.width - knobSize) / 2,
                                 (self.bounds.size.height - knobSize) / 2, knobSize, knobSize);
    self.knob.layer.cornerRadius = knobSize / 2;
}
- (void)updateWithTouch:(UITouch *)touch {
    CGPoint point = [touch locationInView:self];
    CGFloat radius = self.bounds.size.width / 2;
    CGFloat dx = (point.x - radius) / radius;
    CGFloat dy = (point.y - radius) / radius;
    CGFloat length = hypot(dx, dy);
    if (length > 1) { dx /= length; dy /= length; }
    [MKCoreSession.sharedSession setAnalog:self.index x:(float)dx y:(float)-dy];
    CGFloat knobSize = self.bounds.size.width * 0.45;
    self.knob.frame = CGRectMake(radius + dx * radius * 0.55 - knobSize / 2,
                                 radius + dy * radius * 0.55 - knobSize / 2, knobSize, knobSize);
}
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [self updateWithTouch:touch];
    return YES;
}
- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [self updateWithTouch:touch];
    return YES;
}
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [MKCoreSession.sharedSession setAnalog:self.index x:0 y:0];
    [self setNeedsLayout];
}
- (void)cancelTrackingWithEvent:(UIEvent *)event {
    [MKCoreSession.sharedSession setAnalog:self.index x:0 y:0];
    [self setNeedsLayout];
}
@end

// MARK: - Save-state slot picker
// Manual slots 1-5 (save + load) and, when loading, the auto-save
// rotation slots 6-10 newest first. Every row shows its screenshot
// thumbnail and date, or Empty / Incompatible; empty and invalid
// slots cannot be loaded.
@interface MKStateSlotsViewController : UITableViewController
@property (nonatomic, assign) BOOL saving;
@property (nonatomic, copy) void (^onSelect)(NSInteger slot);
@property (nonatomic, copy) void (^onCancel)(void);
@property (nonatomic, strong) NSArray<NSNumber *> *autoSlots;
- (instancetype)initWithSaving:(BOOL)saving;
@end

@implementation MKStateSlotsViewController

- (instancetype)initWithSaving:(BOOL)saving {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        _saving = saving;
        self.title = NSLocalizedString(saving ? @"play.saveState"
                                              : @"play.loadState", nil);
        // Auto slots newest first; empty ones last.
        _autoSlots = [MKCoreSession.autoStateSlotNumbers
            sortedArrayUsingComparator:^NSComparisonResult(NSNumber *a,
                                                           NSNumber *b) {
                NSDate *da = [MKCoreSession.sharedSession
                    stateDateForSlot:a.integerValue];
                NSDate *db = [MKCoreSession.sharedSession
                    stateDateForSlot:b.integerValue];
                if (!da && !db) return NSOrderedSame;
                if (!da) return NSOrderedDescending;
                if (!db) return NSOrderedAscending;
                return [db compare:da];
            }];
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
            initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                 target:self
                                 action:@selector(cancelTapped)];
    }
    return self;
}

- (void)cancelTapped {
    void (^onCancel)(void) = self.onCancel;
    [self dismissViewControllerAnimated:YES completion:^{
        if (onCancel) onCancel();
    }];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.saving ? 1 : 2;
}

- (NSInteger)tableView:(UITableView *)tableView
    numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? (NSInteger)MKCoreSession.manualStateSlotNumbers.count
                        : (NSInteger)self.autoSlots.count;
}

- (NSString *)tableView:(UITableView *)tableView
    titleForHeaderInSection:(NSInteger)section {
    return section == 1 ? NSLocalizedString(@"play.autoSave", nil) : nil;
}

- (CGFloat)tableView:(UITableView *)tableView
    heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return 64;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell =
        [tableView dequeueReusableCellWithIdentifier:@"slot"];
    if (!cell) {
        cell = [[UITableViewCell alloc]
            initWithStyle:UITableViewCellStyleSubtitle
          reuseIdentifier:@"slot"];
    }
    NSInteger slot = indexPath.section == 0
        ? MKCoreSession.manualStateSlotNumbers[(NSUInteger)indexPath.row]
              .integerValue
        : self.autoSlots[(NSUInteger)indexPath.row].integerValue;
    MKCoreSession *session = MKCoreSession.sharedSession;
    MKStateSlotStatus status = [session stateSlotStatus:slot];
    cell.textLabel.text = indexPath.section == 0
        ? [NSString stringWithFormat:NSLocalizedString(@"play.slot", nil),
                                     (long)slot]
        : NSLocalizedString(@"play.autoSave", nil);
    if (status == MKStateSlotEmpty) {
        cell.detailTextLabel.text = NSLocalizedString(@"play.slot.empty", nil);
    } else if (status == MKStateSlotInvalid) {
        cell.detailTextLabel.text =
            NSLocalizedString(@"play.slot.invalid", nil);
    } else {
        NSDateFormatter *formatter = [NSDateFormatter new];
        formatter.dateStyle = NSDateFormatterMediumStyle;
        formatter.timeStyle = NSDateFormatterShortStyle;
        cell.detailTextLabel.text =
            [formatter stringFromDate:[session stateDateForSlot:slot]];
    }
    UIImage *thumb = status == MKStateSlotReady
        ? [session stateThumbnailForSlot:slot]
        : nil;
    if (thumb) {
        // Fixed-size canvas so rows align whether or not a thumbnail
        // exists (older states have none).
        CGSize size = CGSizeMake(72, 48);
        UIGraphicsImageRenderer *renderer =
            [[UIGraphicsImageRenderer alloc] initWithSize:size];
        cell.imageView.image = [renderer
            imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
                CGFloat scale = MAX(size.width / thumb.size.width,
                                    size.height / thumb.size.height);
                CGSize draw = CGSizeMake(thumb.size.width * scale,
                                         thumb.size.height * scale);
                [thumb drawInRect:CGRectMake((size.width - draw.width) / 2,
                                             (size.height - draw.height) / 2,
                                             draw.width, draw.height)];
            }];
    } else {
        cell.imageView.image = [UIImage systemImageNamed:@"photo"];
        cell.imageView.tintColor = UIColor.tertiaryLabelColor;
    }
    cell.imageView.contentMode = UIViewContentModeScaleAspectFill;
    cell.imageView.clipsToBounds = YES;
    cell.imageView.layer.cornerRadius = 6;
    BOOL loadable = self.saving || status == MKStateSlotReady;
    cell.textLabel.enabled = loadable;
    cell.detailTextLabel.enabled = loadable;
    cell.selectionStyle = loadable ? UITableViewCellSelectionStyleDefault
                                   : UITableViewCellSelectionStyleNone;
    cell.accessoryType = UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView
    didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSInteger slot = indexPath.section == 0
        ? MKCoreSession.manualStateSlotNumbers[(NSUInteger)indexPath.row]
              .integerValue
        : self.autoSlots[(NSUInteger)indexPath.row].integerValue;
    if (!self.saving &&
        [MKCoreSession.sharedSession stateSlotStatus:slot] !=
            MKStateSlotReady)
        return;
    void (^onSelect)(NSInteger) = self.onSelect;
    [self dismissViewControllerAnimated:YES completion:^{
        if (onSelect) onSelect(slot);
    }];
}

@end

// MARK: - Play view controller

@interface MKPlayViewController ()
@property (nonatomic, strong) NSURL *gameURL;
@property (nonatomic, strong) NSString *bootPath;
@property (nonatomic, strong) MKMetalView *metalView;
@property (nonatomic, strong) UIView *controlsView;
@property (nonatomic, strong) CMMotionManager *motionManager;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL autoPaused;
@property (nonatomic, assign) BOOL swapScreen;
@property (nonatomic, assign) BOOL singleScreen;
@property (nonatomic, assign) double speedMultiplier;
@end

@implementation MKPlayViewController

- (instancetype)initWithGameURL:(NSURL *)url {
    if (self = [super initWithNibName:nil bundle:nil]) {
        _gameURL = url;
        self.modalPresentationStyle = UIModalPresentationFullScreen;
    }
    return self;
}

- (instancetype)initWithBootPath:(NSString *)path {
    if (self = [super initWithNibName:nil bundle:nil]) {
        _bootPath = path;
        self.modalPresentationStyle = UIModalPresentationFullScreen;
    }
    return self;
}

- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return YES; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.speedMultiplier = 1;
    self.view.backgroundColor = UIColor.blackColor;
    _metalView = [MKMetalView new];
    _metalView.frame = self.view.bounds;
    _metalView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    CAMetalLayer *layer = (CAMetalLayer *)_metalView.layer;
    layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    layer.framebufferOnly = YES;
    layer.contentsScale = UIScreen.mainScreen.nativeScale;
    layer.maximumDrawableCount = 3;
    [self.view addSubview:_metalView];

    _controlsView = [UIView new];
    _controlsView.frame = self.view.bounds;
    _controlsView.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_controlsView];
    [self buildControls];

    UIButton *menu = [UIButton buttonWithType:UIButtonTypeSystem];
    [menu setImage:[UIImage systemImageNamed:@"line.3.horizontal.circle.fill"]
          forState:UIControlStateNormal];
    menu.tintColor = [UIColor colorWithWhite:1 alpha:0.7];
    menu.frame = CGRectMake(12, 12, 40, 40);
    [menu addTarget:self action:@selector(showMenu) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:menu];

    __weak MKPlayViewController *weakSelf = self;
    MKCoreSession.sharedSession.onError = ^(NSString *message) {
        MKPlayViewController *self_ = weakSelf;
        if (!self_) return;
        UIAlertController *alert =
            [UIAlertController alertControllerWithTitle:NSLocalizedString(@"common.error", nil)
                                                message:message
                                         preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.close", nil)
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
                                                    [self_ quit];
                                                }]];
        [self_ presentViewController:alert animated:YES completion:nil];
    };
    // Save-state failures are non-fatal: warn and keep playing.
    MKCoreSession.sharedSession.onStateError = ^(NSString *message) {
        MKPlayViewController *self_ = weakSelf;
        if (!self_ || self_.presentedViewController) return;
        [MKCoreSession.sharedSession setPaused:YES];
        UIAlertController *alert =
            [UIAlertController alertControllerWithTitle:NSLocalizedString(@"state.error.title", nil)
                                                message:message
                                         preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.close", nil)
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
                                                    [MKCoreSession.sharedSession setPaused:NO];
                                                }]];
        [self_ presentViewController:alert animated:YES completion:nil];
    };
    MKCoreSession.sharedSession.onKeyboard = ^(NSString *hint,
                                               void (^submit)(NSString *_Nullable)) {
        MKPlayViewController *self_ = weakSelf;
        if (!self_) { submit(nil); return; }
        UIAlertController *alert =
            [UIAlertController alertControllerWithTitle:hint.length ? hint : NSLocalizedString(@"keyboard.input", nil)
                                                message:nil
                                         preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:nil];
        [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                                                  style:UIAlertActionStyleCancel
                                                handler:^(UIAlertAction *action) { submit(nil); }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
                                                    submit(alert.textFields.firstObject.text ?: @"");
                                                }]];
        [self_ presentViewController:alert animated:YES completion:nil];
    };

    [self startMotion];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(controllerChanged)
                                               name:GCControllerDidConnectNotification
                                             object:nil];
    // Long-session stability: pause emulation when backgrounded or
    // interrupted (call, app switch) so the emu/present threads and
    // audio do not spin against a suspended surface; resume on return
    // only if we were the ones who paused.
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(appWillResignActive)
                                               name:UIApplicationWillResignActiveNotification
                                             object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(appDidBecomeActive)
                                               name:UIApplicationDidBecomeActiveNotification
                                             object:nil];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.started) {
        self.started = YES;
        [self startCore];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CAMetalLayer *layer = (CAMetalLayer *)self.metalView.layer;
    CGSize size = self.view.bounds.size;
    CGFloat scale = UIScreen.mainScreen.nativeScale;
    layer.drawableSize = CGSizeMake(size.width * scale, size.height * scale);
    if (self.started) {
        [MKCoreSession.sharedSession resizeToPixelSize:layer.drawableSize
                                              portrait:size.height > size.width];
    }
    [self layoutControls];
}

- (void)startCore {
    CAMetalLayer *layer = (CAMetalLayer *)self.metalView.layer;
    CGSize size = self.view.bounds.size;
    CGFloat scale = UIScreen.mainScreen.nativeScale;
    layer.drawableSize = CGSizeMake(size.width * scale, size.height * scale);
    NSString *error = nil;
    if (self.bootPath) {
        [MKCoreSession.sharedSession startWithBootPath:self.bootPath
                                            metalLayer:layer
                                             pixelSize:layer.drawableSize
                                                 error:&error];
    } else {
        [MKCoreSession.sharedSession startWithGameURL:self.gameURL
                                       metalLayer:layer
                                        pixelSize:layer.drawableSize
                                            error:&error];
    }
    // No resume prompt: auto saves rotate silently through their own
    // slots and are loaded from the menu's Load State list.
}

- (void)appWillResignActive {
    if (self.started && !self.autoPaused) {
        self.autoPaused = YES;
        [MKCoreSession.sharedSession setPaused:YES];
    }
}

- (void)appDidBecomeActive {
    if (self.autoPaused) {
        self.autoPaused = NO;
        [MKCoreSession.sharedSession setPaused:NO];
    }
}

- (void)quit {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self.motionManager stopDeviceMotionUpdates];
    [MKCoreSession.sharedSession stop];
    MKCoreSession.sharedSession.onError = nil;
    MKCoreSession.sharedSession.onStateError = nil;
    MKCoreSession.sharedSession.onKeyboard = nil;
    [self dismissViewControllerAnimated:YES completion:nil];
}

// MARK: Controls layout

- (void)buildControls {
    struct { NSString *title; MKButton button; } defs[] = {
        {@"A", MKButtonA}, {@"B", MKButtonB}, {@"X", MKButtonX}, {@"Y", MKButtonY},
        {@"L", MKButtonL}, {@"R", MKButtonR}, {@"ZL", MKButtonZL}, {@"ZR", MKButtonZR},
        {@"▲", MKButtonUp}, {@"▼", MKButtonDown}, {@"◀", MKButtonLeft}, {@"▶", MKButtonRight},
        {@"START", MKButtonStart}, {@"SELECT", MKButtonSelect},
    };
    for (NSUInteger i = 0; i < sizeof(defs) / sizeof(defs[0]); ++i) {
        MKPadButton *button = [[MKPadButton alloc] initWithTitle:defs[i].title
                                                          button:defs[i].button];
        button.tag = 100 + (NSInteger)defs[i].button;
        [self.controlsView addSubview:button];
    }
    MKStickView *circle = [[MKStickView alloc] initWithIndex:0];
    circle.tag = 200;
    [self.controlsView addSubview:circle];
    MKStickView *cstick = [[MKStickView alloc] initWithIndex:1];
    cstick.tag = 201;
    [self.controlsView addSubview:cstick];
}

- (UIView *)controlWithTag:(NSInteger)tag { return [self.controlsView viewWithTag:tag]; }

- (void)layoutControls {
    CGSize size = self.view.bounds.size;
    BOOL portrait = size.height > size.width;
    CGFloat safeBottom = self.view.safeAreaInsets.bottom;
    CGFloat baseY = size.height - safeBottom;
    // Scale with the short edge so small phones (iPhone SE landscape
    // 667x375) never overlap clusters.
    CGFloat shortEdge = MIN(size.width, size.height);
    CGFloat d = portrait ? 56 : MIN(50, shortEdge * 0.125);
    CGFloat stick = portrait ? 104 : MIN(92, shortEdge * 0.23);

    void (^place)(NSInteger, CGFloat, CGFloat, CGFloat, CGFloat) =
        ^(NSInteger tag, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
        [self controlWithTag:tag].frame = CGRectMake(x, y, w, h);
    };
    // Right cluster: X top, Y left, A right, B bottom
    CGFloat rx = size.width - d * 2.6 - 16;
    CGFloat ry = baseY - d * 3.1 - 8;
    place(100 + MKButtonX, rx + d * 0.8, ry, d, d);
    place(100 + MKButtonY, rx, ry + d * 0.8, d, d);
    place(100 + MKButtonA, rx + d * 1.6, ry + d * 0.8, d, d);
    place(100 + MKButtonB, rx + d * 0.8, ry + d * 1.6, d, d);
    // C-stick above face cluster
    place(201, size.width - stick * 0.72 - 20, ry - stick * 0.72 - 12, stick * 0.72, stick * 0.72);
    // Left: circle pad above, dpad below; in landscape keep them in
    // separate vertical bands so they cannot overlap on short screens.
    if (portrait) {
        // Higher than the dpad band so the two never overlap (SE portrait).
        place(200, 20, baseY - stick - d * 2.6, stick, stick);
    } else {
        place(200, 20, baseY - stick - d * 2.05, stick, stick);
    }
    // Landscape: dpad sits right of the circle pad instead of under it.
    // Portrait: dpad under the circle pad; landscape: right of it.
    CGFloat dx = portrait ? 24 : 20 + stick + 2;
    CGFloat dy = portrait ? baseY - d * 1.55 : baseY - d * 1.55;
    CGFloat dd = d * 0.82;
    place(100 + MKButtonUp, dx + dd, dy - dd, dd, dd);
    place(100 + MKButtonDown, dx + dd, dy + dd * 0.15, dd, dd);
    place(100 + MKButtonLeft, dx, dy - dd * 0.42, dd, dd);
    place(100 + MKButtonRight, dx + dd * 2, dy - dd * 0.42, dd, dd);
    // Shoulders
    place(100 + MKButtonL, 16, 56, 64, 36);
    place(100 + MKButtonZL, 88, 56, 56, 36);
    place(100 + MKButtonR, size.width - 80, 56, 64, 36);
    place(100 + MKButtonZR, size.width - 144, 56, 56, 36);
    // Start/select bottom center
    place(100 + MKButtonSelect, size.width / 2 - 108, baseY - 40, 100, 32);
    place(100 + MKButtonStart, size.width / 2 + 8, baseY - 40, 100, 32);
}

// MARK: Touchscreen (touches on the metal view map to the bottom screen)

- (CGPoint)framebufferPointForTouch:(UITouch *)touch {
    CGPoint point = [touch locationInView:self.metalView];
    CGSize viewSize = self.metalView.bounds.size;
    CGSize fb = MKCoreSession.sharedSession.framebufferSize;
    if (viewSize.width == 0 || fb.width == 0) return CGPointZero;
    return CGPointMake(point.x / viewSize.width * fb.width,
                       point.y / viewSize.height * fb.height);
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [MKCoreSession.sharedSession touchBeganAtPoint:[self framebufferPointForTouch:touches.anyObject]];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [MKCoreSession.sharedSession touchMovedAtPoint:[self framebufferPointForTouch:touches.anyObject]];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [MKCoreSession.sharedSession touchEnded];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [MKCoreSession.sharedSession touchEnded];
}

// MARK: Motion

- (void)startMotion {
    self.motionManager = [CMMotionManager new];
    if (!self.motionManager.deviceMotionAvailable) return;
    self.motionManager.deviceMotionUpdateInterval = 1.0 / 60.0;
    [self.motionManager startDeviceMotionUpdatesToQueue:NSOperationQueue.mainQueue
                                            withHandler:^(CMDeviceMotion *motion, NSError *error) {
        if (!motion) return;
        CMAcceleration g = motion.gravity;
        CMRotationRate r = motion.rotationRate;
        const double rad2deg = 180.0 / M_PI;
        [MKCoreSession.sharedSession setMotionAccelX:(float)-g.x y:(float)-g.y z:(float)-g.z
                                               gyroX:(float)(r.x * rad2deg)
                                               gyroY:(float)(r.y * rad2deg)
                                               gyroZ:(float)(r.z * rad2deg)];
    }];
}

// MARK: External controller + keyboard

- (void)controllerChanged {
    GCController *controller = GCController.controllers.firstObject;
    GCExtendedGamepad *pad = controller.extendedGamepad;
    if (!pad) return;
    self.controlsView.hidden = YES;
    void (^bind)(GCControllerButtonInput *, MKButton) =
        ^(GCControllerButtonInput *input, MKButton button) {
        input.pressedChangedHandler = ^(GCControllerButtonInput *b, float value, BOOL pressed) {
            [MKCoreSession.sharedSession setButton:button pressed:pressed];
        };
    };
    bind(pad.buttonA, MKButtonA); bind(pad.buttonB, MKButtonB);
    bind(pad.buttonX, MKButtonX); bind(pad.buttonY, MKButtonY);
    bind(pad.dpad.up, MKButtonUp); bind(pad.dpad.down, MKButtonDown);
    bind(pad.dpad.left, MKButtonLeft); bind(pad.dpad.right, MKButtonRight);
    bind(pad.leftShoulder, MKButtonL); bind(pad.rightShoulder, MKButtonR);
    bind(pad.leftTrigger, MKButtonZL); bind(pad.rightTrigger, MKButtonZR);
    if (@available(iOS 15.0, *)) {
        bind(pad.buttonMenu, MKButtonStart);
        bind(pad.buttonOptions, MKButtonSelect);
    }
    pad.leftThumbstick.valueChangedHandler =
        ^(GCControllerDirectionPad *dpad, float x, float y) {
            [MKCoreSession.sharedSession setAnalog:0 x:x y:y];
        };
    pad.rightThumbstick.valueChangedHandler =
        ^(GCControllerDirectionPad *dpad, float x, float y) {
            [MKCoreSession.sharedSession setAnalog:1 x:x y:y];
        };
}

- (BOOL)canBecomeFirstResponder { return YES; }
- (NSArray<UIKeyCommand *> *)keyCommands {
    NSMutableArray *commands = [NSMutableArray array];
    NSDictionary<NSString *, NSNumber *> *map = @{
        @"x": @(MKButtonA), @"z": @(MKButtonB), @"s": @(MKButtonX), @"a": @(MKButtonY),
        @"q": @(MKButtonL), @"w": @(MKButtonR), @"1": @(MKButtonZL), @"2": @(MKButtonZR),
        UIKeyInputUpArrow: @(MKButtonUp), UIKeyInputDownArrow: @(MKButtonDown),
        UIKeyInputLeftArrow: @(MKButtonLeft), UIKeyInputRightArrow: @(MKButtonRight),
        @"\r": @(MKButtonStart), @" ": @(MKButtonSelect),
    };
    for (NSString *key in map) {
        [commands addObject:[UIKeyCommand keyCommandWithInput:key
                                                modifierFlags:0
                                                       action:@selector(keyDown:)]];
    }
    return commands;
}
- (void)keyDown:(UIKeyCommand *)command {
    // UIKeyCommand has no key-up; pulse the button.
    static NSDictionary<NSString *, NSNumber *> *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{@"x": @(MKButtonA), @"z": @(MKButtonB), @"s": @(MKButtonX), @"a": @(MKButtonY),
                @"q": @(MKButtonL), @"w": @(MKButtonR), @"1": @(MKButtonZL), @"2": @(MKButtonZR),
                UIKeyInputUpArrow: @(MKButtonUp), UIKeyInputDownArrow: @(MKButtonDown),
                UIKeyInputLeftArrow: @(MKButtonLeft), UIKeyInputRightArrow: @(MKButtonRight),
                @"\r": @(MKButtonStart), @" ": @(MKButtonSelect)};
    });
    MKButton button = (MKButton)map[command.input].integerValue;
    [MKCoreSession.sharedSession setButton:button pressed:YES];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       [MKCoreSession.sharedSession setButton:button pressed:NO];
                   });
}

// MARK: Pause menu

- (void)showMenu {
    [MKCoreSession.sharedSession setPaused:YES];
    UIAlertController *menu =
        [UIAlertController alertControllerWithTitle:nil
                                            message:nil
                                     preferredStyle:UIAlertControllerStyleActionSheet];
    __weak MKPlayViewController *weakSelf = self;
    void (^resume)(void) = ^{
        [MKCoreSession.sharedSession setPaused:NO];
    };
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"play.resume", nil)
                                              style:UIAlertActionStyleCancel
                                            handler:^(UIAlertAction *a) { resume(); }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"play.saveState", nil)
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
                                                [weakSelf stateMenuSaving:YES];
                                            }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"play.loadState", nil)
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
                                                [weakSelf stateMenuSaving:NO];
                                            }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"play.speed", nil)
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
                                                [weakSelf speedMenu];
                                            }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"play.screenshot", nil)
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
                                                [MKCoreSession.sharedSession setPaused:NO];
                                                [MKCoreSession.sharedSession
                                                    captureScreenshotWithCompletion:^(UIImage *image) {
                                                        if (!image) return;
                                                        UIActivityViewController *share =
                                                            [[UIActivityViewController alloc]
                                                                initWithActivityItems:@[image]
                                                                applicationActivities:nil];
                                                        share.popoverPresentationController.sourceView =
                                                            weakSelf.view;
                                                        [weakSelf presentViewController:share
                                                                               animated:YES
                                                                             completion:nil];
                                                    }];
                                            }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"play.cheats", nil)
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) { [weakSelf cheatMenu]; }]];
    [menu addAction:[UIAlertAction
                         actionWithTitle:self.swapScreen ? NSLocalizedString(@"play.unswapScreens", nil) : NSLocalizedString(@"play.swapScreens", nil)
                                   style:UIAlertActionStyleDefault
                                 handler:^(UIAlertAction *a) {
                                     weakSelf.swapScreen = !weakSelf.swapScreen;
                                     [MKCoreSession.sharedSession setSwapScreen:weakSelf.swapScreen];
                                     resume();
                                 }]];
    [menu addAction:[UIAlertAction
                         actionWithTitle:self.singleScreen ? NSLocalizedString(@"play.dualScreen", nil) : NSLocalizedString(@"play.singleScreen", nil)
                                   style:UIAlertActionStyleDefault
                                 handler:^(UIAlertAction *a) {
                                     weakSelf.singleScreen = !weakSelf.singleScreen;
                                     [MKCoreSession.sharedSession setSingleScreen:weakSelf.singleScreen];
                                     resume();
                                 }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"play.quit", nil)
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *a) { [weakSelf quit]; }]];
    menu.popoverPresentationController.sourceView = self.view;
    menu.popoverPresentationController.sourceRect = CGRectMake(12, 12, 40, 40);
    [self presentViewController:menu animated:YES completion:nil];
}

- (void)speedMenu {
    UIAlertController *menu =
        [UIAlertController alertControllerWithTitle:NSLocalizedString(@"play.speed", nil)
                                            message:nil
                                     preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSNumber *speed in @[@0.5, @1, @2, @3, @4]) {
        NSString *title = [NSString stringWithFormat:@"%@%@x",
                           [speed doubleValue] == self.speedMultiplier ? @"✓ " : @"　",
                           speed];
        [menu addAction:[UIAlertAction actionWithTitle:title
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *a) {
                                                    self.speedMultiplier = [speed doubleValue];
                                                    [MKCoreSession.sharedSession
                                                        setSpeedMultiplier:self.speedMultiplier];
                                                    [MKCoreSession.sharedSession setPaused:NO];
                                                }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                                              style:UIAlertActionStyleCancel
                                            handler:^(UIAlertAction *a) {
                                                [MKCoreSession.sharedSession setPaused:NO];
                                            }]];
    menu.popoverPresentationController.sourceView = self.view;
    menu.popoverPresentationController.sourceRect = CGRectMake(12, 12, 40, 40);
    [self presentViewController:menu animated:YES completion:nil];
}

- (void)stateMenuSaving:(BOOL)saving {
    // Emulation stays paused while picking; unpause before save/load
    // so the thumbnail screenshot gets a rendered frame and the core
    // can process the signal in RunLoop.
    MKStateSlotsViewController *slots =
        [[MKStateSlotsViewController alloc] initWithSaving:saving];
    __weak MKPlayViewController *weakSelf = self;
    slots.onCancel = ^{
        [MKCoreSession.sharedSession setPaused:NO];
    };
    slots.onSelect = ^(NSInteger slot) {
        [MKCoreSession.sharedSession setPaused:NO];
        NSString *error = nil;
        BOOL ok = saving
            ? [MKCoreSession.sharedSession saveStateSlot:slot error:&error]
            : [MKCoreSession.sharedSession loadStateSlot:slot error:&error];
        if (!ok && error) {
            MKPlayViewController *self_ = weakSelf;
            if (!self_) return;
            [MKCoreSession.sharedSession setPaused:YES];
            UIAlertController *alert = [UIAlertController
                alertControllerWithTitle:NSLocalizedString(@"state.error.title", nil)
                                 message:error
                          preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction
                actionWithTitle:NSLocalizedString(@"common.close", nil)
                          style:UIAlertActionStyleDefault
                        handler:^(UIAlertAction *a) {
                            [MKCoreSession.sharedSession setPaused:NO];
                        }]];
            [self_ presentViewController:alert animated:YES completion:nil];
        }
    };
    UINavigationController *nav =
        [[UINavigationController alloc] initWithRootViewController:slots];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)cheatMenu {
    NSArray<NSDictionary<NSString *, id> *> *cheats = MKCoreSession.sharedSession.cheats;
    UIAlertController *menu =
        [UIAlertController alertControllerWithTitle:NSLocalizedString(@"play.cheats", nil)
                                            message:cheats.count
                                                        ? nil
                                                        : NSLocalizedString(@"play.cheats.empty", nil)
                                     preferredStyle:UIAlertControllerStyleActionSheet];
    __weak MKPlayViewController *weakSelf = self;
    [cheats enumerateObjectsUsingBlock:^(NSDictionary<NSString *, id> *cheat, NSUInteger idx,
                                         BOOL *stop) {
        BOOL enabled = [cheat[@"enabled"] boolValue];
        NSString *title = [NSString stringWithFormat:@"%@ %@", enabled ? @"✓" : @"　", cheat[@"name"]];
        [menu addAction:[UIAlertAction actionWithTitle:title
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *a) {
                                                    [MKCoreSession.sharedSession
                                                        setCheatEnabled:!enabled
                                                                atIndex:(NSInteger)idx];
                                                    [weakSelf cheatMenu];
                                                }]];
    }];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.close", nil)
                                              style:UIAlertActionStyleCancel
                                            handler:^(UIAlertAction *a) {
                                                [MKCoreSession.sharedSession setPaused:NO];
                                            }]];
    menu.popoverPresentationController.sourceView = self.view;
    menu.popoverPresentationController.sourceRect = CGRectMake(12, 12, 40, 40);
    [self presentViewController:menu animated:YES completion:nil];
}

@end
