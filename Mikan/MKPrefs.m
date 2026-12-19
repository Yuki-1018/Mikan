#import "MKPrefs.h"

static NSString *const MKAccentIndexKey = @"MKAccentIndex";
static NSString *const MKControllerOpacityKey = @"MKControllerOpacity";
static NSString *const MKControllerScaleKey = @"MKControllerScale";
static NSString *const MKPerGameSettingsKey = @"MKPerGameSettings";
static NSString *const MKLayoutPortraitKey = @"MKControlLayoutPortrait";
static NSString *const MKLayoutLandscapeKey = @"MKControlLayoutLandscape";
static NSString *const MKTouchButtonMapKey = @"MKTouchButtonMap";
static NSString *const MKControllerButtonMapKey = @"MKControllerButtonMap";
static NSString *const MKControllerStickSwapKey = @"MKControllerStickSwap";
static NSString *const MKExternalDisplayModeKey = @"MKExternalDisplayMode";
static NSString *const MKRewindEnabledKey = @"MKRewindEnabled";
static NSString *const MKRewindIntervalKey = @"MKRewindIntervalSeconds";
static NSString *const MKRewindLengthKey = @"MKRewindLengthSeconds";

@implementation MKPrefs

+ (NSArray<UIColor *> *)accentColors {
    return @[
        [UIColor colorWithRed:0.96 green:0.55 blue:0.10 alpha:1.0], // mikan
        [UIColor colorWithRed:0.10 green:0.48 blue:0.95 alpha:1.0], // blue
        [UIColor colorWithRed:0.20 green:0.72 blue:0.35 alpha:1.0], // green
        [UIColor colorWithRed:0.95 green:0.35 blue:0.55 alpha:1.0], // pink
        [UIColor colorWithRed:0.55 green:0.35 blue:0.90 alpha:1.0], // purple
        [UIColor colorWithRed:0.05 green:0.65 blue:0.65 alpha:1.0], // teal
    ];
}

+ (NSArray<NSString *> *)accentNameKeys {
    return @[@"settings.accent.orange", @"settings.accent.blue",
             @"settings.accent.green", @"settings.accent.pink",
             @"settings.accent.purple", @"settings.accent.teal"];
}

+ (NSInteger)accentIndex {
    NSInteger index = [NSUserDefaults.standardUserDefaults
        integerForKey:MKAccentIndexKey];
    if (index < 0 || index >= (NSInteger)self.accentColors.count) return 0;
    return index;
}

+ (void)setAccentIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.accentColors.count) index = 0;
    [NSUserDefaults.standardUserDefaults setInteger:index
                                             forKey:MKAccentIndexKey];
    [self applyAccentToWindows];
}

+ (UIColor *)accentColor {
    return self.accentColors[(NSUInteger)self.accentIndex];
}

+ (void)applyAccentToWindows {
    UIColor *color = self.accentColor;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows)
            window.tintColor = color;
    }
}

+ (double)controllerOpacity {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![defaults objectForKey:MKControllerOpacityKey]) return 1.0;
    return MIN(1.0, MAX(0.3, [defaults doubleForKey:MKControllerOpacityKey]));
}

+ (void)setControllerOpacity:(double)value {
    [NSUserDefaults.standardUserDefaults
        setDouble:MIN(1.0, MAX(0.3, value)) forKey:MKControllerOpacityKey];
}

+ (double)controllerScale {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![defaults objectForKey:MKControllerScaleKey]) return 1.0;
    return MIN(1.2, MAX(0.8, [defaults doubleForKey:MKControllerScaleKey]));
}

+ (void)setControllerScale:(double)value {
    [NSUserDefaults.standardUserDefaults
        setDouble:MIN(1.2, MAX(0.8, value)) forKey:MKControllerScaleKey];
}

+ (BOOL)rewindEnabled {
    return [NSUserDefaults.standardUserDefaults boolForKey:MKRewindEnabledKey];
}

