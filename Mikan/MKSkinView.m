#import "MKSkinView.h"
#import "MKPrefs.h"

// One active touch: which items it currently activates and where it is
// (mapping coordinates), recomputed on every move.
@interface MKSkinTouch : NSObject
@property (nonatomic) CGPoint point;
@property (nonatomic, strong) NSMutableSet<MKSkinItem *> *items;
@end
@implementation MKSkinTouch
- (instancetype)init {
    if (self = [super init]) _items = [NSMutableSet set];
    return self;
}
@end

@interface MKSkinView ()
@property (nonatomic, strong, readwrite) MKSkin *skin;
@property (nonatomic, strong, readwrite) MKSkinRepresentation *representation;
@property (nonatomic, strong) UIImageView *backgroundView;
/// Per-item art views, parallel to representation.items (NSNull when
/// the item has no art of its own).
@property (nonatomic, strong) NSMutableArray *itemViews;
@property (nonatomic, strong) NSMutableDictionary<NSValue *, MKSkinTouch *> *touches;
@property (nonatomic) NSInteger pageIndex;      // RetroArch
@property (nonatomic) BOOL pageManuallyChosen;  // RetroArch
@property (nonatomic) CGSize lastLayoutSize;
// Currently emitted input state, for diffing.
@property (nonatomic, strong) NSMutableSet<NSNumber *> *pressedButtons;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *pressedActions;
@property (nonatomic) CGPoint analogLeft, analogRight;
@property (nonatomic) BOOL pointerPressed;
@property (nonatomic) CGPoint pointer;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIImage *> *imageCache;
@property (nonatomic, copy) NSString *backgroundCacheKey;
@end

@implementation MKSkinView

- (instancetype)initWithSkin:(MKSkin *)skin {
    if (self = [super initWithFrame:CGRectZero]) {
        _skin = skin;
        _pageIndex = -1;
        _touches = [NSMutableDictionary dictionary];
        _itemViews = [NSMutableArray array];
        _imageCache = [NSMutableDictionary dictionary];
        _pressedButtons = [NSMutableSet set];
        _pressedActions = [NSMutableSet set];
        self.multipleTouchEnabled = YES;
        self.backgroundColor = UIColor.clearColor;
        _backgroundView = [UIImageView new];
        _backgroundView.contentMode = UIViewContentModeScaleToFill;
        [self addSubview:_backgroundView];
    }
    return self;
}

- (BOOL)hasMenuItem {
    for (MKSkinItem *item in self.representation.items)
        for (MKSkinBind *bind in item.binds)
            if (bind.input.kind == MK_SKIN_INPUT_ACTION &&
                bind.input.action == MK_SKIN_ACTION_MENU)
                return YES;
    return NO;
}

#pragma mark - Layout

/// Where the mapping coordinate space lands in view coordinates.
- (CGRect)contentRect {
    MKSkinRepresentation *rep = self.representation;
    if (!rep || CGRectIsEmpty(self.bounds)) return CGRectZero;
    CGRect area = self.bounds;
    if (!CGRectIsNull(rep.placement)) {
        // RetroArch overlay rect, normalized. fullScreen is relative
        // to the window; otherwise to the game viewport, which the
        // play screen sizes to this view's bounds area above the
        // controls — approximated by the full bounds here because the
        // skin view itself spans the play screen (see docs/SKINS.md).
        area = CGRectMake(self.bounds.origin.x +
                              rep.placement.origin.x * self.bounds.size.width,
                          self.bounds.origin.y +
                              rep.placement.origin.y * self.bounds.size.height,
                          rep.placement.size.width * self.bounds.size.width,
                          rep.placement.size.height * self.bounds.size.height);
    }
    double aspect = rep.aspectRatio > 0 ? rep.aspectRatio
        : rep.mappingSize.height > 0
            ? rep.mappingSize.width / rep.mappingSize.height : 1;
    if (!(aspect > 0) || CGRectIsEmpty(area)) return area;
    // Aspect-fit the mapping space inside the area, centered. For
    // RetroArch normalized overlays without an aspect ratio, the
    // mapping space is square and the art is meant to stretch, so
    // fill the area instead of letterboxing.
    if (self.skin.format == MKSkinFormatRetroArch && rep.aspectRatio <= 0 &&
        rep.mappingSize.width == rep.mappingSize.height)
        return area;
    CGFloat width = area.size.width;
    CGFloat height = width / aspect;
    if (height > area.size.height) {
        height = area.size.height;
        width = height * aspect;
    }
    return CGRectMake(area.origin.x + (area.size.width - width) / 2,
                      area.origin.y + (area.size.height - height) / 2,
                      width, height);
}

