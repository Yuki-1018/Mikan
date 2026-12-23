#import "MKPlayViewController.h"
#import "MKCore.h"
#import "MKPrefs.h"
#import "MKButtonMappingViewController.h"
#import "MKExternalDisplay.h"
#import <ReplayKit/ReplayKit.h>
#import <CoreMotion/CoreMotion.h>
#import <GameController/GameController.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>

// MARK: - Metal-backed view

@interface MKMetalView : UIView
@end
@implementation MKMetalView
+ (Class)layerClass { return CAMetalLayer.class; }
@end

// MARK: - Touch controls
//
// Real-hardware-inspired arrangement, drawn and arranged for
// Mikan: the two game screens are placed exactly via the core's
// custom layout and the controls live in the margins around them
// (circle pad above d-pad left of the bottom screen, ABXY right,
// SELECT / menu / START below it, shoulders at the top corners),
// so nothing covers the gameplay or the touchscreen. Translucent
// dark glass shapes, orange pressed state, SF Symbol menu icon.
// A single overlay view owns all touches so a finger can slide
// between buttons (e.g. Y -> A, or roll around the ABXY diamond),
// hold combinations, and use the d-pad diagonally. Touches that
// miss every control fall through to the 3DS touchscreen.

static UIColor *MKPadIdleColor(void) {
    return [UIColor colorWithWhite:0.08 alpha:0.28];
}
static UIColor *MKPadPressedColor(void) {
    // User-chosen accent (Settings > Appearance), default mikan orange.
    return [MKPrefs.accentColor colorWithAlphaComponent:0.85];
}

@interface MKPadButton : UIView
/// Physical on-screen slot (@"A", @"ZL", ...); the 3DS button it
/// sends is user-remappable (MKPrefs touchButtonForSlot:).
@property (nonatomic, copy) NSString *slotID;
@property (nonatomic, assign) MKButton button;
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, assign) BOOL pressed;
- (instancetype)initWithTitle:(NSString *)title button:(MKButton)button;
@end
@implementation MKPadButton
- (instancetype)initWithTitle:(NSString *)title button:(MKButton)button {
    if (self = [super initWithFrame:CGRectZero]) {
        _button = button;
        self.userInteractionEnabled = NO;
        self.backgroundColor = MKPadIdleColor();
        self.layer.borderWidth = 1;
        self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.25].CGColor;
        _label = [UILabel new];
        _label.text = title;
        _label.textColor = [UIColor colorWithWhite:1 alpha:0.92];
        _label.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        _label.textAlignment = NSTextAlignmentCenter;
        [self addSubview:_label];
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = title;
        self.accessibilityTraits = UIAccessibilityTraitButton;
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.label.frame = self.bounds;
    CGFloat h = self.bounds.size.height;
    self.layer.cornerRadius = h / 2;
    CGFloat fontSize = self.label.text.length > 2 ? h * 0.34 : h * 0.42;
    self.label.font = [UIFont systemFontOfSize:MAX(11, fontSize)
                                        weight:UIFontWeightSemibold];
}
- (void)setPressed:(BOOL)pressed {
    if (_pressed == pressed) return;
    _pressed = pressed;
    self.backgroundColor = pressed ? MKPadPressedColor() : MKPadIdleColor();
    self.transform = pressed ? CGAffineTransformMakeScale(0.93, 0.93)
                             : CGAffineTransformIdentity;
}
/// VoiceOver double-tap: a short press of the mapped button, so
/// the button trait is real. (Holding / combinations still need
/// touch or a controller.)
- (BOOL)accessibilityActivate {
    NSInteger mapped = self.slotID
        ? [MKPrefs touchButtonForSlot:self.slotID] : self.button;
    if (mapped < 0) return NO;
    self.pressed = YES;
    [MKCoreSession.sharedSession setButton:(MKButton)mapped pressed:YES];
    __weak MKPadButton *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        weakSelf.pressed = NO;
        [MKCoreSession.sharedSession setButton:(MKButton)mapped
                                       pressed:NO];
    });
    return YES;
}
@end

// One cross-shaped d-pad (drawn, no assets). pressedMask bits:
// 1 up, 2 down, 4 left, 8 right; diagonals set two bits.
@interface MKDpadView : UIView
@property (nonatomic, assign) NSUInteger pressedMask;
@end
@implementation MKDpadView
- (instancetype)initWithFrame:(CGRect)frame {
    if (self = [super initWithFrame:frame]) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = @"D-pad";
    }
    return self;
}
- (void)setPressedMask:(NSUInteger)mask {
    if (_pressedMask == mask) return;
    _pressedMask = mask;
    [self setNeedsDisplay];
}
- (void)drawRect:(CGRect)rect {
    CGFloat w = rect.size.width, h = rect.size.height;
    CGFloat arm = MIN(w, h) * 0.34;
    CGFloat cx = w / 2, cy = h / 2;
    CGFloat x0 = cx - arm / 2, x1 = cx + arm / 2;
    CGFloat y0 = cy - arm / 2, y1 = cy + arm / 2;
    // Cross outline (12 points), rounded by the stroke join.
    UIBezierPath *cross = [UIBezierPath bezierPath];
    CGPoint pts[] = {{x0, 0}, {x1, 0}, {x1, y0}, {w, y0}, {w, y1}, {x1, y1},
                     {x1, h}, {x0, h}, {x0, y1}, {0, y1}, {0, y0}, {x0, y0}};
    [cross moveToPoint:pts[0]];
    for (int i = 1; i < 12; i++) [cross addLineToPoint:pts[i]];
    [cross closePath];
    [MKPadIdleColor() setFill];
    [cross fill];
    // Pressed arms.
    [MKPadPressedColor() setFill];
    if (self.pressedMask & 1) UIRectFill(CGRectMake(x0, 0, arm, cy));
    if (self.pressedMask & 2) UIRectFill(CGRectMake(x0, cy, arm, cy));
    if (self.pressedMask & 4) UIRectFill(CGRectMake(0, y0, cx, arm));
    if (self.pressedMask & 8) UIRectFill(CGRectMake(cx, y0, cx, arm));
    cross.lineWidth = 1;
    cross.lineJoinStyle = kCGLineJoinRound;
    [[UIColor colorWithWhite:1 alpha:0.25] setStroke];
    [cross stroke];
    // Chevrons.
    [[UIColor colorWithWhite:1 alpha:0.85] setStroke];
    CGFloat c = arm * 0.22, d = arm * 0.62;
    struct { CGFloat x, y, dx, dy; } chev[] = {
        {cx, d, 0, -1}, {cx, h - d, 0, 1}, {d, cy, -1, 0}, {w - d, cy, 1, 0}};
    for (int i = 0; i < 4; i++) {
        UIBezierPath *p = [UIBezierPath bezierPath];
        CGFloat px = chev[i].x, py = chev[i].y;
        CGFloat dx = chev[i].dx, dy = chev[i].dy;
        [p moveToPoint:CGPointMake(px - dy * c - dx * c, py - dx * c - dy * c)];
        [p addLineToPoint:CGPointMake(px + dx * c, py + dy * c)];
        [p addLineToPoint:CGPointMake(px + dy * c - dx * c, py + dx * c - dy * c)];
        p.lineWidth = 2;
        p.lineCapStyle = kCGLineCapRound;
        p.lineJoinStyle = kCGLineJoinRound;
        [p stroke];
    }
}
@end

@interface MKStickView : UIView
@property (nonatomic, assign) NSInteger index; // 0 circle pad, 1 c-stick
@property (nonatomic, strong) UIView *knob;
- (instancetype)initWithIndex:(NSInteger)index;
- (void)setVectorX:(CGFloat)dx y:(CGFloat)dy; // -1..1, y down
- (void)resetAnimated:(BOOL)animated;
@end
@implementation MKStickView
- (instancetype)initWithIndex:(NSInteger)index {
    if (self = [super initWithFrame:CGRectZero]) {
        _index = index;
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.22];
        self.layer.borderWidth = 1;
        self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.25].CGColor;
        _knob = [UIView new];
        _knob.backgroundColor = [UIColor colorWithWhite:1 alpha:0.45];
        _knob.layer.borderWidth = 1;
        _knob.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.5].CGColor;
        [self addSubview:_knob];
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = index == 0 ? @"Circle Pad" : @"C-Stick";
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = self.bounds.size.width / 2;
    [self setVectorX:0 y:0];
}
- (void)setVectorX:(CGFloat)dx y:(CGFloat)dy {
    CGFloat radius = self.bounds.size.width / 2;
    CGFloat knobSize = self.bounds.size.width * 0.46;
    self.knob.frame = CGRectMake(radius + dx * radius * 0.52 - knobSize / 2,
                                 radius + dy * radius * 0.52 - knobSize / 2,
                                 knobSize, knobSize);
    self.knob.layer.cornerRadius = knobSize / 2;
}
- (void)resetAnimated:(BOOL)animated {
    // Visual only: the play controller owns analog aggregation
    // (touch vs external pad) and is notified by MKControlsView.
    if (animated) {
        [UIView animateWithDuration:0.15 animations:^{ [self setVectorX:0 y:0]; }];
    } else {
        [self setVectorX:0 y:0];
    }
}
@end

// Touch assignment kinds stored per UITouch.
// Button touches carry the MKPadButton tag (100 + default button);
// these sentinels stay clear of that range.
enum { MKTouchNone = -1, MKTouchDpad = 1000, MKTouchStick0 = 1001, MKTouchStick1 = 1002 };