+ (void)setRewindEnabled:(BOOL)enabled {
    [NSUserDefaults.standardUserDefaults setBool:enabled
                                          forKey:MKRewindEnabledKey];
}

+ (NSInteger)rewindIntervalSeconds {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![defaults objectForKey:MKRewindIntervalKey]) return 2;
    return MIN(10, MAX(1, [defaults integerForKey:MKRewindIntervalKey]));
}

+ (void)setRewindIntervalSeconds:(NSInteger)seconds {
    [NSUserDefaults.standardUserDefaults
        setInteger:MIN(10, MAX(1, seconds)) forKey:MKRewindIntervalKey];
}

+ (NSInteger)rewindLengthSeconds {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![defaults objectForKey:MKRewindLengthKey]) return 60;
    return MIN(120, MAX(15, [defaults integerForKey:MKRewindLengthKey]));
}

+ (void)setRewindLengthSeconds:(NSInteger)seconds {
    [NSUserDefaults.standardUserDefaults
        setInteger:MIN(120, MAX(15, seconds)) forKey:MKRewindLengthKey];
}

+ (NSString *)perGameKeyForTitleID:(uint64_t)titleID {
    return [NSString stringWithFormat:@"%016llX",
                                      (unsigned long long)titleID];
}

+ (NSDictionary<NSString *, NSNumber *> *)perGameSettingsForTitleID:(uint64_t)titleID {
    if (!titleID) return nil;
    NSDictionary *all = [NSUserDefaults.standardUserDefaults
        dictionaryForKey:MKPerGameSettingsKey];
    NSDictionary *settings = all[[self perGameKeyForTitleID:titleID]];
    return [settings isKindOfClass:NSDictionary.class] ? settings : nil;
}

+ (void)savePerGameSettings:(NSDictionary<NSString *, NSNumber *> *)settings
                 forTitleID:(uint64_t)titleID {
    if (!titleID || !settings.count) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *all =
        [[defaults dictionaryForKey:MKPerGameSettingsKey] mutableCopy]
            ?: [NSMutableDictionary dictionary];
    all[[self perGameKeyForTitleID:titleID]] = settings;
    [defaults setObject:all forKey:MKPerGameSettingsKey];
}


// MARK: Drag-to-position controller layout

+ (NSString *)layoutKeyPortrait:(BOOL)portrait {
    return portrait ? MKLayoutPortraitKey : MKLayoutLandscapeKey;
}

+ (CGPoint)controlLayoutOffsetForID:(NSString *)controlID portrait:(BOOL)portrait {
    NSDictionary *all = [NSUserDefaults.standardUserDefaults
        dictionaryForKey:[self layoutKeyPortrait:portrait]];
    NSArray *pair = all[controlID];
    if (![pair isKindOfClass:NSArray.class] || pair.count != 2 ||
        ![pair[0] isKindOfClass:NSNumber.class] ||
        ![pair[1] isKindOfClass:NSNumber.class])
        return CGPointZero;
    double dx = [pair[0] doubleValue], dy = [pair[1] doubleValue];
    if (!isfinite(dx) || !isfinite(dy)) return CGPointZero;
    return CGPointMake(MIN(1.0, MAX(-1.0, dx)), MIN(1.0, MAX(-1.0, dy)));
}

+ (void)setControlLayoutOffset:(CGPoint)offset
                       forID:(NSString *)controlID
                    portrait:(BOOL)portrait {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *key = [self layoutKeyPortrait:portrait];
    NSMutableDictionary *all =
        [[defaults dictionaryForKey:key] mutableCopy]
            ?: [NSMutableDictionary dictionary];
    if (fabs(offset.x) < 0.0005 && fabs(offset.y) < 0.0005) {
        [all removeObjectForKey:controlID];
    } else {
        all[controlID] = @[@(MIN(1.0, MAX(-1.0, offset.x))),
                           @(MIN(1.0, MAX(-1.0, offset.y)))];
    }
    if (all.count)
        [defaults setObject:all forKey:key];
    else
        [defaults removeObjectForKey:key];
}