- (CGPoint)viewPointForMappingPoint:(CGPoint)point {
    CGRect content = [self contentRect];
    CGSize mapping = self.representation.mappingSize;
    if (mapping.width < 1 || mapping.height < 1) return point;
    return CGPointMake(content.origin.x +
                           point.x / mapping.width * content.size.width,
                       content.origin.y +
                           point.y / mapping.height * content.size.height);
}
- (CGRect)viewRectForMappingRect:(CGRect)rect {
    CGPoint origin = [self viewPointForMappingPoint:rect.origin];
    CGPoint corner = [self viewPointForMappingPoint:
        CGPointMake(CGRectGetMaxX(rect), CGRectGetMaxY(rect))];
    return CGRectMake(origin.x, origin.y,
                      corner.x - origin.x, corner.y - origin.y);
}
- (CGPoint)mappingPointForViewPoint:(CGPoint)point {
    CGRect content = [self contentRect];
    CGSize mapping = self.representation.mappingSize;
    if (CGRectIsEmpty(content) || mapping.width < 1) return point;
    return CGPointMake((point.x - content.origin.x) / content.size.width *
                           mapping.width,
                       (point.y - content.origin.y) / content.size.height *
                           mapping.height);
}

- (NSArray<NSValue *> *)screenRects {
    NSMutableArray<NSValue *> *rects = [NSMutableArray array];
    for (MKSkinScreen *screen in self.representation.screens)
        [rects addObject:[NSValue valueWithCGRect:
            [self viewRectForMappingRect:screen.outputFrame]]];
    return rects;
}

- (void)reloadRepresentation {
    CGSize size = self.bounds.size;
    if (size.width < 1 || size.height < 1) return;
    BOOL isPad = UIDevice.currentDevice.userInterfaceIdiom ==
                 UIUserInterfaceIdiomPad;
    BOOL splitView = isPad &&
        size.width < UIScreen.mainScreen.bounds.size.width * 0.7;
    NSInteger page = self.pageIndex;
    if (self.skin.format == MKSkinFormatRetroArch &&
        !self.pageManuallyChosen && self.skin.representations.count > 1) {
        // Pages are not orientation variants in the format, but
        // portrait/landscape page pairs are the common multi-page
        // shape: pick the page whose aspect matches the window until
        // the user switches pages by hand (overlay_next).
        double viewAspect = size.width / size.height;
        double bestScore = 1e100;
        NSInteger best = 0;
        for (NSUInteger i = 0; i < self.skin.representations.count; i++) {
            MKSkinRepresentation *rep = self.skin.representations[i];
            double aspect = rep.aspectRatio > 0 ? rep.aspectRatio
                : rep.mappingSize.width / MAX(1, rep.mappingSize.height);
            double score = fabs(log(aspect / viewAspect));
            if (score < bestScore) { bestScore = score; best = (NSInteger)i; }
        }
        // Only auto-pick when a page clearly matches this orientation
        // better than page 0; otherwise stay on the first page.
        MKSkinRepresentation *first = self.skin.representations.firstObject;
        double firstAspect = first.aspectRatio > 0 ? first.aspectRatio
            : first.mappingSize.width / MAX(1, first.mappingSize.height);
        if (best != 0 &&
            fabs(log(firstAspect / viewAspect)) - bestScore > 0.5)
            page = best;
        else if (page < 0)
            page = 0;
    }
    MKSkinRepresentation *rep =
        [self.skin representationForViewSize:size
                                       isPad:isPad
                                  splitView:splitView
                                   pageIndex:page];
    BOOL changed = rep != self.representation;
    if (changed) {
        [self releaseAllInputs];
        self.representation = rep;
        [self rebuildItemViews];
    }
    [self layoutSkin];
    if (changed) [self.delegate skinViewLayoutDidChange:self];
}