@interface MKControlsView : UIView
@property (nonatomic, strong) NSMutableArray<MKPadButton *> *buttons;
@property (nonatomic, strong) MKDpadView *dpad;
@property (nonatomic, strong) MKStickView *circlePad;
@property (nonatomic, strong) MKStickView *cStick;
@property (nonatomic, strong) NSMapTable<UITouch *, NSNumber *> *touchKinds;
/// 3DS buttons currently held via touch (after remapping), so
/// changes are applied exactly once even when two slots send the
/// same button.
@property (nonatomic, strong) NSMutableSet<NSNumber *> *activeButtons;
@property (nonatomic, strong) UIImpactFeedbackGenerator *haptics;
/// Notified instead of writing the core directly, so the play
/// controller can union touch with keyboard/gamepad sources.
@property (nonatomic, copy, nullable) void (^onButtonsChanged)(void);
@property (nonatomic, copy, nullable) void (^onAnalogChanged)(NSInteger, CGPoint);
- (void)releaseAll;
@end
@implementation MKControlsView
- (instancetype)initWithFrame:(CGRect)frame {
    if (self = [super initWithFrame:frame]) {
        self.multipleTouchEnabled = YES;
        self.backgroundColor = UIColor.clearColor;
        _buttons = [NSMutableArray array];
        _touchKinds = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsWeakMemory
                                            valueOptions:NSPointerFunctionsStrongMemory];
        _activeButtons = [NSMutableSet set];
        _haptics = [[UIImpactFeedbackGenerator alloc]
            initWithStyle:UIImpactFeedbackStyleLight];
    }
    return self;
}
// Only claim touches that land on a control (with a small expanded
// hit area); everything else reaches the 3DS touchscreen below.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || !self.userInteractionEnabled) return nil;
    return [self kindForPoint:point] != MKTouchNone ? self : nil;
}
- (NSInteger)kindForPoint:(CGPoint)point {
    __block NSInteger best = MKTouchNone;
    __block CGFloat bestScore = CGFLOAT_MAX;
    void (^consider)(CGRect, NSInteger) = ^(CGRect frame, NSInteger kind) {
        // At least a 44pt hit area in each dimension (SELECT/START
        // pills are 28pt tall, shoulders and ABXY shrink below 44
        // on small screens / at small controller scale) without
        // changing any visual frame. Overlaps resolve to the
        // nearest control center below.
        CGFloat expandX = MAX(7, (44 - frame.size.width) / 2);
        CGFloat expandY = MAX(7, (44 - frame.size.height) / 2);
        CGRect expanded = CGRectInset(frame, -expandX, -expandY);
        if (!CGRectContainsPoint(expanded, point)) return;
        CGFloat dx = point.x - CGRectGetMidX(frame);
        CGFloat dy = point.y - CGRectGetMidY(frame);
        CGFloat score = hypot(dx, dy) / MAX(frame.size.width, frame.size.height);
        if (score < bestScore) { bestScore = score; best = kind; }
    };
    for (MKPadButton *button in self.buttons)
        consider(button.frame, button.tag);
    consider(self.dpad.frame, MKTouchDpad);
    consider(self.circlePad.frame, MKTouchStick0);
    consider(self.cStick.frame, MKTouchStick1);
    return best;
}
- (NSUInteger)dpadMaskForPoint:(CGPoint)point {
    CGRect frame = self.dpad.frame;
    CGFloat dx = point.x - CGRectGetMidX(frame);
    CGFloat dy = point.y - CGRectGetMidY(frame);
    CGFloat dead = frame.size.width * 0.10;
    if (hypot(dx, dy) < dead) return 0;
    NSUInteger mask = 0;
    // Wide diagonal sectors so rolling the thumb gives 8-way input.
    if (fabs(dx) > fabs(dy) * 0.45) mask |= dx < 0 ? 4 : 8;
    if (fabs(dy) > fabs(dx) * 0.45) mask |= dy < 0 ? 1 : 2;
    return mask;
}
- (void)updateStick:(MKStickView *)stick withPoint:(CGPoint)point {
    CGRect frame = stick.frame;
    CGFloat radius = frame.size.width / 2;
    CGFloat dx = (point.x - CGRectGetMidX(frame)) / radius;
    CGFloat dy = (point.y - CGRectGetMidY(frame)) / radius;
    CGFloat length = hypot(dx, dy);
    const CGFloat deadzone = 0.12;
    if (length < deadzone) {
        dx = dy = 0;
    } else {
        CGFloat scaled = MIN(1, (length - deadzone) / (1 - deadzone));
        dx = dx / length * scaled;
        dy = dy / length * scaled;
    }
    [stick setVectorX:dx y:dy];
    [MKCoreSession.sharedSession setAnalog:stick.index x:(float)dx y:(float)-dy];
}
// Recompute the full pressed set from every active touch and apply
// only the changes, so sliding between buttons and holding
// combinations both work.
- (void)refreshPressedWithEvent:(UIEvent *)event {
    NSMutableSet<NSNumber *> *pressed = [NSMutableSet set];
    NSMutableSet<NSNumber *> *touchedTags = [NSMutableSet set];
    NSUInteger dpadMask = 0;
    for (UITouch *touch in event.allTouches) {
        NSNumber *kindNumber = [self.touchKinds objectForKey:touch];
        if (!kindNumber) continue;
        if (touch.phase == UITouchPhaseEnded ||
            touch.phase == UITouchPhaseCancelled)
            continue;
        NSInteger kind = kindNumber.integerValue;
        CGPoint point = [touch locationInView:self];
        if (kind == MKTouchDpad) {
            dpadMask |= [self dpadMaskForPoint:point];
        } else if (kind == MKTouchStick0) {
            [self updateStick:self.circlePad withPoint:point];
        } else if (kind == MKTouchStick1) {
            [self updateStick:self.cStick withPoint:point];
        } else if (kind != MKTouchNone) {
            [touchedTags addObject:@(kind)];
            MKPadButton *button = (MKPadButton *)[self viewWithTag:kind];
            NSInteger mapped = button
                ? [MKPrefs touchButtonForSlot:button.slotID] : -1;
            if (mapped >= 0) [pressed addObject:@(mapped)];
        }
    }
    struct { NSUInteger bit; NSString *slot; } dirs[] = {
        {1, @"UP"}, {2, @"DOWN"}, {4, @"LEFT"}, {8, @"RIGHT"}};
    for (int i = 0; i < 4; i++) {
        if (!(dpadMask & dirs[i].bit)) continue;
        NSInteger mapped = [MKPrefs touchButtonForSlot:dirs[i].slot];
        if (mapped >= 0) [pressed addObject:@(mapped)];
    }
    BOOL newPress = NO;
    for (MKPadButton *button in self.buttons) {
        BOOL now = [touchedTags containsObject:@(button.tag)];
        if (now && !button.pressed) newPress = YES;
        button.pressed = now;
    }
    if (dpadMask & ~self.dpad.pressedMask) newPress = YES;
    self.dpad.pressedMask = dpadMask;
    self.activeButtons = pressed;
    if (self.onButtonsChanged) self.onButtonsChanged();
    if (newPress) {
        [self.haptics prepare];
        [self.haptics impactOccurredWithIntensity:0.6];
    }
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self.haptics prepare];
    for (UITouch *touch in touches) {
        NSInteger kind = [self kindForPoint:[touch locationInView:self]];
        [self.touchKinds setObject:@(kind) forKey:touch];
    }
    [self refreshPressedWithEvent:event];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    // Buttons and the d-pad follow the finger (slide/roll); sticks
    // stay captured by the touch that grabbed them.
    for (UITouch *touch in touches) {
        NSInteger kind = [[self.touchKinds objectForKey:touch] integerValue];
        if (kind == MKTouchStick0 || kind == MKTouchStick1) continue;
        NSInteger next = [self kindForPoint:[touch locationInView:self]];
        if (next == MKTouchStick0 || next == MKTouchStick1) next = MKTouchNone;
        [self.touchKinds setObject:@(next) forKey:touch];
    }
    [self refreshPressedWithEvent:event];
}
- (void)endTouches:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *touch in touches) {
        NSInteger kind = [[self.touchKinds objectForKey:touch] integerValue];
        if (kind == MKTouchStick0) {
            [self.circlePad resetAnimated:YES];
            if (self.onAnalogChanged) self.onAnalogChanged(0, CGPointZero);
        }
        if (kind == MKTouchStick1) {
            [self.cStick resetAnimated:YES];
            if (self.onAnalogChanged) self.onAnalogChanged(1, CGPointZero);
        }
        [self.touchKinds removeObjectForKey:touch];
    }
    [self refreshPressedWithEvent:event];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self endTouches:touches withEvent:event];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self endTouches:touches withEvent:event];
}
- (void)releaseAll {
    [self.touchKinds removeAllObjects];
    for (MKPadButton *button in self.buttons) button.pressed = NO;
    self.dpad.pressedMask = 0;
    [self.activeButtons removeAllObjects];
    [self.circlePad resetAnimated:NO];
    [self.cStick resetAnimated:NO];
    if (self.onAnalogChanged) {
        self.onAnalogChanged(0, CGPointZero);
        self.onAnalogChanged(1, CGPointZero);
    }
    if (self.onButtonsChanged) self.onButtonsChanged();
}
@end

// MARK: - Save-state slot picker
// Manual slots 1-5 (save + load) and, when loading, the auto-save
// rotation slots 6-10 newest first. Every row shows its screenshot
// thumbnail and date, or Empty / Incompatible; empty and invalid
// slots cannot be loaded.
@interface MKStateSlotsViewController : UITableViewController
    <UIAdaptivePresentationControllerDelegate>
@property (nonatomic, assign) BOOL saving;
@property (nonatomic, assign) BOOL finished;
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