+ (void)resetControlLayoutPortrait:(BOOL)portrait {
    [NSUserDefaults.standardUserDefaults
        removeObjectForKey:[self layoutKeyPortrait:portrait]];
}

+ (NSString *)layoutKeyForSystem:(NSString *)system portrait:(BOOL)portrait {
    return [NSString stringWithFormat:@"MKControlLayout.%@.%@",
        system, portrait ? @"portrait" : @"landscape"];
}

+ (CGPoint)controlLayoutOffsetForSystem:(NSString *)system
                              controlID:(NSString *)controlID
                               portrait:(BOOL)portrait {
    NSDictionary *all = [NSUserDefaults.standardUserDefaults
        dictionaryForKey:[self layoutKeyForSystem:system portrait:portrait]];
    NSArray *pair = all[controlID];
    if (![pair isKindOfClass:NSArray.class] || pair.count != 2 ||
        ![pair[0] isKindOfClass:NSNumber.class] ||
        ![pair[1] isKindOfClass:NSNumber.class])
        return CGPointZero;
    double dx = [pair[0] doubleValue], dy = [pair[1] doubleValue];
    if (!isfinite(dx) || !isfinite(dy)) return CGPointZero;
    return CGPointMake(MIN(1.0, MAX(-1.0, dx)), MIN(1.0, MAX(-1.0, dy)));
}

+ (void)setControlLayoutOffset:(CGPoint)offset
                     forSystem:(NSString *)system
                     controlID:(NSString *)controlID
                      portrait:(BOOL)portrait {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *key = [self layoutKeyForSystem:system portrait:portrait];
    NSMutableDictionary *all =
        [[defaults dictionaryForKey:key] mutableCopy]
            ?: [NSMutableDictionary dictionary];
    if (fabs(offset.x) < 0.0005 && fabs(offset.y) < 0.0005) {
        [all removeObjectForKey:controlID];
    } else {
        all[controlID] = @[@(MIN(1.0, MAX(-1.0, offset.x))),
                           @(MIN(1.0, MAX(-1.0, offset.y)))];
    }
    if (all.count)
        [defaults setObject:all forKey:key];
    else
        [defaults removeObjectForKey:key];
}

+ (void)resetControlLayoutForSystem:(NSString *)system portrait:(BOOL)portrait {
    [NSUserDefaults.standardUserDefaults
        removeObjectForKey:[self layoutKeyForSystem:system portrait:portrait]];
}

+ (void)resetAllControlLayouts {
    [self resetControlLayoutPortrait:YES];
    [self resetControlLayoutPortrait:NO];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    for (NSString *key in defaults.dictionaryRepresentation.allKeys) {
        if ([key hasPrefix:@"MKControlLayout."] ||
            [key hasPrefix:@"MKRetroLayout."])
            [defaults removeObjectForKey:key];
    }
}

+ (BOOL)hasCustomControlLayout {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([defaults dictionaryForKey:MKLayoutPortraitKey].count > 0 ||
        [defaults dictionaryForKey:MKLayoutLandscapeKey].count > 0)
        return YES;
    for (NSString *key in defaults.dictionaryRepresentation.allKeys) {
        if ([key hasPrefix:@"MKControlLayout."] &&
            [defaults dictionaryForKey:key].count > 0)
            return YES;
    }
    return NO;
}

// MARK: Touch-button remapping

+ (NSArray<NSString *> *)touchButtonSlots {
    return @[@"A", @"B", @"X", @"Y", @"L", @"R", @"ZL", @"ZR",
             @"START", @"SELECT", @"UP", @"DOWN", @"LEFT", @"RIGHT"];
}