- (UIImage *)cachedImageForAssetName:(NSString *)name
                          targetSize:(CGSize)size {
    if (!name) return nil;
    UIImage *cached = self.imageCache[name];
    if (cached) return cached;
    UIImage *image = [self.skin imageForAssetName:name targetSize:size];
    if (image) self.imageCache[name] = image;
    return image;
}

- (void)rebuildItemViews {
    for (id view in self.itemViews)
        if ([view isKindOfClass:UIView.class]) [view removeFromSuperview];
    [self.itemViews removeAllObjects];
    for (MKSkinItem *item in self.representation.items) {
        NSString *art = item.thumbstickAssetName ?: item.assetName;
        if (!art) {
            [self.itemViews addObject:NSNull.null];
            continue;
        }
        UIImageView *view = [[UIImageView alloc] initWithImage:
            [self cachedImageForAssetName:art targetSize:item.frame.size]];
        view.contentMode = UIViewContentModeScaleToFill;
        view.userInteractionEnabled = NO;
        [self addSubview:view];
        [self.itemViews addObject:view];
    }
    [self setNeedsDisplay];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!CGSizeEqualToSize(self.bounds.size, self.lastLayoutSize)) {
        self.lastLayoutSize = self.bounds.size;
        [self reloadRepresentation];
    } else {
        [self layoutSkin];
    }
}

- (void)layoutSkin {
    MKSkinRepresentation *rep = self.representation;
    if (!rep) return;
    CGRect content = [self contentRect];
    self.backgroundView.frame = content;
    CGFloat pixelWidth = content.size.width * UIScreen.mainScreen.scale;
    NSString *cacheKey = [NSString stringWithFormat:@"%@/%ld",
                          rep.key, (long)(pixelWidth / 200)];
    if (![cacheKey isEqualToString:self.backgroundCacheKey]) {
        self.backgroundCacheKey = cacheKey;
        self.backgroundView.image =
            [self.skin backgroundImageForRepresentation:rep
                                             pixelWidth:pixelWidth];
    }
    self.alpha = rep.translucent ? MKPrefs.controllerOpacity : 1;
    [self layoutItemViewsWithPressedItems:[self currentlyPressedItems]];
    [self setNeedsDisplay];
}

- (NSSet<MKSkinItem *> *)currentlyPressedItems {
    NSMutableSet<MKSkinItem *> *pressed = [NSMutableSet set];
    for (MKSkinTouch *touch in self.touches.allValues)
        [pressed unionSet:touch.items];
    return pressed;
}