// Every exit path must resume the game exactly once: Cancel button,
// swipe-to-dismiss of the sheet, or selecting a slot. The swipe path
// previously never called onCancel, leaving the game paused forever.
- (void)finishWithCancel {
    if (self.finished) return;
    self.finished = YES;
    void (^onCancel)(void) = self.onCancel;
    if (onCancel) onCancel();
}
- (void)cancelTapped {
    [self dismissViewControllerAnimated:YES completion:^{
        [self finishWithCancel];
    }];
}
- (void)presentationControllerDidDismiss:
    (UIPresentationController *)presentationController {
    [self finishWithCancel];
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
    MKStateSlotStatus status =
        [MKCoreSession.sharedSession stateSlotStatus:slot];
    if (!self.saving && status != MKStateSlotReady)
        return;
    void (^onSelect)(NSInteger) = self.onSelect;
    void (^proceed)(void) = ^{
        if (self.finished) return;
        self.finished = YES;
        [self dismissViewControllerAnimated:YES completion:^{
            if (onSelect) onSelect(slot);
        }];
    };
    // Mistap protection: overwriting a filled slot destroys that state,
    // and loading replaces current progress. Empty-slot saves are safe.
    BOOL confirm = self.saving ? (status == MKStateSlotReady) : YES;
    if (!confirm) {
        proceed();
        return;
    }
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:NSLocalizedString(
                                     self.saving ? @"confirm.overwriteState.title"
                                                 : @"confirm.loadState.title",
                                     nil)
                         message:NSLocalizedString(
                                     self.saving ? @"confirm.overwriteState.message"
                                                 : @"confirm.loadState.message",
                                     nil)
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction
                         actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                                   style:UIAlertActionStyleCancel
                                 handler:nil]];
    [alert addAction:[UIAlertAction
                         actionWithTitle:NSLocalizedString(
                                             self.saving ? @"confirm.overwrite"
                                                         : @"play.loadState",
                                             nil)
                                   style:UIAlertActionStyleDestructive
                                 handler:^(__unused UIAlertAction *a) {
                                     proceed();
                                 }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

// MARK: - Play view controller

@interface MKPlayViewController () <RPPreviewViewControllerDelegate>
@property (nonatomic, strong) NSURL *gameURL;
@property (nonatomic, strong) NSString *bootPath;
@property (nonatomic, strong) MKMetalView *metalView;
@property (nonatomic, strong) MKControlsView *controlsView;
@property (nonatomic, strong) UIButton *menuButton;
@property (nonatomic, strong) UIButton *restoreControlsButton;
@property (nonatomic, assign) BOOL controlsHiddenByUser;
@property (nonatomic, assign) BOOL externalControllerConnected;
@property (nonatomic, assign) BOOL restoreButtonDragged;
@property (nonatomic, assign) BOOL restoreButtonMoved;
@property (nonatomic, strong) CMMotionManager *motionManager;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL autoPaused;
@property (nonatomic, assign) BOOL swapScreen;
@property (nonatomic, assign) BOOL singleScreen;
@property (nonatomic, assign) double speedMultiplier;
@property (nonatomic, strong) UILabel *perfLabel;
@property (nonatomic, strong) NSTimer *perfTimer;
@property (nonatomic, assign) BOOL perfOverlay;
@property (nonatomic, assign) uint64_t titleID;
@property (nonatomic, assign) BOOL recording;
// Layout editing (drag-to-position), in game or standalone.
@property (nonatomic, assign) BOOL editOnly;
@property (nonatomic, assign) BOOL editingLayout;
@property (nonatomic, strong) UIView *editBar;
@property (nonatomic, strong) UILabel *editHintLabel;
@property (nonatomic, strong) UIView *topPlaceholder;
@property (nonatomic, strong) UIView *bottomPlaceholder;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSValue *> *defaultCenters;
@property (nonatomic, assign) CGRect screenTopRect;
@property (nonatomic, assign) CGRect screenBottomRect;
@property (nonatomic, assign) BOOL layoutPortrait;
@property (nonatomic, copy) NSString *dragControlID;
@property (nonatomic, assign) CGPoint dragStartCenter;
@property (nonatomic, assign) CGPoint dragStartPoint;
@property (nonatomic, strong) UIPanGestureRecognizer *editPanGesture;
/// Per-source held sets, unioned in refreshInput.
@property (nonatomic, strong) NSMutableArray<GCController *> *controllers;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSSet<NSNumber *> *> *controllerButtonStates;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray<NSValue *> *> *controllerAnalogStates;
@property (nonatomic, strong) NSMutableSet<NSString *> *keyboardKeys;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *appliedButtons;
@property (nonatomic, assign) CGPoint touchAnalog0, touchAnalog1;
@property (nonatomic, strong) NSTimer *rewindTimer;
@property (nonatomic, strong) UILabel *rewindLabel;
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

- (instancetype)initForLayoutEditing {
    if (self = [super initWithNibName:nil bundle:nil]) {
        _editOnly = YES;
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
    _defaultCenters = [NSMutableDictionary dictionary];
    if (_editOnly) {
        // Screen placeholders so the editor shows exactly where the
        // two game screens sit in the real layout.
        _topPlaceholder = [self makeScreenPlaceholderWithTitle:@"400 × 240"];
        _bottomPlaceholder = [self makeScreenPlaceholderWithTitle:@"320 × 240"];
        [self.view addSubview:_topPlaceholder];
        [self.view addSubview:_bottomPlaceholder];
    }

    _controlsView = [MKControlsView new];
    _controlsView.frame = self.view.bounds;
    _controlsView.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_controlsView];
    [self buildControls];
    __weak MKPlayViewController *inputWeakSelf = self;
    _controlsView.onButtonsChanged = ^{ [inputWeakSelf refreshInput]; };
    _controlsView.onAnalogChanged = ^(NSInteger index, CGPoint point) {
        MKPlayViewController *self_ = inputWeakSelf;
        if (!self_) return;
        if (index == 0) self_.touchAnalog0 = point;
        else self_.touchAnalog1 = point;
        [self_ refreshAnalog];
    };
    // User controller opacity (Settings > Appearance). The menu and
    // restore buttons stay fully visible so they are always findable.
    _controlsView.alpha = (CGFloat)MKPrefs.controllerOpacity;

    _menuButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_menuButton setImage:[UIImage systemImageNamed:@"line.3.horizontal"]
                 forState:UIControlStateNormal];
    _menuButton.tintColor = [UIColor colorWithWhite:1 alpha:0.8];
    _menuButton.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.28];
    _menuButton.layer.borderWidth = 1;
    _menuButton.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.25].CGColor;
    _menuButton.imageView.contentMode = UIViewContentModeScaleAspectFit;
    _menuButton.accessibilityLabel = NSLocalizedString(@"play.menu", nil);
    [_menuButton addTarget:self action:@selector(showMenu)
          forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_menuButton];

    // Temporary control hiding must never trap the user: this small
    // semi-transparent button stays on screen while controls are
    // hidden. Tap restores the controls, drag moves it out of the
    // way, long-press opens the pause menu (which also restores).
    // A three-finger tap anywhere toggles hiding as well, and
    // rotation / pause menu / game start always restore.
    _restoreControlsButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_restoreControlsButton
        setImage:[UIImage systemImageNamed:@"gamecontroller"]
        forState:UIControlStateNormal];
    _restoreControlsButton.tintColor = [UIColor colorWithWhite:1 alpha:0.75];
    _restoreControlsButton.backgroundColor =
        [UIColor colorWithWhite:0.08 alpha:0.35];
    _restoreControlsButton.layer.borderWidth = 1;
    _restoreControlsButton.layer.borderColor =
        [UIColor colorWithWhite:1 alpha:0.25].CGColor;
    _restoreControlsButton.accessibilityLabel =
        NSLocalizedString(@"play.showControls", nil);
    _restoreControlsButton.hidden = YES;
    [_restoreControlsButton addTarget:self
                               action:@selector(restoreControlsTapped)
                     forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *drag = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(restoreControlsDragged:)];
    drag.cancelsTouchesInView = NO;
    [_restoreControlsButton addGestureRecognizer:drag];
    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(restoreControlsLongPressed:)];
    [_restoreControlsButton addGestureRecognizer:longPress];
    [self.view addSubview:_restoreControlsButton];

    _perfLabel = [UILabel new];
    _perfLabel.font = [UIFont monospacedDigitSystemFontOfSize:10 weight:UIFontWeightMedium];
    _perfLabel.numberOfLines = 0;
    _perfLabel.lineBreakMode = NSLineBreakByCharWrapping;
    _perfLabel.textColor = UIColor.whiteColor;
    _perfLabel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
    _perfLabel.hidden = YES;
    _perfLabel.userInteractionEnabled = NO;
    [self.view addSubview:_perfLabel];
    self.perfOverlay = [NSUserDefaults.standardUserDefaults boolForKey:@"MKPerfOverlay"];
    if (self.perfOverlay && !_editOnly) [self setPerfOverlayEnabled:YES];

    [self buildEditBar];

    UITapGestureRecognizer *threeFingerTap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(threeFingerTapped:)];
    threeFingerTap.numberOfTouchesRequired = 3;
    threeFingerTap.cancelsTouchesInView = NO;
    [self.view addGestureRecognizer:threeFingerTap];

    // Rewind: two-finger long-press and hold steps back through the
    // snapshot buffer (Settings > Rewind). Also in the pause menu,
    // on the R key, and on an external controller's Home button.
    UILongPressGestureRecognizer *rewindHold =
        [[UILongPressGestureRecognizer alloc]
            initWithTarget:self action:@selector(rewindHoldChanged:)];
    rewindHold.numberOfTouchesRequired = 2;
    rewindHold.minimumPressDuration = 0.25;
    rewindHold.cancelsTouchesInView = NO;
    [self.view addGestureRecognizer:rewindHold];

    _rewindLabel = [UILabel new];
    _rewindLabel.font = [UIFont monospacedDigitSystemFontOfSize:13
                                                         weight:UIFontWeightSemibold];
    _rewindLabel.textColor = UIColor.whiteColor;
    _rewindLabel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
    _rewindLabel.textAlignment = NSTextAlignmentCenter;
    _rewindLabel.layer.cornerRadius = 8;
    _rewindLabel.layer.masksToBounds = YES;
    _rewindLabel.hidden = YES;
    _rewindLabel.userInteractionEnabled = NO;
    [self.view addSubview:_rewindLabel];

    if (_editOnly) return; // no core session in the layout editor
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
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(controllerDisconnected:)
                                               name:GCControllerDidDisconnectNotification
                                             object:nil];
    [self controllerChanged]; // already-connected gamepad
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
    // Room errors/disconnects must surface during gameplay too, not
    // only in Settings (which is not visible while playing).
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(roomError:)
                                               name:@"MKRoomErrorNotification"
                                             object:nil];
}

- (void)roomError:(NSNotification *)note {
    if (self.editOnly || !self.view.window) return;
    NSString *message = note.userInfo[@"message"];
    if (!message.length) return;
    [MKCoreSession.sharedSession setPaused:YES];
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:NSLocalizedString(@"settings.room", nil)
                                            message:message
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.close", nil)
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
                                                [MKCoreSession.sharedSession setPaused:NO];
                                            }]];
    if (self.presentedViewController) {
        // e.g. the pause menu is up; replace it with the error so the
        // disconnect is never silently swallowed.
        [self dismissViewControllerAnimated:NO completion:^{
            [self presentViewController:alert animated:YES completion:nil];
        }];
    } else {
        [self presentViewController:alert animated:YES completion:nil];
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.editOnly) {
        if (!self.editingLayout) [self enterLayoutEditing];
        return;
    }
    if (!self.started) {
        self.started = YES;
        [self startCore];
    }
    [self becomeFirstResponder]; // hardware keyboard
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CAMetalLayer *layer = (CAMetalLayer *)self.metalView.layer;
    CGSize size = self.view.bounds.size;
    CGFloat scale = UIScreen.mainScreen.nativeScale;
    layer.drawableSize = CGSizeMake(size.width * scale, size.height * scale);
    [self layoutControls];
    if (self.editingLayout) [self layoutEditBar];
    if (self.started && !self.editOnly) {
        [MKCoreSession.sharedSession resizeToPixelSize:layer.drawableSize
                                              portrait:size.height > size.width];
    }
}

- (void)viewWillTransitionToSize:(CGSize)size
       withTransitionCoordinator:
           (id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    // Never carry the hidden state across a rotation: the restore
    // button position is only meaningful for the old geometry.
    [self setControlsHiddenByUser:NO];
}

- (void)startCore {
    [self setControlsHiddenByUser:NO];
    CAMetalLayer *layer = (CAMetalLayer *)self.metalView.layer;
    CGSize size = self.view.bounds.size;
    CGFloat scale = UIScreen.mainScreen.nativeScale;
    layer.drawableSize = CGSizeMake(size.width * scale, size.height * scale);
    [self layoutControls];
    NSString *error = nil;
    BOOL started;
    if (self.bootPath) {
        started = [MKCoreSession.sharedSession startWithBootPath:self.bootPath
                                                      metalLayer:layer
                                                       pixelSize:layer.drawableSize
                                                           error:&error];
    } else {
        started = [MKCoreSession.sharedSession startWithGameURL:self.gameURL
                                                     metalLayer:layer
                                                      pixelSize:layer.drawableSize
                                                          error:&error];
    }
    if (started) {
        // Artic setup transfers system files and HOME Menu sessions
        // are long, hands-off operations: keep the screen awake so
        // iOS does not sleep mid-transfer. Restored in quit.
        if (MKCoreSession.sharedSession.articSession ||
            MKCoreSession.sharedSession.homeMenuSession)
            UIApplication.sharedApplication.idleTimerDisabled = YES;
        [self applyPerGameSettings];
        // External display already connected: attach + present.
        [MKExternalDisplay.sharedDisplay refresh];
    }
    // No resume prompt: auto saves rotate silently through their own
    // slots and are loaded from the menu's Load State list.
}

// Per-game settings (speed / screen swap / single screen) persist
// per title ID and are restored on every launch of that game.
- (uint64_t)resolveTitleID {
    if (self.titleID) return self.titleID;
    if (self.gameURL)
        self.titleID = [MKCoreSession titleIDForGameURL:self.gameURL];
    else if (self.bootPath &&
             [NSFileManager.defaultManager fileExistsAtPath:self.bootPath])
        self.titleID = [MKCoreSession
            titleIDForGameURL:[NSURL fileURLWithPath:self.bootPath]];
    if (!self.titleID) self.titleID = MKCoreSession.sharedSession.titleID;
    return self.titleID;
}

- (void)applyPerGameSettings {
    NSDictionary<NSString *, NSNumber *> *settings =
        [MKPrefs perGameSettingsForTitleID:[self resolveTitleID]];
    if (!settings) return;
    // Values come from user defaults (possibly iCloud-synced): only
    // trust numbers, and keep speed inside the menu's 0.5x-5x range.
    if ([settings[@"speed"] isKindOfClass:NSNumber.class]) {
        double speed = settings[@"speed"].doubleValue;
        if (isfinite(speed) && speed >= 0.5 && speed <= 5) {
            self.speedMultiplier = speed;
            [MKCoreSession.sharedSession setSpeedMultiplier:speed];
        }
    }
    if ([settings[@"swap"] isKindOfClass:NSNumber.class]) {
        self.swapScreen = settings[@"swap"].boolValue;
        [MKCoreSession.sharedSession setSwapScreen:self.swapScreen];
    }
    if ([settings[@"single"] isKindOfClass:NSNumber.class]) {
        self.singleScreen = settings[@"single"].boolValue;
        [MKCoreSession.sharedSession setSingleScreen:self.singleScreen];
    }
}