+ (NSInteger)defaultTouchButtonForSlot:(NSString *)slot {
    static NSDictionary<NSString *, NSNumber *> *defaults;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        defaults = @{@"A": @(MKButtonA), @"B": @(MKButtonB),
                     @"X": @(MKButtonX), @"Y": @(MKButtonY),
                     @"L": @(MKButtonL), @"R": @(MKButtonR),
                     @"ZL": @(MKButtonZL), @"ZR": @(MKButtonZR),
                     @"START": @(MKButtonStart),
                     @"SELECT": @(MKButtonSelect),
                     @"UP": @(MKButtonUp), @"DOWN": @(MKButtonDown),
                     @"LEFT": @(MKButtonLeft), @"RIGHT": @(MKButtonRight)};
    });
    NSNumber *value = defaults[slot];
    return value ? value.integerValue : -1;
}

+ (NSInteger)touchButtonForSlot:(NSString *)slot {
    NSDictionary *map = [NSUserDefaults.standardUserDefaults
        dictionaryForKey:MKTouchButtonMapKey];
    NSNumber *value = map[slot];
    if (![value isKindOfClass:NSNumber.class])
        return [self defaultTouchButtonForSlot:slot];
    NSInteger button = value.integerValue;
    if (button < -1 || button >= MKButtonCount)
        return [self defaultTouchButtonForSlot:slot];
    return button;
}

+ (void)setTouchButton:(NSInteger)button forSlot:(NSString *)slot {
    if (![self.touchButtonSlots containsObject:slot]) return;
    if (button < -1 || button >= MKButtonCount) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *map =
        [[defaults dictionaryForKey:MKTouchButtonMapKey] mutableCopy]
            ?: [NSMutableDictionary dictionary];
    if (button == [self defaultTouchButtonForSlot:slot])
        [map removeObjectForKey:slot];
    else
        map[slot] = @(button);
    if (map.count)
        [defaults setObject:map forKey:MKTouchButtonMapKey];
    else
        [defaults removeObjectForKey:MKTouchButtonMapKey];
}

+ (void)resetTouchButtonMap {
    [NSUserDefaults.standardUserDefaults
        removeObjectForKey:MKTouchButtonMapKey];
}

+ (BOOL)hasCustomTouchButtonMap {
    return [NSUserDefaults.standardUserDefaults
               dictionaryForKey:MKTouchButtonMapKey].count > 0;
}

+ (NSArray<NSNumber *> *)assignableButtons {
    return @[@(MKButtonA), @(MKButtonB), @(MKButtonX), @(MKButtonY),
             @(MKButtonUp), @(MKButtonDown), @(MKButtonLeft),
             @(MKButtonRight), @(MKButtonL), @(MKButtonR),
             @(MKButtonZL), @(MKButtonZR), @(MKButtonStart),
             @(MKButtonSelect)];
}

+ (NSString *)nameForButton:(NSInteger)button {
    switch (button) {
    case MKButtonA: return @"A";
    case MKButtonB: return @"B";
    case MKButtonX: return @"X";
    case MKButtonY: return @"Y";
    case MKButtonUp: return @"↑";
    case MKButtonDown: return @"↓";
    case MKButtonLeft: return @"←";
    case MKButtonRight: return @"→";
    case MKButtonL: return @"L";
    case MKButtonR: return @"R";
    case MKButtonZL: return @"ZL";
    case MKButtonZR: return @"ZR";
    case MKButtonStart: return @"START";
    case MKButtonSelect: return @"SELECT";
    default: return NSLocalizedString(@"mapping.none", nil);
    }
}


// MARK: External gamepad remapping

+ (NSArray<NSString *> *)controllerInputs {
    return @[@"A", @"B", @"X", @"Y", @"L", @"R", @"ZL", @"ZR",
             @"dpadUp", @"dpadDown", @"dpadLeft", @"dpadRight",
             @"menu", @"options"];
}