- (void)layoutItemViewsWithPressedItems:(NSSet<MKSkinItem *> *)pressed {
    NSArray<MKSkinItem *> *items = self.representation.items;
    for (NSUInteger i = 0; i < items.count && i < self.itemViews.count; i++) {
        id viewValue = self.itemViews[i];
        if (![viewValue isKindOfClass:UIImageView.class]) continue;
        UIImageView *view = viewValue;
        MKSkinItem *item = items[i];
        BOOL isPressed = [pressed containsObject:item];
        CGRect frame;
        if (item.kind == MKSkinItemKindAnalog && item.thumbstickAssetName) {
            // Knob: centered on the stick position, size from the skin.
            CGPoint center = CGPointMake(CGRectGetMidX(item.frame),
                                         CGRectGetMidY(item.frame));
            for (MKSkinTouch *touch in self.touches.allValues) {
                if (![touch.items containsObject:item]) continue;
                double halfW = item.frame.size.width / 2;
                double halfH = item.frame.size.height / 2;
                double dx = MAX(-halfW, MIN(halfW, touch.point.x - center.x));
                double dy = MAX(-halfH, MIN(halfH, touch.point.y - center.y));
                center = CGPointMake(center.x + dx, center.y + dy);
            }
            CGSize knob = item.thumbstickSize;
            if (knob.width < 1) knob = item.frame.size;
            frame = CGRectMake(center.x - knob.width / 2,
                               center.y - knob.height / 2,
                               knob.width, knob.height);
        } else {
            frame = item.frame;
        }
        view.frame = [self viewRectForMappingRect:frame];
        if (item.selectedAssetName) {
            UIImage *image = [self
                cachedImageForAssetName:isPressed ? item.selectedAssetName
                                                  : item.assetName
                             targetSize:item.frame.size];
            if (image && image != view.image) view.image = image;
        }
        // alpha_mod > 1 brightens while pressed; alpha cannot exceed
        // 1, so dim the unpressed state by the same factor instead.
        view.alpha = item.alphaMod > 1
            ? (isPressed ? 1 : 1.0 / item.alphaMod)
            : (isPressed ? item.alphaMod : 1);
        view.transform = isPressed && !item.selectedAssetName &&
                         item.kind == MKSkinItemKindButtons
            ? CGAffineTransformMakeScale(0.92, 0.92)
            : CGAffineTransformIdentity;
    }
}

- (void)drawRect:(CGRect)rect {
    // Pressed highlight for baked-in art (no per-item image), plus
    // the Delta debug overlay when the skin asks for it.
    NSSet<MKSkinItem *> *pressed = [self currentlyPressedItems];
    for (NSUInteger i = 0; i < self.representation.items.count; i++) {
        MKSkinItem *item = self.representation.items[i];
        BOOL hasArt = i < self.itemViews.count &&
            [self.itemViews[i] isKindOfClass:UIView.class];
        CGRect frame = [self viewRectForMappingRect:item.frame];
        if ([pressed containsObject:item] && !hasArt &&
            item.kind != MKSkinItemKindDecoration) {
            [[UIColor colorWithWhite:1 alpha:0.18] setFill];
            if (item.radial)
                [[UIBezierPath bezierPathWithOvalInRect:frame] fill];
            else
                [[UIBezierPath bezierPathWithRoundedRect:frame
                                            cornerRadius:8] fill];
        }
        if (self.skin.debug) {
            [[UIColor colorWithRed:1 green:0 blue:0 alpha:0.8] setStroke];
            UIBezierPath *path = [UIBezierPath bezierPathWithRect:frame];
            path.lineWidth = 1;
            [path stroke];
            [[UIColor colorWithRed:1 green:0 blue:0 alpha:0.35] setStroke];
            [[UIBezierPath bezierPathWithRect:
                [self viewRectForMappingRect:item.hitFrame]] stroke];
        }
    }
}

#pragma mark - Touch handling