- (void)savePerGameSettings {
    uint64_t titleID = [self resolveTitleID];
    if (!titleID) return;
    [MKPrefs savePerGameSettings:@{
        @"speed" : @(self.speedMultiplier),
        @"swap" : @(self.swapScreen),
        @"single" : @(self.singleScreen),
    } forTitleID:titleID];
}

- (void)appWillResignActive {
    [self clearAllInputSources]; // no stuck inputs across backgrounding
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
    if (self.editOnly) {
        [self dismissViewControllerAnimated:YES completion:nil];
        return;
    }
    [self stopRewindHold];
    [self savePerGameSettings];
    if (self.recording) {
        self.recording = NO;
        // Discard the preview; the user is leaving the game.
        [RPScreenRecorder.sharedRecorder stopRecordingWithHandler:nil];
    }
    [NSNotificationCenter.defaultCenter removeObserver:self];
    for (GCController *controller in self.controllers) {
        controller.extendedGamepad.valueChangedHandler = nil;
        if (controller.extendedGamepad.buttonHome)
            controller.extendedGamepad.buttonHome.pressedChangedHandler = nil;
    }
    [self clearAllInputSources];
    UIApplication.sharedApplication.idleTimerDisabled = NO;
    [self.motionManager stopDeviceMotionUpdates];
    [MKCoreSession.sharedSession stop];
    MKCoreSession.sharedSession.onError = nil;
    MKCoreSession.sharedSession.onStateError = nil;
    MKCoreSession.sharedSession.onKeyboard = nil;
    [self dismissViewControllerAnimated:YES completion:nil];
}

// MARK: Temporary control hiding

- (void)setControlsHiddenByUser:(BOOL)hidden {
    if (hidden && !self.controlsHiddenByUser)
        [self.controlsView releaseAll]; // no stuck buttons/sticks
    _controlsHiddenByUser = hidden; // ivar: this method IS the setter
    [self applyControlsVisibility];
}

- (void)applyControlsVisibility {
    BOOL hideControls = !self.editingLayout &&
        (self.controlsHiddenByUser || self.externalControllerConnected);
    if (hideControls) [self.controlsView releaseAll];
    self.controlsView.hidden = hideControls;
    self.menuButton.hidden = self.controlsHiddenByUser ||
        (self.editOnly && !self.editingLayout);
    self.restoreControlsButton.hidden = !self.controlsHiddenByUser;
    if (self.controlsHiddenByUser)
        [self.view bringSubviewToFront:self.restoreControlsButton];
}

- (void)restoreControlsTapped {
    if (self.restoreButtonMoved) { // the tap ended a drag
        self.restoreButtonMoved = NO;
        return;
    }
    [self setControlsHiddenByUser:NO];
}

- (void)restoreControlsDragged:(UIPanGestureRecognizer *)gesture {
    UIView *button = self.restoreControlsButton;
    CGPoint translation = [gesture translationInView:self.view];
    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.restoreButtonMoved = NO;
    } else if (gesture.state == UIGestureRecognizerStateChanged) {
        if (hypot(translation.x, translation.y) > 6)
            self.restoreButtonMoved = YES;
        UIEdgeInsets safe = self.view.safeAreaInsets;
        CGSize size = self.view.bounds.size;
        CGFloat halfW = button.bounds.size.width / 2;
        CGFloat halfH = button.bounds.size.height / 2;
        CGPoint center = CGPointMake(button.center.x + translation.x,
                                     button.center.y + translation.y);
        center.x = MIN(MAX(center.x, safe.left + halfW),
                       size.width - safe.right - halfW);
        center.y = MIN(MAX(center.y, safe.top + halfH),
                       size.height - safe.bottom - halfH);
        button.center = center;
        [gesture setTranslation:CGPointZero inView:self.view];
    } else if (gesture.state == UIGestureRecognizerStateEnded ||
               gesture.state == UIGestureRecognizerStateCancelled) {
        if (self.restoreButtonMoved) {
            self.restoreButtonDragged = YES;
            // If the finger lifted off the button no tap follows;
            // clear the flag so the next real tap still works.
            __weak MKPlayViewController *weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(0.35 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                               weakSelf.restoreButtonMoved = NO;
                           });
        }
    }
}

- (void)restoreControlsLongPressed:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan)
        [self showMenu]; // showMenu restores the controls
}

- (void)threeFingerTapped:(UITapGestureRecognizer *)gesture {
    if (self.editingLayout || self.editOnly) return;
    if (gesture.state == UIGestureRecognizerStateEnded)
        [self setControlsHiddenByUser:!self.controlsHiddenByUser];
}

// MARK: Controls layout

- (void)buildControls {
    struct { NSString *title; MKButton button; } defs[] = {
        {@"A", MKButtonA}, {@"B", MKButtonB}, {@"X", MKButtonX}, {@"Y", MKButtonY},
        {@"L", MKButtonL}, {@"R", MKButtonR}, {@"ZL", MKButtonZL}, {@"ZR", MKButtonZR},
        {@"START", MKButtonStart}, {@"SELECT", MKButtonSelect},
    };
    for (NSUInteger i = 0; i < sizeof(defs) / sizeof(defs[0]); ++i) {
        MKPadButton *button = [[MKPadButton alloc] initWithTitle:defs[i].title
                                                          button:defs[i].button];
        button.slotID = defs[i].title;
        button.tag = 100 + (NSInteger)defs[i].button;
        [self.controlsView addSubview:button];
        [self.controlsView.buttons addObject:button];
    }
    self.controlsView.dpad = [MKDpadView new];
    [self.controlsView addSubview:self.controlsView.dpad];
    self.controlsView.circlePad = [[MKStickView alloc] initWithIndex:0];
    [self.controlsView addSubview:self.controlsView.circlePad];
    self.controlsView.cStick = [[MKStickView alloc] initWithIndex:1];
    [self.controlsView addSubview:self.controlsView.cStick];
    [self applyTouchMapping];
}

// Labels show the slot, plus the sent button when remapped
// (e.g. "A→B"), so the mapping is visible while playing.
- (void)applyTouchMapping {
    for (MKPadButton *button in self.controlsView.buttons) {
        NSInteger mapped = [MKPrefs touchButtonForSlot:button.slotID];
        button.button = (MKButton)MAX(mapped, 0);
        button.label.text = mapped == [self defaultButtonForSlot:button.slotID]
            ? button.slotID
            : [NSString stringWithFormat:@"%@→%@",
                  button.slotID, [MKPrefs nameForButton:mapped]];
        button.accessibilityLabel = button.label.text;
        [button setNeedsLayout];
    }
}

- (NSInteger)defaultButtonForSlot:(NSString *)slot {
    for (MKPadButton *button in self.controlsView.buttons)
        if ([button.slotID isEqualToString:slot])
            return button.tag - 100;
    return -1;
}

- (UIView *)controlWithTag:(NSInteger)tag { return [self.controlsView viewWithTag:tag]; }