+ (NSInteger)defaultControllerButtonForInput:(NSString *)input {
    static NSDictionary<NSString *, NSNumber *> *defaults;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        defaults = @{@"A": @(MKButtonA), @"B": @(MKButtonB),
                     @"X": @(MKButtonX), @"Y": @(MKButtonY),
                     @"L": @(MKButtonL), @"R": @(MKButtonR),
                     @"ZL": @(MKButtonZL), @"ZR": @(MKButtonZR),
                     @"dpadUp": @(MKButtonUp),
                     @"dpadDown": @(MKButtonDown),
                     @"dpadLeft": @(MKButtonLeft),
                     @"dpadRight": @(MKButtonRight),
                     @"menu": @(MKButtonStart),
                     @"options": @(MKButtonSelect)};
    });
    NSNumber *value = defaults[input];
    return value ? value.integerValue : -1;
}

+ (NSInteger)controllerButtonForInput:(NSString *)input {
    NSDictionary *map = [NSUserDefaults.standardUserDefaults
        dictionaryForKey:MKControllerButtonMapKey];
    NSNumber *value = map[input];
    if (![value isKindOfClass:NSNumber.class])
        return [self defaultControllerButtonForInput:input];
    NSInteger button = value.integerValue;
    if (button < -1 || button >= MKButtonCount)
        return [self defaultControllerButtonForInput:input];
    return button;
}

+ (void)setControllerButton:(NSInteger)button forInput:(NSString *)input {
    if (![self.controllerInputs containsObject:input]) return;
    if (button < -1 || button >= MKButtonCount) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *map =
        [[defaults dictionaryForKey:MKControllerButtonMapKey] mutableCopy]
            ?: [NSMutableDictionary dictionary];
    if (button == [self defaultControllerButtonForInput:input])
        [map removeObjectForKey:input];
    else
        map[input] = @(button);
    if (map.count)
        [defaults setObject:map forKey:MKControllerButtonMapKey];
    else
        [defaults removeObjectForKey:MKControllerButtonMapKey];
}

+ (void)resetControllerButtonMap {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults removeObjectForKey:MKControllerButtonMapKey];
    [defaults removeObjectForKey:MKControllerStickSwapKey];
}

+ (BOOL)hasCustomControllerButtonMap {
    return [NSUserDefaults.standardUserDefaults
               dictionaryForKey:MKControllerButtonMapKey].count > 0 ||
           self.controllerStickSwap;
}

+ (NSString *)controllerInputForButton:(NSInteger)button {
    for (NSString *input in self.controllerInputs)
        if ([self controllerButtonForInput:input] == button) return input;
    return nil;
}

+ (NSString *)nameForControllerInput:(NSString *)input {
    NSDictionary<NSString *, NSString *> *names = @{
        @"dpadUp" : @"↑", @"dpadDown" : @"↓",
        @"dpadLeft" : @"←", @"dpadRight" : @"→",
        @"menu" : NSLocalizedString(@"mapping.input.menu", nil),
        @"options" : NSLocalizedString(@"mapping.input.options", nil)};
    return names[input] ?: input;
}

+ (BOOL)controllerStickSwap {
    return [NSUserDefaults.standardUserDefaults
        boolForKey:MKControllerStickSwapKey];
}

+ (void)setControllerStickSwap:(BOOL)swap {
    [NSUserDefaults.standardUserDefaults setBool:swap
                                          forKey:MKControllerStickSwapKey];
}

+ (MKExternalDisplayMode)externalDisplayMode {
    NSInteger mode = [NSUserDefaults.standardUserDefaults
        integerForKey:MKExternalDisplayModeKey];
    return mode == MKExternalDisplayModeBothScreens
        ? MKExternalDisplayModeBothScreens
        : MKExternalDisplayModeTopScreen;
}

+ (void)setExternalDisplayMode:(MKExternalDisplayMode)mode {
    [NSUserDefaults.standardUserDefaults setInteger:mode
                                             forKey:MKExternalDisplayModeKey];
}

@end