- (NSSet<MKSkinItem *> *)itemsAtMappingPoint:(CGPoint)point
                              previousItems:(NSSet<MKSkinItem *> *)previous {
    NSMutableSet<MKSkinItem *> *frameHits = [NSMutableSet set];
    MKSkinItem *nearest = nil;
    double nearestDistance = 1e100;
    for (MKSkinItem *item in self.representation.items) {
        if (item.kind == MKSkinItemKindDecoration) continue;
        // range_mod: a pressed item's hitbox grows, so sliding a
        // little outside does not drop the input.
        BOOL wasPressed = [previous containsObject:item];
        CGRect frame = item.frame;
        if (wasPressed && item.rangeMod > 1) {
            double growX = frame.size.width * (item.rangeMod - 1) / 2;
            double growY = frame.size.height * (item.rangeMod - 1) / 2;
            frame = CGRectInset(frame, -growX, -growY);
        }
        BOOL inFrame = item.radial
            ? mk_skin_hit_test(point.x, point.y,
                               CGRectGetMidX(frame), CGRectGetMidY(frame),
                               frame.size.width / 2, frame.size.height / 2,
                               1, 1, 1, 1, 1)
            : CGRectContainsPoint(frame, point);
        if (inFrame) {
            [frameHits addObject:item];
            continue;
        }
        if ([item hitTestPoint:point]) {
            double dx = point.x - CGRectGetMidX(item.frame);
            double dy = point.y - CGRectGetMidY(item.frame);
            double distance = dx * dx + dy * dy;
            if (distance < nearestDistance) {
                nearestDistance = distance;
                nearest = item;
            }
        }
    }
    // Inside real frames, overlapping items all fire (combo buttons).
    // In padding only, the nearest item wins so A/B padding does not
    // press both. Exclusive items (RetroArch) suppress the rest.
    NSSet<MKSkinItem *> *hits = frameHits.count ? frameHits
        : nearest ? [NSSet setWithObject:nearest] : [NSSet set];
    NSMutableSet<MKSkinItem *> *exclusive = [NSMutableSet set];
    for (MKSkinItem *item in hits)
        if (item.exclusive ||
            (item.rangeModExclusive && [previous containsObject:item]))
            [exclusive addObject:item];
    if (exclusive.count && exclusive.count < hits.count) {
        // Keep the smallest exclusive hitbox.
        MKSkinItem *smallest = nil;
        double smallestArea = 1e100;
        for (MKSkinItem *item in exclusive) {
            double area = item.frame.size.width * item.frame.size.height;
            if (area < smallestArea) { smallestArea = area; smallest = item; }
        }
        return [NSSet setWithObject:smallest];
    }
    return hits;
}

- (void)updateTouch:(UITouch *)touch {
    NSValue *key = [NSValue valueWithNonretainedObject:touch];
    MKSkinTouch *state = self.touches[key];
    if (!state) {
        state = [MKSkinTouch new];
        self.touches[key] = state;
    }
    state.point = [self mappingPointForViewPoint:
                       [touch locationInView:self]];
    state.items = [[self itemsAtMappingPoint:state.point
                               previousItems:state.items] mutableCopy];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *touch in touches) [self updateTouch:touch];
    [self emitInputChanges];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *touch in touches) [self updateTouch:touch];
    [self emitInputChanges];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *touch in touches)
        [self.touches removeObjectForKey:
            [NSValue valueWithNonretainedObject:touch]];
    [self emitInputChanges];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches
               withEvent:(UIEvent *)event {
    [self touchesEnded:touches withEvent:event];
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) [self releaseAllInputs];
}

- (void)releaseAllInputs {
    [self.touches removeAllObjects];
    [self emitInputChanges];
}