// Real-hardware arrangement: screens are placed exactly through
// the core's custom layout (top 400x240 = 5:3, bottom 320x240 =
// 4:3, equal heights like the real panels) and every control sits
// in the margin around them, so nothing covers the gameplay or the
// bottom touchscreen. Landscape mirrors the hardware: bottom
// screen lower-center flanked by circle pad + d-pad (left) and
// ABXY + C-stick (right), shoulders at the top corners, and a
// SELECT / menu / START row below the bottom screen (the menu is
// the small HOME-like pill in the middle). Portrait stacks the
// screens, then the SELECT/menu/START row, then shoulders and
// clusters below. Geometry verified numerically (controls vs
// screen rects and each other, no overlaps, on-screen) for iPhone
// SE 667x375 / 375x667, notched iPhones, iPad both orientations,
// and iPad split-view half width.
- (void)layoutControls {
    CGSize size = self.view.bounds.size;
    if (size.width == 0 || size.height == 0) return;
    UIEdgeInsets safe = self.view.safeAreaInsets;
    BOOL portrait = size.height > size.width;
    CGFloat W = size.width, H = size.height;
    CGFloat cx = W / 2;

    void (^place)(NSInteger, CGFloat, CGFloat, CGFloat, CGFloat) =
        ^(NSInteger tag, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
        [self controlWithTag:tag].frame = CGRectMake(x, y, w, h);
    };
    // SELECT / menu / START row, centered under the bottom screen.
    void (^placeRow)(CGFloat) = ^(CGFloat rowY) {
        CGFloat pw = 74, ph = 26, mw = 48;
        place(100 + MKButtonSelect, cx - mw / 2 - 8 - pw, rowY, pw, ph);
        self.menuButton.frame = CGRectMake(cx - mw / 2, rowY, mw, ph);
        self.menuButton.layer.cornerRadius = ph / 2;
        place(100 + MKButtonStart, cx + mw / 2 + 8, rowY, pw, ph);
    };

    CGRect topRect, bottomRect;
    if (!portrait) {
        CGFloat rowH = 30;
        CGFloat availH = H - safe.top - safe.bottom - rowH - 6;
        CGFloat ht = availH / 2, hb = availH / 2;
        // Bottom screen keeps >=124pt control columns on both sides.
        CGFloat maxBottomW = W - safe.left - safe.right - 2 * 124;
        if (hb * 4 / 3 > maxBottomW) {
            hb = maxBottomW * 3 / 4;
            ht = availH - hb;
        }
        // Top screen keeps >=104pt shoulder zones on both sides.
        CGFloat maxTopW = W - safe.left - safe.right - 2 * 104;
        if (ht * 5 / 3 > maxTopW) {
            ht = maxTopW * 3 / 5;
            hb = availH - ht;
            if (hb * 4 / 3 > maxBottomW) hb = maxBottomW * 3 / 4;
        }
        CGFloat topW = ht * 5 / 3, botW = hb * 4 / 3;
        CGFloat topY = safe.top + MAX(0, (availH - ht - hb - 6) / 2);
        CGFloat botY = topY + ht + 6;
        topRect = CGRectMake(cx - topW / 2, topY, topW, ht);
        bottomRect = CGRectMake(cx - botW / 2, botY, botW, hb);
        placeRow(botY + hb + 3);

        CGFloat colW = (W - safe.left - safe.right - botW) / 2;
        CGFloat s = MIN(1.15, MAX(0.78, colW / 190));
        CGFloat lx = safe.left + colW / 2;
        CGFloat rx = W - safe.right - colW / 2;

        CGFloat sw = 88 * s, sh = 34 * s, zw = 62 * s, zh = 28 * s;
        place(100 + MKButtonL, safe.left + 8, safe.top + 6, sw, sh);
        place(100 + MKButtonR, W - safe.right - 8 - sw, safe.top + 6, sw, sh);
        place(100 + MKButtonZL, safe.left + 8, safe.top + 6 + sh + 5, zw, zh);
        place(100 + MKButtonZR, W - safe.right - 8 - zw, safe.top + 6 + sh + 5, zw, zh);

        CGFloat base = H - safe.bottom - 6;
        CGFloat stick = 88 * s, dpad = 88 * s;
        self.controlsView.dpad.frame =
            CGRectMake(lx - dpad / 2, base - dpad, dpad, dpad);
        self.controlsView.circlePad.frame =
            CGRectMake(lx - stick / 2, base - dpad - 10 * s - stick, stick, stick);

        CGFloat btn = 46 * s, sp = 46 * s;
        CGFloat cy = base - (sp + btn / 2) - 4;
        place(100 + MKButtonX, rx - btn / 2, cy - sp - btn / 2, btn, btn);
        place(100 + MKButtonB, rx - btn / 2, cy + sp - btn / 2, btn, btn);
        place(100 + MKButtonY, rx - sp - btn / 2, cy - btn / 2, btn, btn);
        place(100 + MKButtonA, rx + sp - btn / 2, cy - btn / 2, btn, btn);
        CGFloat cs = 58 * s;
        self.controlsView.cStick.frame =
            CGRectMake(rx - cs / 2, cy - sp - btn / 2 - 8 * s - cs, cs, cs);
    } else {
        CGFloat controlsH = MIN(288, MAX(196, H * 0.32));
        CGFloat rowH = 28;
        CGFloat availH = H - safe.top - safe.bottom - controlsH - rowH - 6;
        CGFloat ht = availH / 2, hb = availH / 2;
        CGFloat maxTopW = W - safe.left - safe.right - 16;
        if (ht * 5 / 3 > maxTopW) {
            ht = maxTopW * 3 / 5;
            hb = availH - ht;
        }
        CGFloat maxBotW = W - safe.left - safe.right - 32;
        if (hb * 4 / 3 > maxBotW) hb = maxBotW * 3 / 4;
        CGFloat topW = ht * 5 / 3, botW = hb * 4 / 3;
        CGFloat topY = safe.top + 4;
        CGFloat botY = topY + ht + 6;
        topRect = CGRectMake(cx - topW / 2, topY, topW, ht);
        bottomRect = CGRectMake(cx - botW / 2, botY, botW, hb);
        CGFloat rowY = botY + hb + 3;
        placeRow(rowY);

        CGFloat zoneY = rowY + rowH + 4;
        CGFloat zoneH = H - safe.bottom - 6 - zoneY;
        CGFloat s = MIN(1.2, MAX(0.8, (zoneH - 6) / 220));

        CGFloat sw = 82 * s, sh = 32 * s, zw = 54 * s;
        place(100 + MKButtonL, safe.left + 10, zoneY, sw, sh);
        place(100 + MKButtonZL, safe.left + 10 + sw + 6, zoneY, zw, sh);
        place(100 + MKButtonR, W - safe.right - 10 - sw, zoneY, sw, sh);
        place(100 + MKButtonZR, W - safe.right - 10 - sw - 6 - zw, zoneY, zw, sh);

        CGFloat clusterY = zoneY + sh + 6;
        CGFloat stick = 82 * s, dpad = 82 * s;
        CGFloat lx = safe.left + 10 + MAX(stick, dpad) / 2 + 6;
        self.controlsView.circlePad.frame =
            CGRectMake(lx - stick / 2, clusterY, stick, stick);
        self.controlsView.dpad.frame =
            CGRectMake(lx - dpad / 2, clusterY + stick + 8 * s, dpad, dpad);

        CGFloat btn = 44 * s, sp = 44 * s, cs = 50 * s;
        CGFloat rx = W - safe.right - 10 - (sp + btn / 2) - 6;
        self.controlsView.cStick.frame =
            CGRectMake(rx - cs / 2, clusterY, cs, cs);
        CGFloat cy = clusterY + cs + 6 * s + sp + btn / 2;
        place(100 + MKButtonX, rx - btn / 2, cy - sp - btn / 2, btn, btn);
        place(100 + MKButtonB, rx - btn / 2, cy + sp - btn / 2, btn, btn);
        place(100 + MKButtonY, rx - sp - btn / 2, cy - btn / 2, btn, btn);
        place(100 + MKButtonA, rx + sp - btn / 2, cy - btn / 2, btn, btn);
    }
    // User controller size scale (Settings > Appearance): grow or
    // shrink every control around its own center. Frames are fully
    // recomputed above on each layout, so this never compounds.
    CGFloat controlScale = (CGFloat)MKPrefs.controllerScale;
    if (fabs(controlScale - 1.0) > 0.001) {
        NSMutableArray<UIView *> *controls =
            [NSMutableArray arrayWithArray:self.controlsView.buttons];
        [controls addObjectsFromArray:@[self.controlsView.dpad,
                                        self.controlsView.circlePad,
                                        self.controlsView.cStick]];
        for (UIView *control in controls) {
            CGRect frame = control.frame;
            CGFloat w = frame.size.width * controlScale;
            CGFloat h = frame.size.height * controlScale;
            control.frame = CGRectMake(CGRectGetMidX(frame) - w / 2,
                                       CGRectGetMidY(frame) - h / 2, w, h);
        }
    }
    [self.controlsView.dpad setNeedsDisplay];

    // User drag-to-position layout: record each control's default
    // center (for this orientation/size), then apply the persisted
    // normalized offset, clamped so the whole control stays inside
    // the safe area. Overlapping a game screen is allowed (the
    // user may want it) but flagged with a red border while
    // editing, since it blocks that part of the touchscreen.
    self.screenTopRect = topRect;
    self.screenBottomRect = bottomRect;
    self.layoutPortrait = portrait;
    if (self.topPlaceholder) self.topPlaceholder.frame = topRect;
    if (self.bottomPlaceholder) self.bottomPlaceholder.frame = bottomRect;
    for (NSString *controlID in [self allControlIDs]) {
        UIView *control = [self viewForControlID:controlID];
        if (!control) continue;
        if (![controlID isEqualToString:self.dragControlID]) {
            self.defaultCenters[controlID] =
                [NSValue valueWithCGPoint:control.center];
            CGPoint offset = [MKPrefs controlLayoutOffsetForID:controlID
                                                      portrait:portrait];
            if (offset.x != 0 || offset.y != 0) {
                control.center = CGPointMake(
                    control.center.x + offset.x * W,
                    control.center.y + offset.y * H);
            }
        }
        [self clampControlToSafeArea:control];
        [self updateEditBorderForControl:control];
    }

    // Hand the exact screen rects to the core (framebuffer pixels).
    CGFloat scale = UIScreen.mainScreen.nativeScale;
    if (!self.editOnly) [MKCoreSession.sharedSession
        setScreenLayoutTopRect:CGRectMake(topRect.origin.x * scale,
                                          topRect.origin.y * scale,
                                          topRect.size.width * scale,
                                          topRect.size.height * scale)
                    bottomRect:CGRectMake(bottomRect.origin.x * scale,
                                          bottomRect.origin.y * scale,
                                          bottomRect.size.width * scale,
                                          bottomRect.size.height * scale)
                      portrait:portrait];

    // Restore button: bottom-right corner unless the user dragged
    // it elsewhere; always clamped inside the safe area.
    CGFloat restoreSize = 44;
    self.restoreControlsButton.layer.cornerRadius = restoreSize / 2;
    if (!self.restoreButtonDragged) {
        self.restoreControlsButton.frame = CGRectMake(
            W - safe.right - restoreSize - 10,
            H - safe.bottom - restoreSize - 10, restoreSize, restoreSize);
    } else {
        CGRect frame = self.restoreControlsButton.frame;
        frame.size = CGSizeMake(restoreSize, restoreSize);
        frame.origin.x = MIN(MAX(frame.origin.x, safe.left),
                             W - safe.right - restoreSize);
        frame.origin.y = MIN(MAX(frame.origin.y, safe.top),
                             H - safe.bottom - restoreSize);
        self.restoreControlsButton.frame = frame;
    }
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
    if (self.editingLayout || self.editOnly) return;
    [MKCoreSession.sharedSession touchBeganAtPoint:[self framebufferPointForTouch:touches.anyObject]];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.editingLayout || self.editOnly) return;
    [MKCoreSession.sharedSession touchMovedAtPoint:[self framebufferPointForTouch:touches.anyObject]];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.editingLayout || self.editOnly) return;
    [MKCoreSession.sharedSession touchEnded];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.editingLayout || self.editOnly) return;
    [MKCoreSession.sharedSession touchEnded];
}


// MARK: Layout editing (drag to position)

- (UIView *)makeScreenPlaceholderWithTitle:(NSString *)title {
    UIView *view = [UIView new];
    view.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1];
    view.layer.borderWidth = 1;
    view.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.35].CGColor;
    view.layer.cornerRadius = 8;
    view.userInteractionEnabled = NO;
    UILabel *label = [UILabel new];
    label.text = title;
    label.textColor = [UIColor colorWithWhite:1 alpha:0.55];
    label.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    label.textAlignment = NSTextAlignmentCenter;
    label.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    label.frame = view.bounds;
    [view addSubview:label];
    return view;
}

- (NSArray<NSString *> *)allControlIDs {
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (MKPadButton *button in self.controlsView.buttons)
        [ids addObject:button.slotID];
    [ids addObjectsFromArray:@[@"dpad", @"circlePad", @"cStick", @"menu"]];
    return ids;
}

- (UIView *)viewForControlID:(NSString *)controlID {
    if ([controlID isEqualToString:@"dpad"]) return self.controlsView.dpad;
    if ([controlID isEqualToString:@"circlePad"])
        return self.controlsView.circlePad;
    if ([controlID isEqualToString:@"cStick"]) return self.controlsView.cStick;
    if ([controlID isEqualToString:@"menu"]) return self.menuButton;
    for (MKPadButton *button in self.controlsView.buttons)
        if ([button.slotID isEqualToString:controlID]) return button;
    return nil;
}

- (void)clampControlToSafeArea:(UIView *)control {
    CGSize size = self.view.bounds.size;
    UIEdgeInsets safe = self.view.safeAreaInsets;
    CGRect frame = control.frame;
    CGFloat maxX = size.width - safe.right - frame.size.width;
    CGFloat maxY = size.height - safe.bottom - frame.size.height;
    frame.origin.x = maxX < safe.left
        ? (size.width - frame.size.width) / 2
        : MIN(MAX(frame.origin.x, safe.left), maxX);
    frame.origin.y = maxY < safe.top
        ? (size.height - frame.size.height) / 2
        : MIN(MAX(frame.origin.y, safe.top), maxY);
    control.frame = frame;
}

- (void)updateEditBorderForControl:(UIView *)control {
    if (!self.editingLayout) {
        control.layer.borderWidth = 1;
        control.layer.borderColor =
            [UIColor colorWithWhite:1 alpha:0.25].CGColor;
        return;
    }
    BOOL overlapsScreen =
        CGRectIntersectsRect(control.frame, self.screenTopRect) ||
        CGRectIntersectsRect(control.frame, self.screenBottomRect);
    control.layer.borderWidth = 2;
    control.layer.borderColor = (overlapsScreen ? UIColor.systemRedColor
                                                : MKPrefs.accentColor)
                                    .CGColor;
}

- (void)buildEditBar {
    _editBar = [UIView new];
    _editBar.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.92];
    _editBar.hidden = YES;
    _editHintLabel = [UILabel new];
    _editHintLabel.text = NSLocalizedString(@"layout.hint", nil);
    _editHintLabel.textColor = UIColor.whiteColor;
    _editHintLabel.font = [UIFont systemFontOfSize:13];
    _editHintLabel.numberOfLines = 2;
    [_editBar addSubview:_editHintLabel];
    UIButton *reset = [UIButton buttonWithType:UIButtonTypeSystem];
    [reset setTitle:NSLocalizedString(@"layout.reset", nil)
           forState:UIControlStateNormal];
    reset.tintColor = UIColor.systemRedColor;
    [reset addTarget:self
                  action:@selector(resetLayoutTapped)
        forControlEvents:UIControlEventTouchUpInside];
    reset.tag = 21;
    [_editBar addSubview:reset];
    UIButton *done = [UIButton buttonWithType:UIButtonTypeSystem];
    [done setTitle:NSLocalizedString(@"layout.done", nil)
          forState:UIControlStateNormal];
    done.titleLabel.font =
        [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    [done addTarget:self
                 action:@selector(doneLayoutEditingTapped)
       forControlEvents:UIControlEventTouchUpInside];
    done.tag = 22;
    [_editBar addSubview:done];
    [self.view addSubview:_editBar];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(layoutDragged:)];
    pan.maximumNumberOfTouches = 1;
    [self.view addGestureRecognizer:pan];
    self.editPanGesture = pan;
    pan.enabled = NO;
}