/// Recompute the union of every touch's input and emit the diff.
- (void)emitInputChanges {
    NSMutableSet<NSNumber *> *buttons = [NSMutableSet set];
    NSMutableSet<NSNumber *> *actions = [NSMutableSet set];
    CGPoint analog[2] = {CGPointZero, CGPointZero};
    BOOL analogActive[2] = {NO, NO};
    BOOL pointerPressed = NO;
    CGPoint pointer = CGPointZero;

    for (MKSkinTouch *touch in self.touches.allValues) {
        for (MKSkinItem *item in touch.items) {
            switch (item.kind) {
            case MKSkinItemKindButtons:
                [self collectBinds:item.binds
                           buttons:buttons actions:actions
                            analog:analog analogActive:analogActive];
                break;
            case MKSkinItemKindDPad: {
                // 3x3 grid over the frame; padding touches clamp to
                // the nearest edge cell.
                double relX = (touch.point.x - item.frame.origin.x) /
                              item.frame.size.width;
                double relY = (touch.point.y - item.frame.origin.y) /
                              item.frame.size.height;
                relX = MAX(0, MIN(0.999, relX));
                relY = MAX(0, MIN(0.999, relY));
                int dirs = mk_skin_dpad_directions(relX, relY);
                [self collectDirections:dirs item:item
                                buttons:buttons actions:actions
                                 analog:analog analogActive:analogActive];
                break;
            }
            case MKSkinItemKindArea8: {
                double dx = (touch.point.x - CGRectGetMidX(item.frame)) /
                            MAX(1, item.frame.size.width / 2);
                double dy = (touch.point.y - CGRectGetMidY(item.frame)) /
                            MAX(1, item.frame.size.height / 2);
                int dirs = mk_skin_area8_directions(dx, dy);
                [self collectDirections:dirs item:item
                                buttons:buttons actions:actions
                                 analog:analog analogActive:analogActive];
                break;
            }
            case MKSkinItemKindAnalog: {
                double x, y;
                mk_skin_stick_vector(
                    touch.point.x - CGRectGetMidX(item.frame),
                    touch.point.y - CGRectGetMidY(item.frame),
                    item.frame.size.width / 2, item.frame.size.height / 2,
                    0.1, item.saturatePct, &x, &y);
                NSInteger stick = item.stick == 1 ? 1 : 0;
                analog[stick] = CGPointMake(x, y);
                analogActive[stick] = YES;
                // Buttons mapped onto a thumbstick still fire by
                // direction (Delta allows non-direction values).
                if (item.directionBinds.count) {
                    int dirs = 0;
                    if (y < -0.5) dirs |= MK_SKIN_DIR_UP;
                    if (y > 0.5) dirs |= MK_SKIN_DIR_DOWN;
                    if (x < -0.5) dirs |= MK_SKIN_DIR_LEFT;
                    if (x > 0.5) dirs |= MK_SKIN_DIR_RIGHT;
                    [self collectDirections:dirs item:item
                                    buttons:buttons actions:actions
                                     analog:analog
                               analogActive:analogActive];
                }
                break;
            }
            case MKSkinItemKindTouchscreen: {
                double relX = (touch.point.x - item.frame.origin.x) /
                              item.frame.size.width;
                double relY = (touch.point.y - item.frame.origin.y) /
                              item.frame.size.height;
                relX = MAX(0, MIN(1, relX));
                relY = MAX(0, MIN(1, relY));
                // The core frame stacks both DS screens; the touch
                // item covers the lower one. Use the matching
                // screen's inputFrame when the skin declares it.
                double topFraction = 0.5, heightFraction = 0.5;
                for (MKSkinScreen *screen in self.representation.screens) {
                    if (CGRectIsNull(screen.inputFrame)) continue;
                    if (fabs(screen.outputFrame.origin.x -
                             item.frame.origin.x) < 2 &&
                        fabs(screen.outputFrame.origin.y -
                             item.frame.origin.y) < 2) {
                        double total = 384; // DS combined height
                        topFraction = screen.inputFrame.origin.y / total;
                        heightFraction =
                            screen.inputFrame.size.height / total;
                    }
                }
                pointer = CGPointMake(relX * 2 - 1,
                                      (topFraction +
                                       relY * heightFraction) * 2 - 1);
                pointerPressed = YES;
                break;
            }
            case MKSkinItemKindDecoration:
                break;
            }
        }
    }

    // Page switching is handled here, not by the delegate, and only
    // after this emit finishes (it releases every input).
    NSNumber *nextPage = @(MK_SKIN_ACTION_NEXT_PAGE);
    BOOL shouldAdvancePage = [actions containsObject:nextPage] &&
        ![self.pressedActions containsObject:nextPage];
    [actions removeObject:nextPage];

    for (NSNumber *button in buttons)
        if (![self.pressedButtons containsObject:button])
            [self.delegate skinView:self
                          setButton:button.integerValue pressed:YES];
    for (NSNumber *button in self.pressedButtons)
        if (![buttons containsObject:button])
            [self.delegate skinView:self
                          setButton:button.integerValue pressed:NO];
    self.pressedButtons = buttons;

    for (NSNumber *action in actions)
        if (![self.pressedActions containsObject:action])
            [self.delegate skinView:self
                      performAction:(MKSkinAction)action.integerValue
                            pressed:YES];
    for (NSNumber *action in self.pressedActions)
        if (![actions containsObject:action])
            [self.delegate skinView:self
                      performAction:(MKSkinAction)action.integerValue
                            pressed:NO];
    self.pressedActions = actions;

    CGPoint left = analogActive[0] ? analog[0] : CGPointZero;
    CGPoint right = analogActive[1] ? analog[1] : CGPointZero;
    if (!CGPointEqualToPoint(left, self.analogLeft)) {
        self.analogLeft = left;
        [self.delegate skinView:self setAnalogX:left.x y:left.y
                    rightStick:NO];
    }
    if (!CGPointEqualToPoint(right, self.analogRight)) {
        self.analogRight = right;
        [self.delegate skinView:self setAnalogX:right.x y:right.y
                    rightStick:YES];
    }
    if (pointerPressed != self.pointerPressed ||
        (pointerPressed && !CGPointEqualToPoint(pointer, self.pointer))) {
        self.pointerPressed = pointerPressed;
        self.pointer = pointer;
        [self.delegate skinView:self setPointerX:pointer.x y:pointer.y
                        pressed:pointerPressed];
    }

    [self layoutItemViewsWithPressedItems:[self currentlyPressedItems]];
    [self setNeedsDisplay];
    if (shouldAdvancePage) [self advancePage];
}

- (void)collectBinds:(NSArray<MKSkinBind *> *)binds
             buttons:(NSMutableSet<NSNumber *> *)buttons
             actions:(NSMutableSet<NSNumber *> *)actions
              analog:(CGPoint *)analog
        analogActive:(BOOL *)analogActive {
    for (MKSkinBind *bind in binds) {
        MKSkinInput input = bind.input;
        switch (input.kind) {
        case MK_SKIN_INPUT_BUTTON:
            [buttons addObject:@(input.button)];
            break;
        case MK_SKIN_INPUT_ACTION:
            [actions addObject:@(input.action)];
            break;
        case MK_SKIN_INPUT_ANALOG_DIR: {
            NSInteger stick = input.stick == 1 ? 1 : 0;
            CGPoint value = analogActive[stick] ? analog[stick]
                                                : CGPointZero;
            if (input.axis == 0) value.x = input.sign;
            else value.y = input.sign;
            analog[stick] = value;
            analogActive[stick] = YES;
            break;
        }
        default:
            break;
        }
    }
}

- (void)collectDirections:(int)dirs
                     item:(MKSkinItem *)item
                  buttons:(NSMutableSet<NSNumber *> *)buttons
                  actions:(NSMutableSet<NSNumber *> *)actions
                   analog:(CGPoint *)analog
             analogActive:(BOOL *)analogActive {
    NSDictionary<NSString *, NSNumber *> *flags = @{
        @"up": @(MK_SKIN_DIR_UP), @"down": @(MK_SKIN_DIR_DOWN),
        @"left": @(MK_SKIN_DIR_LEFT), @"right": @(MK_SKIN_DIR_RIGHT),
    };
    for (NSString *dir in flags)
        if (dirs & flags[dir].intValue)
            [self collectBinds:item.directionBinds[dir] ?: @[]
                       buttons:buttons actions:actions
                        analog:analog analogActive:analogActive];
}

- (void)advancePage {
    if (self.skin.representations.count < 2) return;
    // Find the pressed next-page item's target, if it names one.
    NSString *target = nil;
    for (MKSkinTouch *touch in self.touches.allValues)
        for (MKSkinItem *item in touch.items)
            if (item.nextTarget) target = item.nextTarget;
    NSInteger current = self.pageIndex >= 0 ? self.pageIndex
        : (NSInteger)[self.skin.representations
              indexOfObject:self.representation];
    NSInteger next = (current + 1) %
                     (NSInteger)self.skin.representations.count;
    if (target) {
        for (NSUInteger i = 0; i < self.skin.representations.count; i++)
            if ([self.skin.representations[i].name isEqualToString:target])
                next = (NSInteger)i;
    }
    self.pageIndex = next;
    self.pageManuallyChosen = YES;
    // Release first so buttons do not stick across pages; the touch
    // that pressed overlay_next ends with the page change.
    [self.touches removeAllObjects];
    self.representation = nil;
    [self reloadRepresentation];
}

@end