- (void)layoutEditBar {
    CGSize size = self.view.bounds.size;
    UIEdgeInsets safe = self.view.safeAreaInsets;
    CGFloat barH = 64;
    self.editBar.frame = CGRectMake(0, size.height - safe.bottom - barH,
                                    size.width, barH + safe.bottom);
    CGFloat buttonW = 92;
    self.editHintLabel.frame =
        CGRectMake(safe.left + 14, 6,
                   size.width - safe.left - safe.right - 2 * buttonW - 28,
                   barH - 12);
    UIButton *reset = [self.editBar viewWithTag:21];
    UIButton *done = [self.editBar viewWithTag:22];
    reset.frame = CGRectMake(size.width - safe.right - 2 * buttonW, 8,
                             buttonW, barH - 16);
    done.frame = CGRectMake(size.width - safe.right - buttonW, 8,
                            buttonW, barH - 16);
    [self.view bringSubviewToFront:self.editBar];
}

- (void)enterLayoutEditing {
    [self.controlsView releaseAll];
    self.editingLayout = YES;
    self.editBar.hidden = NO;
    self.editPanGesture.enabled = YES;
    self.controlsView.userInteractionEnabled = NO;
    self.controlsView.alpha = 1;
    self.menuButton.userInteractionEnabled = NO;
    self.menuButton.hidden = NO;
    [self applyControlsVisibility];
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    [self layoutEditBar];
}

- (void)exitLayoutEditing {
    self.editingLayout = NO;
    self.editBar.hidden = YES;
    self.editPanGesture.enabled = NO;
    self.controlsView.userInteractionEnabled = YES;
    self.controlsView.alpha = (CGFloat)MKPrefs.controllerOpacity;
    self.menuButton.userInteractionEnabled = YES;
    [self applyControlsVisibility];
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
}

- (void)doneLayoutEditingTapped {
    [self exitLayoutEditing];
    if (self.editOnly) {
        [self dismissViewControllerAnimated:YES completion:nil];
    } else {
        [MKCoreSession.sharedSession setPaused:NO];
    }
}

- (void)resetLayoutTapped {
    // Resets the current orientation only; the other orientation
    // keeps its own layout.
    [MKPrefs resetControlLayoutPortrait:self.layoutPortrait];
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    [self layoutEditBar];
}

- (void)layoutDragged:(UIPanGestureRecognizer *)gesture {
    if (!self.editingLayout) return;
    CGPoint point = [gesture locationInView:self.view];
    if (gesture.state == UIGestureRecognizerStateBegan) {
        // Nearest control whose expanded frame contains the touch;
        // the edit bar itself is not draggable.
        if (CGRectContainsPoint(self.editBar.frame, point)) {
            self.dragControlID = nil;
            return;
        }
        NSString *best = nil;
        CGFloat bestScore = CGFLOAT_MAX;
        for (NSString *controlID in [self allControlIDs]) {
            UIView *control = [self viewForControlID:controlID];
            if (!control || control.hidden) continue;
            if (!CGRectContainsPoint(CGRectInset(control.frame, -10, -10),
                                     point))
                continue;
            CGFloat score = hypot(point.x - control.center.x,
                                  point.y - control.center.y) /
                            MAX(control.frame.size.width,
                                control.frame.size.height);
            if (score < bestScore) { bestScore = score; best = controlID; }
        }
        self.dragControlID = best;
        if (best) {
            self.dragStartCenter = [self viewForControlID:best].center;
            self.dragStartPoint = point;
            [self.controlsView bringSubviewToFront:
                [self viewForControlID:best]];
        }
    } else if (gesture.state == UIGestureRecognizerStateChanged) {
        UIView *control = [self viewForControlID:self.dragControlID];
        if (!control) return;
        control.center = CGPointMake(
            self.dragStartCenter.x + point.x - self.dragStartPoint.x,
            self.dragStartCenter.y + point.y - self.dragStartPoint.y);
        [self clampControlToSafeArea:control];
        [self updateEditBorderForControl:control];
    } else if (gesture.state == UIGestureRecognizerStateEnded ||
               gesture.state == UIGestureRecognizerStateCancelled) {
        UIView *control = [self viewForControlID:self.dragControlID];
        if (control) {
            CGPoint fallback = self.defaultCenters[self.dragControlID]
                .CGPointValue;
            CGSize size = self.view.bounds.size;
            CGPoint offset = CGPointMake(
                (control.center.x - fallback.x) / MAX(size.width, 1),
                (control.center.y - fallback.y) / MAX(size.height, 1));
            [MKPrefs setControlLayoutOffset:offset
                                      forID:self.dragControlID
                                   portrait:self.layoutPortrait];
        }
        self.dragControlID = nil;
        [self.view setNeedsLayout];
        [self.view layoutIfNeeded];
        [self layoutEditBar];
    }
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
//
// Input aggregation: touch, keyboard, and each external gamepad
// keep separate held sets and the core sees their union, so
// releasing one source never clears a button another source
// holds. Multiple pads merge (3DS is single-player). Disconnect
// or backgrounding clears exactly the affected source — no stuck
// buttons or sticks. The core input model is a polled atomic
// state (Bridge/MKCore.mm ButtonDevice::GetStatus), so held
// keyboard keys work exactly like held gamepad buttons once
// key-down/up are both delivered; UIKeyCommand only delivered
// key-down, which is why the old keyboard path pulsed.

- (NSString *)controllerKey:(GCController *)controller {
    return [NSString stringWithFormat:@"%p", controller];
}

- (void)refreshInput {
    if (self.editOnly) return;
    NSMutableSet<NSNumber *> *pressed = [NSMutableSet set];
    [pressed unionSet:self.controlsView.activeButtons ?: [NSSet set]];
    for (NSSet<NSNumber *> *buttons in self.controllerButtonStates.allValues)
        [pressed unionSet:buttons];
    for (NSString *keyID in self.keyboardKeys) {
        NSInteger target = [MKPrefs targetForInput:keyID system:@"3ds"
                                              kind:MKInputKindKeyboard];
        target = [MKPrefs swappedTarget:target system:@"3ds"];
        if (target >= 0) [pressed addObject:@(target)];
    }
    for (NSNumber *value in pressed)
        if (![self.appliedButtons containsObject:value])
            [MKCoreSession.sharedSession
                setButton:(MKButton)value.integerValue pressed:YES];
    for (NSNumber *value in self.appliedButtons)
        if (![pressed containsObject:value])
            [MKCoreSession.sharedSession
                setButton:(MKButton)value.integerValue pressed:NO];
    self.appliedButtons = pressed;
    [self refreshAnalog];
}

- (void)refreshAnalog {
    if (self.editOnly) return;
    CGPoint best[2] = {self.touchAnalog0, self.touchAnalog1};
    for (NSArray<NSValue *> *analog in self.controllerAnalogStates.allValues) {
        for (int stick = 0; stick < 2; stick++) {
            CGPoint point = analog[(NSUInteger)stick].CGPointValue;
            if (hypot(point.x, point.y) > hypot(best[stick].x, best[stick].y))
                best[stick] = point;
        }
    }
    [MKCoreSession.sharedSession setAnalog:0 x:(float)best[0].x
                                         y:(float)best[0].y];
    [MKCoreSession.sharedSession setAnalog:1 x:(float)best[1].x
                                         y:(float)best[1].y];
}

- (void)releaseControllerButtons {
    [self.controllerButtonStates removeAllObjects];
    [self.controllerAnalogStates removeAllObjects];
    [self refreshInput];
}

- (void)clearAllInputSources {
    [self.controlsView releaseAll];
    [self.keyboardKeys removeAllObjects];
    [self.controllerButtonStates removeAllObjects];
    [self.controllerAnalogStates removeAllObjects];
    self.touchAnalog0 = CGPointZero;
    self.touchAnalog1 = CGPointZero;
    [self stopRewindHold];
    [self refreshInput];
}

- (NSDictionary<NSString *, GCControllerButtonInput *> *)
    gamepadInputs:(GCExtendedGamepad *)pad {
    NSMutableDictionary *inputs = [@{
        @"A" : pad.buttonA, @"B" : pad.buttonB,
        @"X" : pad.buttonX, @"Y" : pad.buttonY,
        @"L" : pad.leftShoulder, @"R" : pad.rightShoulder,
        @"ZL" : pad.leftTrigger, @"ZR" : pad.rightTrigger,
        @"dpadUp" : pad.dpad.up, @"dpadDown" : pad.dpad.down,
        @"dpadLeft" : pad.dpad.left, @"dpadRight" : pad.dpad.right} mutableCopy];
    if (pad.buttonMenu) inputs[@"menu"] = pad.buttonMenu;
    if (pad.buttonOptions) inputs[@"options"] = pad.buttonOptions;
    if (pad.buttonHome) inputs[@"home"] = pad.buttonHome;
    if (pad.leftThumbstickButton) inputs[@"L3"] = pad.leftThumbstickButton;
    if (pad.rightThumbstickButton) inputs[@"R3"] = pad.rightThumbstickButton;
    return inputs;
}

- (void)snapshotController:(GCController *)controller {
    GCExtendedGamepad *pad = controller.extendedGamepad;
    NSString *key = [self controllerKey:controller];
    if (!pad) {
        [self.controllerButtonStates removeObjectForKey:key];
        [self.controllerAnalogStates removeObjectForKey:key];
        [self refreshInput];
        return;
    }
    NSMutableSet<NSNumber *> *pressed = [NSMutableSet set];
    NSDictionary<NSString *, GCControllerButtonInput *> *inputs =
        [self gamepadInputs:pad];
    for (NSString *inputID in inputs) {
        if (!inputs[inputID].pressed) continue;
        NSInteger target = [MKPrefs targetForInput:inputID system:@"3ds"
                                              kind:MKInputKindController];
        target = [MKPrefs swappedTarget:target system:@"3ds"];
        if (target >= 0) [pressed addObject:@(target)];
    }
    struct { GCControllerDirectionPad *stick; NSString *prefix; } sticks[] = {
        {pad.leftThumbstick, @"leftStick"},
        {pad.rightThumbstick, @"rightStick"}};
    for (int i = 0; i < 2; i++) {
        float x = sticks[i].stick.xAxis.value;
        float y = sticks[i].stick.yAxis.value;
        NSArray<NSString *> *dirs = @[];
        if (y > 0.5f) dirs = [dirs arrayByAddingObject:@"Up"];
        if (y < -0.5f) dirs = [dirs arrayByAddingObject:@"Down"];
        if (x < -0.5f) dirs = [dirs arrayByAddingObject:@"Left"];
        if (x > 0.5f) dirs = [dirs arrayByAddingObject:@"Right"];
        for (NSString *dir in dirs) {
            NSString *inputID = [sticks[i].prefix stringByAppendingString:dir];
            NSInteger target = [MKPrefs targetForInput:inputID system:@"3ds"
                                                  kind:MKInputKindController];
            target = [MKPrefs swappedTarget:target system:@"3ds"];
            if (target >= 0) [pressed addObject:@(target)];
        }
    }
    self.controllerButtonStates[key] = pressed;
    BOOL swap = [MKPrefs stickSwapForSystem:@"3ds"];
    CGPoint left = CGPointMake(pad.leftThumbstick.xAxis.value,
                               pad.leftThumbstick.yAxis.value);
    CGPoint right = CGPointMake(pad.rightThumbstick.xAxis.value,
                                pad.rightThumbstick.yAxis.value);
    self.controllerAnalogStates[key] = @[
        [NSValue valueWithCGPoint:swap ? right : left],
        [NSValue valueWithCGPoint:swap ? left : right]];
    [self refreshInput];
}

- (void)bindController:(GCController *)controller {
    GCExtendedGamepad *pad = controller.extendedGamepad;
    if (!pad) return;
    __weak MKPlayViewController *weakSelf = self;
    __weak GCController *weakController = controller;
    pad.valueChangedHandler =
        ^(GCExtendedGamepad *gamepad, GCControllerElement *element) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (weakController)
                    [weakSelf snapshotController:weakController];
            });
        };
    // Hold Home to rewind, unless the user assigned Home to a
    // 3DS button in the mapping screen.
    pad.buttonHome.pressedChangedHandler =
        ^(GCControllerButtonInput *b, float value, BOOL pressed) {
            dispatch_async(dispatch_get_main_queue(), ^{
                NSInteger target = [MKPrefs targetForInput:@"home"
                                                    system:@"3ds"
                                                      kind:MKInputKindController];
                if (target >= 0) return; // snapshot handles it
                if (pressed) [weakSelf startRewindHold];
                else [weakSelf stopRewindHold];
            });
        };
}

- (void)controllerChanged {
    if (self.editOnly) return;
    if (!self.controllers) {
        self.controllers = [NSMutableArray array];
        self.controllerButtonStates = [NSMutableDictionary dictionary];
        self.controllerAnalogStates = [NSMutableDictionary dictionary];
        self.keyboardKeys = [NSMutableSet set];
        self.appliedButtons = [NSMutableSet set];
    }
    for (GCController *controller in GCController.controllers) {
        if (!controller.extendedGamepad) continue;
        if (![self.controllers containsObject:controller])
            [self.controllers addObject:controller];
        [self bindController:controller];
        [self snapshotController:controller];
    }
    self.externalControllerConnected = self.controllers.count > 0;
    [self applyControlsVisibility];
    [self refreshInput];
}

- (void)controllerDisconnected:(NSNotification *)note {
    GCController *controller = note.object;
    NSString *key = [self controllerKey:controller];
    [self.controllers removeObject:controller];
    [self.controllerButtonStates removeObjectForKey:key];
    [self.controllerAnalogStates removeObjectForKey:key];
    controller.extendedGamepad.valueChangedHandler = nil;
    if (controller.extendedGamepad.buttonHome)
        controller.extendedGamepad.buttonHome.pressedChangedHandler = nil;
    self.externalControllerConnected = self.controllers.count > 0;
    if (!self.externalControllerConnected) [self stopRewindHold];
    [self applyControlsVisibility];
    [self refreshInput];
}

- (BOOL)canBecomeFirstResponder { return YES; }

// Hardware keyboard with real key-down/up (pressesBegan/Ended):
// keys hold for as long as they are pressed. Assignments are
// per-system in MKPrefs (defaults: X/Z/S/A, Q/W, 1/2, arrows,
// Return, Space/Shift). R rewinds unless assigned to a button.
- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    if (self.editOnly) { [super pressesBegan:presses withEvent:event]; return; }
    BOOL changed = NO;
    for (UIPress *press in presses) {
        if (!press.key) continue;
        NSString *keyID = @(press.key.keyCode).stringValue;
        NSInteger target = [MKPrefs targetForInput:keyID system:@"3ds"
                                              kind:MKInputKindKeyboard];
        if (target < 0 && press.key.keyCode == UIKeyboardHIDUsageKeyboardR) {
            [self rewindStepAndShow];
            continue;
        }
        [self.keyboardKeys addObject:keyID];
        changed = YES;
    }
    if (changed) [self refreshInput];
    else [super pressesBegan:presses withEvent:event];
}
- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    for (UIPress *press in presses)
        if (press.key)
            [self.keyboardKeys removeObject:@(press.key.keyCode).stringValue];
    [self refreshInput];
}
- (void)pressesCancelled:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    [self pressesEnded:presses withEvent:event];
}

// MARK: Pause menu

- (void)confirmQuit {
    // Game is paused by showMenu; cancelling resumes play.
    MKCoreSession *session = MKCoreSession.sharedSession;
    NSString *messageKey = session.articSession
        ? @"confirm.quit.articMessage"
        : (session.homeMenuSession ? @"confirm.quit.homeMenuMessage"
                                   : @"confirm.quit.message");
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:NSLocalizedString(@"confirm.quit.title", nil)
                         message:NSLocalizedString(messageKey, nil)
                  preferredStyle:UIAlertControllerStyleAlert];
    __weak MKPlayViewController *weakSelf = self;
    [alert addAction:[UIAlertAction
                         actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                                   style:UIAlertActionStyleCancel
                                 handler:^(__unused UIAlertAction *a) {
                                     [MKCoreSession.sharedSession setPaused:NO];
                                 }]];
    [alert addAction:[UIAlertAction
                         actionWithTitle:NSLocalizedString(@"play.quit", nil)
                                   style:UIAlertActionStyleDestructive
                                 handler:^(__unused UIAlertAction *a) {
                                     [weakSelf quit];
                                 }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)setPerfOverlayEnabled:(BOOL)enabled {
    self.perfOverlay = enabled;
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:@"MKPerfOverlay"];
    self.perfLabel.hidden = !enabled;
    [self.perfTimer invalidate];
    self.perfTimer = nil;
    if (enabled) {
        [self updatePerfLabel];
        self.perfTimer = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                            target:self
                                                          selector:@selector(updatePerfLabel)
                                                          userInfo:nil
                                                           repeats:YES];
    }
}
- (void)updatePerfLabel {
    NSDictionary<NSString *, id> *st = MKCoreSession.sharedSession.perfStats;
    // cpu (time_remaining) is frame-window minus SVC/IPC totals; when
    // IPC handlers run while no frame completes it goes negative and
    // is meaningless as a duration. Show "--" then; the raw ipc value
    // and line 3 (top service + wall share) carry the real signal.
    double cpuMs = [st[@"cpuMs"] doubleValue];
    NSString *cpuText = cpuMs >= 0 ? [NSString stringWithFormat:@"%.1f", cpuMs] : @"--";
    NSString *topService = st[@"topIpcService"];
    self.perfLabel.text = [NSString stringWithFormat:
        @" %.0f%% %.0ffps %.1fms gpu %.1f swap %.1f %dx \n cpu %@ svc %.1f ipc %.1f \n %@ %.1f x%d share %.0f%% sys %.1f ",
        [st[@"speed"] doubleValue] * 100, [st[@"gameFps"] doubleValue],
        [st[@"frametimeMs"] doubleValue], [st[@"gpuMs"] doubleValue],
        [st[@"swapMs"] doubleValue], [st[@"factor"] intValue],
        cpuText, [st[@"svcMs"] doubleValue], [st[@"ipcMs"] doubleValue],
        topService.length ? topService : @"-", [st[@"topIpcMs"] doubleValue],
        [st[@"topIpcCount"] intValue], [st[@"ipcShare"] doubleValue] * 100,
        [st[@"systemFps"] doubleValue]];
    // sizeToFit on a multiline label constrains to its current (initially
    // tiny) frame width and truncates with "..."; size explicitly against
    // the safe-area width instead. SE portrait: 375-12=363pt max, the
    // longest line (~34 chars at 10pt mono digits, ~6pt/char) is ~210pt.
    CGRect safe = self.view.safeAreaLayoutGuide.layoutFrame;
    CGFloat maxWidth = MAX(0, safe.size.width - 12);
    CGSize fit = [self.perfLabel sizeThatFits:CGSizeMake(maxWidth, CGFLOAT_MAX)];
    self.perfLabel.frame = CGRectMake(safe.origin.x + 6, safe.origin.y + 4,
                                      MIN(ceil(fit.width), maxWidth),
                                      ceil(fit.height));
    [self.view bringSubviewToFront:self.perfLabel];
}

- (void)showButtonMapping:(MKButtonMappingMode)mode {
    [self.controlsView releaseAll];
    MKButtonMappingViewController *mapping =
        [[MKButtonMappingViewController alloc] initWithMode:mode];
    __weak MKPlayViewController *weakSelf = self;
    mapping.onFinish = ^{
        [weakSelf applyTouchMapping];
        [weakSelf releaseControllerButtons];
        [weakSelf controllerChanged];
        [MKCoreSession.sharedSession setPaused:NO];
        [weakSelf becomeFirstResponder];
    };
    UINavigationController *nav =
        [[UINavigationController alloc] initWithRootViewController:mapping];
    [self presentViewController:nav animated:YES completion:^{
        nav.presentationController.delegate = mapping;
    }];
}

- (void)showMenu {
    [self clearAllInputSources];
    [self setControlsHiddenByUser:NO]; // opening the menu restores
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
    if (MKPrefs.rewindEnabled) {
        MKCoreSession *session = MKCoreSession.sharedSession;
        NSString *title = session.rewindSnapshotCount > 0
            ? [NSString stringWithFormat:
                  NSLocalizedString(@"play.rewindWithSeconds", nil),
                  (long)lround(session.rewindBufferedSeconds)]
            : NSLocalizedString(@"play.rewind", nil);
        UIAlertAction *rewindAction = [UIAlertAction
            actionWithTitle:title
                      style:UIAlertActionStyleDefault
                    handler:^(__unused UIAlertAction *a) {
                        resume();
                        [weakSelf rewindStepAndShow];
                    }];
        rewindAction.enabled = session.rewindAvailable;
        [menu addAction:rewindAction];
    }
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
    [menu addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(
                            self.recording ? @"play.recordStop"
                                           : @"play.recordStart", nil)
                  style:UIAlertActionStyleDefault
                handler:^(UIAlertAction *a) {
                    [weakSelf toggleRecording];
                }]];
    if (MKCoreSession.sharedSession.hasSixtyFPSMod) {
        BOOL fps60 = MKCoreSession.sharedSession.sixtyFPSModEnabled;
        [menu addAction:[UIAlertAction
            actionWithTitle:[NSString stringWithFormat:@"%@ %@",
                fps60 ? @"✓" : @"　",
                NSLocalizedString(@"play.sixtyFPS", nil)]
                      style:UIAlertActionStyleDefault
                    handler:^(UIAlertAction *a) {
                        NSString *error = nil;
                        BOOL ok = [MKCoreSession.sharedSession
                            setSixtyFPSModEnabled:!fps60 error:&error];
                        // Patch applies at boot; tell the user instead
                        // of silently doing nothing until relaunch.
                        // A failed rename must not read as success.
                        NSString *message = ok
                            ? NSLocalizedString(@"play.modRestart", nil)
                            : [NSString stringWithFormat:
                                  NSLocalizedString(@"mod.toggleFailed", nil),
                                  error ?: NSLocalizedString(
                                      @"mod.noCodePatch", nil)];
                        if (ok && !fps60 &&
                            [MKCoreSession needsUltraSunUpdateWarningForTitleID:
                                MKCoreSession.sharedSession.titleID]) {
                            message = [message stringByAppendingFormat:
                                @"\n\n%@",
                                NSLocalizedString(@"mod.ultraSunWarning", nil)];
                        }
                        UIAlertController *note = [UIAlertController
                            alertControllerWithTitle:nil
                            message:message
                            preferredStyle:UIAlertControllerStyleAlert];
                        [note addAction:[UIAlertAction
                            actionWithTitle:NSLocalizedString(@"common.ok", nil)
                            style:UIAlertActionStyleDefault
                            handler:^(__unused UIAlertAction *a2) { resume(); }]];
                        [weakSelf presentViewController:note
                                               animated:YES completion:nil];
                    }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"play.cheats", nil)
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) { [weakSelf cheatMenu]; }]];
    [menu addAction:[UIAlertAction
                         actionWithTitle:self.swapScreen ? NSLocalizedString(@"play.unswapScreens", nil) : NSLocalizedString(@"play.swapScreens", nil)
                                   style:UIAlertActionStyleDefault
                                 handler:^(UIAlertAction *a) {
                                     weakSelf.swapScreen = !weakSelf.swapScreen;
                                     [MKCoreSession.sharedSession setSwapScreen:weakSelf.swapScreen];
                                     [weakSelf savePerGameSettings];
                                     resume();
                                 }]];
    [menu addAction:[UIAlertAction
                         actionWithTitle:self.singleScreen ? NSLocalizedString(@"play.dualScreen", nil) : NSLocalizedString(@"play.singleScreen", nil)
                                   style:UIAlertActionStyleDefault
                                 handler:^(UIAlertAction *a) {
                                     weakSelf.singleScreen = !weakSelf.singleScreen;
                                     [MKCoreSession.sharedSession setSingleScreen:weakSelf.singleScreen];
                                     [weakSelf savePerGameSettings];
                                     resume();
                                 }]];
    [menu addAction:[UIAlertAction
                         actionWithTitle:[NSString stringWithFormat:@"%@ %@",
                             self.perfOverlay ? @"✓" : @"　",
                             NSLocalizedString(@"play.perfOverlay", nil)]
                                   style:UIAlertActionStyleDefault
                                 handler:^(UIAlertAction *a) {
                                     [weakSelf setPerfOverlayEnabled:!weakSelf.perfOverlay];
                                     resume();
                                 }]];
    [menu addAction:[UIAlertAction
                         actionWithTitle:NSLocalizedString(@"play.editLayout", nil)
                                   style:UIAlertActionStyleDefault
                                 handler:^(UIAlertAction *a) {
                                     // Stays paused; Done resumes.
                                     [weakSelf enterLayoutEditing];
                                 }]];
    [menu addAction:[UIAlertAction
                         actionWithTitle:NSLocalizedString(@"mapping.touch.title", nil)
                                   style:UIAlertActionStyleDefault
                                 handler:^(UIAlertAction *a) {
                                     [weakSelf showButtonMapping:
                                         MKButtonMappingModeTouch];
                                 }]];
    [menu addAction:[UIAlertAction
                         actionWithTitle:NSLocalizedString(@"mapping.controller.title", nil)
                                   style:UIAlertActionStyleDefault
                                 handler:^(UIAlertAction *a) {
                                     [weakSelf showButtonMapping:
                                         MKButtonMappingModeController];
                                 }]];
    [menu addAction:[UIAlertAction
                         actionWithTitle:NSLocalizedString(@"mapping.keyboard.title", nil)
                                   style:UIAlertActionStyleDefault
                                 handler:^(UIAlertAction *a) {
                                     [weakSelf showButtonMapping:
                                         MKButtonMappingModeKeyboard];
                                 }]];
    [menu addAction:[UIAlertAction
                         actionWithTitle:[NSString stringWithFormat:@"%@: %@",
                             NSLocalizedString(@"external.title", nil),
                             NSLocalizedString(
                                 MKPrefs.externalDisplayMode ==
                                         MKExternalDisplayModeBothScreens
                                     ? @"external.bothScreens"
                                     : @"external.topScreen",
                                 nil)]
                                   style:UIAlertActionStyleDefault
                                 handler:^(UIAlertAction *a) {
                                     [MKPrefs setExternalDisplayMode:
                                         MKPrefs.externalDisplayMode ==
                                                 MKExternalDisplayModeBothScreens
                                             ? MKExternalDisplayModeTopScreen
                                             : MKExternalDisplayModeBothScreens];
                                     [MKExternalDisplay.sharedDisplay refresh];
                                     resume();
                                 }]];
    [menu addAction:[UIAlertAction
                         actionWithTitle:NSLocalizedString(@"play.hideControls", nil)
                                   style:UIAlertActionStyleDefault
                                 handler:^(UIAlertAction *a) {
                                     [weakSelf setControlsHiddenByUser:YES];
                                     resume();
                                 }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"play.quit", nil)
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *a) {
                                                [weakSelf confirmQuit];
                                            }]];
    menu.popoverPresentationController.sourceView = self.view;
    menu.popoverPresentationController.sourceRect = self.menuButton.frame;
    [self presentViewController:menu animated:YES completion:nil];
}

// Screen recording via ReplayKit (system recorder; microphone off).
// The whole screen is captured, including the touch controls.
- (void)toggleRecording {
    RPScreenRecorder *recorder = RPScreenRecorder.sharedRecorder;
    __weak MKPlayViewController *weakSelf = self;
    if (self.recording) {
        // Stay paused while the preview/share sheet is up; the
        // delegate resumes play when it is dismissed.
        [recorder stopRecordingWithHandler:^(RPPreviewViewController *preview,
                                             NSError *error) {
          dispatch_async(dispatch_get_main_queue(), ^{
            MKPlayViewController *self_ = weakSelf;
            if (!self_) return;
            self_.recording = NO;
            if (preview) {
                preview.previewControllerDelegate = self_;
                preview.modalPresentationStyle = UIModalPresentationFullScreen;
                [self_ presentViewController:preview animated:YES completion:nil];
            } else {
                [self_ showRecordingError:error];
            }
          });
        }];
        return;
    }
    if (!recorder.isAvailable) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:nil
                             message:NSLocalizedString(@"play.recordUnavailable", nil)
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction
            actionWithTitle:@"OK"
                      style:UIAlertActionStyleDefault
                    handler:^(__unused UIAlertAction *a) {
                        [MKCoreSession.sharedSession setPaused:NO];
                    }]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    recorder.microphoneEnabled = NO;
    [recorder startRecordingWithHandler:^(NSError *error) {
      dispatch_async(dispatch_get_main_queue(), ^{
        MKPlayViewController *self_ = weakSelf;
        if (!self_) return;
        if (error) {
            [self_ showRecordingError:error];
            return;
        }
        self_.recording = YES;
        [MKCoreSession.sharedSession setPaused:NO];
      });
    }];
}

- (void)showRecordingError:(NSError *)error {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:NSLocalizedString(@"play.recordFailed", nil)
                         message:error.localizedDescription
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction
        actionWithTitle:@"OK"
                  style:UIAlertActionStyleDefault
                handler:^(__unused UIAlertAction *a) {
                    [MKCoreSession.sharedSession setPaused:NO];
                }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)previewControllerDidFinish:(RPPreviewViewController *)previewController {
    [previewController dismissViewControllerAnimated:YES completion:^{
        [MKCoreSession.sharedSession setPaused:NO];
    }];
}

- (void)speedMenu {
    UIAlertController *menu =
        [UIAlertController alertControllerWithTitle:NSLocalizedString(@"play.speed", nil)
                                            message:nil
                                     preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSNumber *speed in @[@0.5, @1, @2, @3, @4, @5]) {
        NSString *title = [NSString stringWithFormat:@"%@%@x",
                           [speed doubleValue] == self.speedMultiplier ? @"✓ " : @"　",
                           speed];
        [menu addAction:[UIAlertAction actionWithTitle:title
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *a) {
                                                    self.speedMultiplier = [speed doubleValue];
                                                    [MKCoreSession.sharedSession
                                                        setSpeedMultiplier:self.speedMultiplier];
                                                    [self savePerGameSettings];
                                                    [MKCoreSession.sharedSession setPaused:NO];
                                                }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                                              style:UIAlertActionStyleCancel
                                            handler:^(UIAlertAction *a) {
                                                [MKCoreSession.sharedSession setPaused:NO];
                                            }]];
    menu.popoverPresentationController.sourceView = self.view;
    menu.popoverPresentationController.sourceRect = self.menuButton.frame;
    [self presentViewController:menu animated:YES completion:nil];
}

- (void)stateMenuSaving:(BOOL)saving {
    // Refuse up front (with the reason) where save states cannot
    // work: online LLE, Artic setup, HOME Menu, or a Room. The core
    // enforces the same check in saveStateSlot:/loadStateSlot:.
    MKCoreSession *session = MKCoreSession.sharedSession;
    NSString *blockedKey = session.articSession ? @"state.error.artic"
        : session.homeMenuSession ? @"state.error.homeMenu"
        : MKCoreSession.onlineLLEEnabled ? @"state.error.onlineLLE"
        : session.roomState != MKRoomStateIdle ? @"state.error.room"
        : nil;
    if (blockedKey) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:NSLocalizedString(@"state.error.title", nil)
                             message:NSLocalizedString(blockedKey, nil)
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction
            actionWithTitle:NSLocalizedString(@"common.close", nil)
                      style:UIAlertActionStyleDefault
                    handler:^(UIAlertAction *a) {
                        [MKCoreSession.sharedSession setPaused:NO];
                    }]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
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
    nav.presentationController.delegate = slots;
    [self presentViewController:nav animated:YES completion:nil];
}

// MARK: Rewind

- (void)rewindHoldChanged:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan)
        [self startRewindHold];
    else if (gesture.state == UIGestureRecognizerStateEnded ||
             gesture.state == UIGestureRecognizerStateCancelled ||
             gesture.state == UIGestureRecognizerStateFailed)
        [self stopRewindHold];
}

- (void)startRewindHold {
    if (self.rewindTimer) return;
    if (![self rewindStepAndShow]) return;
    __weak MKPlayViewController *weakSelf = self;
    self.rewindTimer = [NSTimer
        scheduledTimerWithTimeInterval:0.35
                               repeats:YES
                                 block:^(__unused NSTimer *timer) {
                                     MKPlayViewController *self_ = weakSelf;
                                     if (!self_) return;
                                     if (![self_ rewindStepAndShow] &&
                                         MKCoreSession.sharedSession
                                                 .rewindSnapshotCount == 0)
                                         [self_ stopRewindHold];
                                 }];
}

- (void)stopRewindHold {
    [self.rewindTimer invalidate];
    self.rewindTimer = nil;
    __weak MKPlayViewController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       if (!weakSelf.rewindTimer)
                           weakSelf.rewindLabel.hidden = YES;
                   });
}

/// One step back; shows how much buffer remains. NO when rewind is
/// off/unavailable (online LLE, Room, Artic) or the buffer is empty.
- (BOOL)rewindStepAndShow {
    MKCoreSession *session = MKCoreSession.sharedSession;
    if (![session rewindStep]) return NO;
    self.rewindLabel.text = [NSString
        stringWithFormat:@" %@ ",
            [NSString stringWithFormat:
                          NSLocalizedString(@"play.rewindRemaining", nil),
                          (long)lround(session.rewindBufferedSeconds)]];
    [self.rewindLabel sizeToFit];
    CGRect safe = self.view.safeAreaLayoutGuide.layoutFrame;
    CGSize size = self.rewindLabel.bounds.size;
    self.rewindLabel.frame = CGRectMake(
        safe.origin.x + (safe.size.width - size.width) / 2,
        safe.origin.y + 8, size.width, size.height + 6);
    self.rewindLabel.hidden = NO;
    [self.view bringSubviewToFront:self.rewindLabel];
    if (!self.rewindTimer) {
        __weak MKPlayViewController *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(1.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
                           if (!weakSelf.rewindTimer)
                               weakSelf.rewindLabel.hidden = YES;
                       });
    }
    return YES;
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
    menu.popoverPresentationController.sourceRect = self.menuButton.frame;
    [self presentViewController:menu animated:YES completion:nil];
}

@end
