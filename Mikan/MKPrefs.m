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
    // Each accent is a dynamic color: a bright value in dark mode
    // (high contrast on dark backgrounds and on the black
    // play screen) and a darkened same-hue value in light mode.
    // The bright values alone are only ~2.4-4.5:1 on white (mikan
    // orange 2.43:1), below the 4.5:1 text guideline; every light
    // variant below measures >= 4.5:1 on white and, because the
    // darkening is modest, also >= 4.5:1 on black
    // (dark variants are >= 4.5:1 on the dark grouped background;
    // blue/purple are brightened slightly from the originals).
    // Pressed touch buttons (accent fill, white label) stay legible in
    // either appearance.
    struct { CGFloat lr, lg, lb, dr, dg, db; } accents[] = {
        {0.68, 0.39, 0.07, 0.96, 0.55, 0.10}, // mikan
        {0.09, 0.45, 0.89, 0.20, 0.55, 1.00}, // blue
        {0.15, 0.53, 0.26, 0.20, 0.72, 0.35}, // green
        {0.78, 0.29, 0.45, 0.95, 0.35, 0.55}, // pink
        {0.54, 0.35, 0.89, 0.65, 0.45, 0.95}, // purple
        {0.04, 0.51, 0.51, 0.05, 0.65, 0.65}, // teal
    };
    NSMutableArray<UIColor *> *colors = [NSMutableArray array];
    for (NSUInteger i = 0; i < sizeof(accents) / sizeof(accents[0]); i++) {
        CGFloat lr = accents[i].lr, lg = accents[i].lg, lb = accents[i].lb;
        CGFloat dr = accents[i].dr, dg = accents[i].dg, db = accents[i].db;
        [colors addObject:[UIColor colorWithDynamicProvider:
            ^UIColor *(UITraitCollection *traits) {
                BOOL dark = traits.userInterfaceStyle ==
                            UIUserInterfaceStyleDark;
                return [UIColor colorWithRed:dark ? dr : lr
                                       green:dark ? dg : lg
                                        blue:dark ? db : lb
                                       alpha:1.0];
            }]];
    }
    return colors;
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


// MARK: Per-system input mapping (controller + keyboard)

+ (BOOL)isLibretroSystem:(NSString *)system {
    return ![system isEqualToString:@"3ds"] &&
           ![system isEqualToString:@"wiiu"];
}

+ (NSArray<NSNumber *> *)inputTargetsForSystem:(NSString *)system {
    // Called from input polling paths; cache per system.
    static NSMutableDictionary<NSString *, NSArray<NSNumber *> *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    @synchronized (cache) {
        if (cache[system]) return cache[system];
    }
    NSArray<NSNumber *> *result = [self computeInputTargetsForSystem:system];
    @synchronized (cache) { cache[system] = result; }
    return result;
}

+ (NSArray<NSNumber *> *)computeInputTargetsForSystem:(NSString *)system {
    if ([system isEqualToString:@"3ds"]) return self.assignableButtons;
    if ([system isEqualToString:@"wiiu"])
        // Virtual GamePad bits: A B X Y L R ZL ZR - + L3 R3, d-pad.
        return @[@0, @1, @2, @3, @16, @17, @18, @19,
                 @4, @5, @6, @7, @9, @8, @10, @11];
    // Libretro display order, filtered to the buttons the system's
    // touch layout actually has (no dead rows in the mapping UI).
    NSArray<NSNumber *> *order = @[
        @(MKRetroButtonA), @(MKRetroButtonB), @(MKRetroButtonX),
        @(MKRetroButtonY), @(MKRetroButtonUp), @(MKRetroButtonDown),
        @(MKRetroButtonLeft), @(MKRetroButtonRight), @(MKRetroButtonL),
        @(MKRetroButtonR), @(MKRetroButtonL2), @(MKRetroButtonR2),
        @(MKRetroButtonStart), @(MKRetroButtonSelect),
        @(MKRetroButtonL3), @(MKRetroButtonR3)];
    NSSet<NSNumber *> *have;
    if ([@[@"gb", @"gbc", @"nes"] containsObject:system])
        have = [NSSet setWithArray:@[@(MKRetroButtonA), @(MKRetroButtonB),
            @(MKRetroButtonUp), @(MKRetroButtonDown), @(MKRetroButtonLeft),
            @(MKRetroButtonRight), @(MKRetroButtonStart), @(MKRetroButtonSelect)]];
    else if ([system isEqualToString:@"gba"])
        have = [NSSet setWithArray:@[@(MKRetroButtonA), @(MKRetroButtonB),
            @(MKRetroButtonUp), @(MKRetroButtonDown), @(MKRetroButtonLeft),
            @(MKRetroButtonRight), @(MKRetroButtonL), @(MKRetroButtonR),
            @(MKRetroButtonStart), @(MKRetroButtonSelect)]];
    else if ([@[@"snes", @"nds"] containsObject:system])
        have = [NSSet setWithArray:@[@(MKRetroButtonA), @(MKRetroButtonB),
            @(MKRetroButtonX), @(MKRetroButtonY), @(MKRetroButtonUp),
            @(MKRetroButtonDown), @(MKRetroButtonLeft), @(MKRetroButtonRight),
            @(MKRetroButtonL), @(MKRetroButtonR), @(MKRetroButtonStart),
            @(MKRetroButtonSelect)]];
    else if ([system isEqualToString:@"n64"])
        // X/Y/L2/R2 are the C buttons, L3 is Z (touch layout names).
        have = [NSSet setWithArray:@[@(MKRetroButtonA), @(MKRetroButtonB),
            @(MKRetroButtonX), @(MKRetroButtonY), @(MKRetroButtonUp),
            @(MKRetroButtonDown), @(MKRetroButtonLeft), @(MKRetroButtonRight),
            @(MKRetroButtonL), @(MKRetroButtonR), @(MKRetroButtonL2),
            @(MKRetroButtonR2), @(MKRetroButtonStart), @(MKRetroButtonL3)]];
    else if ([system isEqualToString:@"psp"])
        have = [NSSet setWithArray:@[@(MKRetroButtonA), @(MKRetroButtonB),
            @(MKRetroButtonX), @(MKRetroButtonY), @(MKRetroButtonUp),
            @(MKRetroButtonDown), @(MKRetroButtonLeft), @(MKRetroButtonRight),
            @(MKRetroButtonL), @(MKRetroButtonR), @(MKRetroButtonStart),
            @(MKRetroButtonSelect)]];
    else if ([system isEqualToString:@"gc"])
        // R2 is Z on the GameCube layout.
        have = [NSSet setWithArray:@[@(MKRetroButtonA), @(MKRetroButtonB),
            @(MKRetroButtonX), @(MKRetroButtonY), @(MKRetroButtonUp),
            @(MKRetroButtonDown), @(MKRetroButtonLeft), @(MKRetroButtonRight),
            @(MKRetroButtonL), @(MKRetroButtonR), @(MKRetroButtonR2),
            @(MKRetroButtonStart)]];
    else if ([system isEqualToString:@"ps2"])
        have = [NSSet setWithArray:order]; // full DualShock 2 set
    else // psx, wii: ABXY + shoulders + triggers + start/select
        have = [NSSet setWithArray:@[@(MKRetroButtonA), @(MKRetroButtonB),
            @(MKRetroButtonX), @(MKRetroButtonY), @(MKRetroButtonUp),
            @(MKRetroButtonDown), @(MKRetroButtonLeft), @(MKRetroButtonRight),
            @(MKRetroButtonL), @(MKRetroButtonR), @(MKRetroButtonL2),
            @(MKRetroButtonR2), @(MKRetroButtonStart), @(MKRetroButtonSelect)]];
    NSMutableArray<NSNumber *> *targets = [NSMutableArray array];
    for (NSNumber *target in order)
        if ([have containsObject:target]) [targets addObject:target];
    return targets;
}

+ (NSString *)nameForInputTarget:(NSInteger)target system:(NSString *)system {
    if ([system isEqualToString:@"3ds"]) return [self nameForButton:target];
    if ([system isEqualToString:@"wiiu"]) {
        NSDictionary<NSNumber *, NSString *> *names = @{
            @0: @"A", @1: @"B", @2: @"X", @3: @"Y", @4: @"L", @5: @"R",
            @6: @"ZL", @7: @"ZR", @8: @"−", @9: @"+", @10: @"L3",
            @11: @"R3", @16: @"↑", @17: @"↓", @18: @"←", @19: @"→"};
        return names[@(target)] ?: NSLocalizedString(@"mapping.none", nil);
    }
    BOOL playstation = [@[@"psx", @"ps2", @"psp"] containsObject:system];
    BOOL n64 = [system isEqualToString:@"n64"];
    BOOL wii = [system isEqualToString:@"wii"];
    switch ((MKRetroButton)target) {
    case MKRetroButtonA: return playstation ? @"○" : @"A";
    case MKRetroButtonB: return playstation ? @"×" : @"B";
    case MKRetroButtonX:
        return playstation ? @"△" : n64 ? @"C↑" : wii ? @"2" : @"X";
    case MKRetroButtonY:
        return playstation ? @"□" : n64 ? @"C←" : wii ? @"1" : @"Y";
    case MKRetroButtonUp: return @"↑";
    case MKRetroButtonDown: return @"↓";
    case MKRetroButtonLeft: return @"←";
    case MKRetroButtonRight: return @"→";
    case MKRetroButtonL: return playstation ? @"L1" : @"L";
    case MKRetroButtonR: return playstation ? @"R1" : @"R";
    case MKRetroButtonL2:
        return playstation ? @"L2" : n64 ? @"C↓" : wii ? @"ZL" : @"L2";
    case MKRetroButtonR2:
        return playstation ? @"R2" : n64 ? @"C→"
               : [system isEqualToString:@"gc"] ? @"Z"
               : wii ? @"ZR" : @"R2";
    case MKRetroButtonStart: return wii ? @"+" : @"START";
    case MKRetroButtonSelect: return wii ? @"−" : @"SELECT";
    case MKRetroButtonL3: return n64 ? @"Z" : @"L3";
    case MKRetroButtonR3: return @"R3";
    }
    return NSLocalizedString(@"mapping.none", nil);
}

+ (NSArray<NSString *> *)controllerInputs {
    return @[@"A", @"B", @"X", @"Y", @"L", @"R", @"ZL", @"ZR",
             @"dpadUp", @"dpadDown", @"dpadLeft", @"dpadRight",
             @"menu", @"options", @"L3", @"R3", @"home",
             @"leftStickUp", @"leftStickDown", @"leftStickLeft",
             @"leftStickRight", @"rightStickUp", @"rightStickDown",
             @"rightStickLeft", @"rightStickRight"];
}

+ (NSArray<NSString *> *)physicalInputsForKind:(MKInputKind)kind {
    if (kind == MKInputKindController) return self.controllerInputs;
    // Every HID usage the mapping UI can capture by pressing a key.
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    for (NSInteger hid = 4; hid <= 57; hid++) [keys addObject:@(hid).stringValue];
    for (NSInteger hid = 79; hid <= 82; hid++) [keys addObject:@(hid).stringValue];
    for (NSInteger hid = 224; hid <= 231; hid++) [keys addObject:@(hid).stringValue];
    return keys;
}

/// Default target for a physical input, before the per-system
/// target filter (a default naming a button the system lacks
/// reads as unassigned for that system).
+ (NSInteger)defaultTargetForInput:(NSString *)input
                            system:(NSString *)system
                              kind:(MKInputKind)kind {
    if (kind == MKInputKindKeyboard) {
        // HID usage -> semantic button, resolved per backend below.
        // X/Z/S/A = A/B/X/Y, Q/W = L/R, 1/2 = ZL/ZR (L2/R2),
        // arrows = d-pad, Return = START/+, Space/Shift = SELECT/−.
        NSDictionary<NSString *, NSString *> *semantic = @{
            @"27": @"A", @"29": @"B", @"22": @"X", @"4": @"Y",
            @"20": @"L", @"26": @"R", @"30": @"ZL", @"31": @"ZR",
            @"82": @"Up", @"81": @"Down", @"80": @"Left", @"79": @"Right",
            @"40": @"Start", @"44": @"Select",
            @"225": @"Select", @"229": @"Select"};
        NSString *name = semantic[input];
        if (!name) return -1;
        if ([system isEqualToString:@"n64"] && [name isEqualToString:@"ZL"])
            return MKRetroButtonL3; // Z trigger
        if ([system isEqualToString:@"gc"] && [name isEqualToString:@"ZL"])
            return MKRetroButtonL;
        return [self targetForSemanticName:name system:system];
    }
    if ([system isEqualToString:@"n64"]) {
        // Right stick = C buttons, left trigger = Z, like the
        // original controller's layout.
        NSDictionary<NSString *, NSNumber *> *n64 = @{
            @"rightStickUp": @(MKRetroButtonX),
            @"rightStickDown": @(MKRetroButtonL2),
            @"rightStickLeft": @(MKRetroButtonY),
            @"rightStickRight": @(MKRetroButtonR2),
            @"ZL": @(MKRetroButtonL3), @"ZR": @(-1)};
        if (n64[input]) return n64[input].integerValue;
    }
    if ([system isEqualToString:@"gc"]) {
        // Analog triggers are L/R; the right shoulder is Z.
        NSDictionary<NSString *, NSNumber *> *gc = @{
            @"ZL": @(MKRetroButtonL), @"ZR": @(MKRetroButtonR),
            @"R": @(MKRetroButtonR2)};
        if (gc[input]) return gc[input].integerValue;
    }
    NSDictionary<NSString *, NSString *> *semantic = @{
        @"A": @"A", @"B": @"B", @"X": @"X", @"Y": @"Y",
        @"L": @"L", @"R": @"R", @"ZL": @"ZL", @"ZR": @"ZR",
        @"dpadUp": @"Up", @"dpadDown": @"Down",
        @"dpadLeft": @"Left", @"dpadRight": @"Right",
        @"menu": @"Start", @"options": @"Select",
        @"L3": @"L3", @"R3": @"R3"};
    NSString *name = semantic[input];
    if (!name) return -1; // home, stick directions: unassigned
    return [self targetForSemanticName:name system:system];
}

+ (NSInteger)targetForSemanticName:(NSString *)name system:(NSString *)system {
    if ([system isEqualToString:@"3ds"]) {
        NSDictionary<NSString *, NSNumber *> *map = @{
            @"A": @(MKButtonA), @"B": @(MKButtonB), @"X": @(MKButtonX),
            @"Y": @(MKButtonY), @"Up": @(MKButtonUp), @"Down": @(MKButtonDown),
            @"Left": @(MKButtonLeft), @"Right": @(MKButtonRight),
            @"L": @(MKButtonL), @"R": @(MKButtonR), @"ZL": @(MKButtonZL),
            @"ZR": @(MKButtonZR), @"Start": @(MKButtonStart),
            @"Select": @(MKButtonSelect)};
        NSNumber *value = map[name];
        return value ? value.integerValue : -1;
    }
    if ([system isEqualToString:@"wiiu"]) {
        NSDictionary<NSString *, NSNumber *> *map = @{
            @"A": @0, @"B": @1, @"X": @2, @"Y": @3, @"L": @4, @"R": @5,
            @"ZL": @6, @"ZR": @7, @"Start": @9, @"Select": @8,
            @"L3": @10, @"R3": @11, @"Up": @16, @"Down": @17,
            @"Left": @18, @"Right": @19};
        NSNumber *value = map[name];
        return value ? value.integerValue : -1;
    }
    NSDictionary<NSString *, NSNumber *> *map = @{
        @"A": @(MKRetroButtonA), @"B": @(MKRetroButtonB),
        @"X": @(MKRetroButtonX), @"Y": @(MKRetroButtonY),
        @"Up": @(MKRetroButtonUp), @"Down": @(MKRetroButtonDown),
        @"Left": @(MKRetroButtonLeft), @"Right": @(MKRetroButtonRight),
        @"L": @(MKRetroButtonL), @"R": @(MKRetroButtonR),
        @"ZL": @(MKRetroButtonL2), @"ZR": @(MKRetroButtonR2),
        @"Start": @(MKRetroButtonStart), @"Select": @(MKRetroButtonSelect),
        @"L3": @(MKRetroButtonL3), @"R3": @(MKRetroButtonR3)};
    NSNumber *value = map[name];
    return value ? value.integerValue : -1;
}

+ (NSString *)inputMapKeyForSystem:(NSString *)system kind:(MKInputKind)kind {
    return [NSString stringWithFormat:@"MKInputMap.%@.%@",
        system, kind == MKInputKindKeyboard ? @"keyboard" : @"controller"];
}

/// Stored sparse overrides, with legacy fallbacks (3DS controller
/// map, retro character keyboard map) when nothing new is stored.
static NSMutableDictionary<NSString *, NSDictionary *> *MKInputMapCache;
+ (void)invalidateInputMapCache {
    @synchronized (self) { [MKInputMapCache removeAllObjects]; }
}
+ (NSDictionary<NSString *, NSNumber *> *)storedInputMapForSystem:(NSString *)system
                                                             kind:(MKInputKind)kind {
    // Input polling (Wii U core thread, gamepad events) reads this
    // constantly; cache until a write through this class.
    NSString *cacheKey = [self inputMapKeyForSystem:system kind:kind];
    @synchronized (self) {
        if (!MKInputMapCache) MKInputMapCache = [NSMutableDictionary dictionary];
        if (MKInputMapCache[cacheKey]) return MKInputMapCache[cacheKey];
    }
    NSDictionary *result = [self loadInputMapForSystem:system kind:kind];
    @synchronized (self) { MKInputMapCache[cacheKey] = result; }
    return result;
}
+ (NSDictionary<NSString *, NSNumber *> *)loadInputMapForSystem:(NSString *)system
                                                           kind:(MKInputKind)kind {
    NSDictionary *map = [NSUserDefaults.standardUserDefaults
        dictionaryForKey:[self inputMapKeyForSystem:system kind:kind]];
    if (map) return map;
    if (kind == MKInputKindController && [system isEqualToString:@"3ds"])
        return [NSUserDefaults.standardUserDefaults
            dictionaryForKey:MKControllerButtonMapKey] ?: @{};
    if (kind == MKInputKindKeyboard && [self isLibretroSystem:system]) {
        NSDictionary *legacy = [NSUserDefaults.standardUserDefaults
            dictionaryForKey:@"MKRetroKeyMap"];
        if (!legacy.count) return @{};
        // Character -> HID usage for the keys the old map could hold.
        NSMutableDictionary *converted = [NSMutableDictionary dictionary];
        NSDictionary<NSString *, NSNumber *> *hid = @{
            @"a": @4, @"b": @5, @"c": @6, @"d": @7, @"e": @8, @"f": @9,
            @"g": @10, @"h": @11, @"i": @12, @"j": @13, @"k": @14,
            @"l": @15, @"m": @16, @"n": @17, @"o": @18, @"p": @19,
            @"q": @20, @"r": @21, @"s": @22, @"t": @23, @"u": @24,
            @"v": @25, @"w": @26, @"x": @27, @"y": @28, @"z": @29,
            @"1": @30, @"2": @31, @"3": @32, @"4": @33, @"5": @34,
            @"6": @35, @"7": @36, @"8": @37, @"9": @38, @"0": @39,
            @" ": @44};
        for (NSString *key in legacy) {
            NSNumber *usage = hid[key.lowercaseString];
            if (usage && [legacy[key] isKindOfClass:NSNumber.class])
                converted[usage.stringValue] = legacy[key];
        }
        return converted;
    }
    return @{};
}

+ (NSInteger)targetForInput:(NSString *)input
                     system:(NSString *)system
                       kind:(MKInputKind)kind {
    NSNumber *value = [self storedInputMapForSystem:system kind:kind][input];
    NSInteger target = [value isKindOfClass:NSNumber.class]
        ? value.integerValue
        : [self defaultTargetForInput:input system:system kind:kind];
    if (target < 0) return -1;
    // A stored/default target the system does not have is inert.
    if (![[self inputTargetsForSystem:system] containsObject:@(target)])
        return -1;
    return target;
}

+ (void)setTarget:(NSInteger)target
         forInput:(NSString *)input
           system:(NSString *)system
             kind:(MKInputKind)kind {
    if (![[self physicalInputsForKind:kind] containsObject:input]) return;
    if (target >= 0 &&
        ![[self inputTargetsForSystem:system] containsObject:@(target)])
        return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *key = [self inputMapKeyForSystem:system kind:kind];
    NSMutableDictionary *map =
        [[self storedInputMapForSystem:system kind:kind] mutableCopy];
    if (target == [self defaultTargetForInput:input system:system kind:kind])
        [map removeObjectForKey:input];
    else
        map[input] = @(target);
    if (map.count)
        [defaults setObject:map forKey:key];
    else
        [defaults removeObjectForKey:key];
    [self invalidateInputMapCache];
}

+ (NSString *)inputForTarget:(NSInteger)target
                      system:(NSString *)system
                        kind:(MKInputKind)kind {
    for (NSString *input in [self physicalInputsForKind:kind])
        if ([self targetForInput:input system:system kind:kind] == target)
            return input;
    return nil;
}

+ (NSArray<NSString *> *)inputsForTarget:(NSInteger)target
                                  system:(NSString *)system
                                    kind:(MKInputKind)kind {
    NSMutableArray<NSString *> *inputs = [NSMutableArray array];
    for (NSString *input in [self physicalInputsForKind:kind])
        if ([self targetForInput:input system:system kind:kind] == target)
            [inputs addObject:input];
    return inputs;
}

+ (NSString *)nameForPhysicalInput:(NSString *)input kind:(MKInputKind)kind {
    if (kind == MKInputKindController) return [self nameForControllerInput:input];
    NSDictionary<NSString *, NSString *> *names = @{
        @"40": @"Return", @"41": @"Esc", @"42": @"Delete", @"43": @"Tab",
        @"44": @"Space", @"45": @"-", @"46": @"=", @"47": @"[", @"48": @"]",
        @"49": @"\\", @"51": @";", @"52": @"'", @"53": @"`", @"54": @",",
        @"55": @".", @"56": @"/", @"57": @"Caps Lock",
        @"79": @"→", @"80": @"←", @"81": @"↓", @"82": @"↑",
        @"224": @"⌃ L", @"225": @"⇧ L", @"226": @"⌥ L", @"227": @"⌘ L",
        @"228": @"⌃ R", @"229": @"⇧ R", @"230": @"⌥ R", @"231": @"⌘ R"};
    if (names[input]) return names[input];
    NSInteger hid = input.integerValue;
    if (hid >= 4 && hid <= 29)
        return [NSString stringWithFormat:@"%c", (char)('A' + hid - 4)];
    if (hid >= 30 && hid <= 38)
        return [NSString stringWithFormat:@"%ld", (long)(hid - 29)];
    if (hid == 39) return @"0";
    return input;
}

+ (void)resetInputMapForSystem:(NSString *)system kind:(MKInputKind)kind {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults removeObjectForKey:[self inputMapKeyForSystem:system kind:kind]];
    if (kind == MKInputKindController) {
        // Explicit NO (not removal) so legacy fallbacks cannot
        // resurrect a swap the user just reset away.
        [self setStickSwap:NO forSystem:system];
        [self setSwapAB:NO forSystem:system];
        if ([system isEqualToString:@"3ds"]) {
            [defaults removeObjectForKey:MKControllerButtonMapKey];
            [defaults removeObjectForKey:MKControllerStickSwapKey];
        }
    }
    if (kind == MKInputKindKeyboard && [self isLibretroSystem:system])
        [defaults removeObjectForKey:@"MKRetroKeyMap"];
    [self invalidateInputMapCache];
}

+ (NSArray<NSNumber *> *)touchSlotsForSystem:(NSString *)system {
    // Wii U touch layout has no L3/R3 buttons; every libretro
    // target has a touch control in its per-system layout.
    NSMutableArray<NSNumber *> *slots =
        [[self inputTargetsForSystem:system] mutableCopy];
    if ([system isEqualToString:@"wiiu"]) {
        [slots removeObject:@10];
        [slots removeObject:@11];
    }
    return slots;
}

+ (NSInteger)touchTargetForSlot:(NSInteger)slot system:(NSString *)system {
    NSDictionary *map = [NSUserDefaults.standardUserDefaults
        dictionaryForKey:[NSString stringWithFormat:
            @"MKInputMap.%@.touch", system]];
    NSNumber *value = map[@(slot).stringValue];
    if (![value isKindOfClass:NSNumber.class]) return slot;
    NSInteger target = value.integerValue;
    if (target < 0) return -1;
    return [[self inputTargetsForSystem:system] containsObject:@(target)]
        ? target : slot;
}

+ (void)setTouchTarget:(NSInteger)target
               forSlot:(NSInteger)slot
                system:(NSString *)system {
    if (![[self inputTargetsForSystem:system] containsObject:@(slot)])
        return;
    if (target >= 0 &&
        ![[self inputTargetsForSystem:system] containsObject:@(target)])
        return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *key = [NSString stringWithFormat:@"MKInputMap.%@.touch", system];
    NSMutableDictionary *map =
        [[defaults dictionaryForKey:key] mutableCopy]
            ?: [NSMutableDictionary dictionary];
    if (target == slot)
        [map removeObjectForKey:@(slot).stringValue];
    else
        map[@(slot).stringValue] = @(target);
    if (map.count) [defaults setObject:map forKey:key];
    else [defaults removeObjectForKey:key];
}

+ (void)resetTouchMapForSystem:(NSString *)system {
    [NSUserDefaults.standardUserDefaults removeObjectForKey:
        [NSString stringWithFormat:@"MKInputMap.%@.touch", system]];
}

+ (BOOL)hasCustomInputMapForSystem:(NSString *)system kind:(MKInputKind)kind {
    return [self storedInputMapForSystem:system kind:kind].count > 0 ||
           (kind == MKInputKindController && [self stickSwapForSystem:system]);
}

+ (BOOL)stickSwapForSystem:(NSString *)system {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *key = [NSString stringWithFormat:@"MKInputStickSwap.%@", system];
    if ([defaults objectForKey:key]) return [defaults boolForKey:key];
    if ([system isEqualToString:@"3ds"])
        return [defaults boolForKey:MKControllerStickSwapKey];
    return NO;
}

+ (void)setStickSwap:(BOOL)swap forSystem:(NSString *)system {
    [NSUserDefaults.standardUserDefaults setBool:swap
        forKey:[NSString stringWithFormat:@"MKInputStickSwap.%@", system]];
}

+ (BOOL)systemHasAnalogSticks:(NSString *)system {
    return [@[@"3ds", @"n64", @"gc", @"wii", @"psx", @"psp", @"ps2",
              @"wiiu"] containsObject:system];
}

+ (BOOL)systemSupportsSwapAB:(NSString *)system {
    return ![@[@"psx", @"ps2", @"psp"] containsObject:system];
}

+ (BOOL)swapABForSystem:(NSString *)system {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *key = [NSString stringWithFormat:@"MKInputSwapAB.%@", system];
    if ([defaults objectForKey:key]) return [defaults boolForKey:key];
    if ([self isLibretroSystem:system])
        return [defaults boolForKey:@"MKRetroSwapAB"]; // legacy global
    return NO;
}

+ (void)setSwapAB:(BOOL)swap forSystem:(NSString *)system {
    [NSUserDefaults.standardUserDefaults setBool:swap
        forKey:[NSString stringWithFormat:@"MKInputSwapAB.%@", system]];
}

+ (NSInteger)swappedTarget:(NSInteger)target system:(NSString *)system {
    if (target < 0 || ![self systemSupportsSwapAB:system] ||
        ![self swapABForSystem:system]) return target;
    NSInteger a = [self targetForSemanticName:@"A" system:system];
    NSInteger b = [self targetForSemanticName:@"B" system:system];
    if (target == a) return b;
    if (target == b) return a;
    // X/Y only where those are face-button labels (not C buttons,
    // Wii 1/2, or PlayStation shapes).
    if ([@[@"3ds", @"snes", @"nds", @"gc", @"wiiu"] containsObject:system]) {
        NSInteger x = [self targetForSemanticName:@"X" system:system];
        NSInteger y = [self targetForSemanticName:@"Y" system:system];
        if (target == x) return y;
        if (target == y) return x;
    }
    return target;
}

// MARK: 3DS wrappers (legacy API)

+ (NSInteger)controllerButtonForInput:(NSString *)input {
    return [self targetForInput:input system:@"3ds" kind:MKInputKindController];
}

+ (void)setControllerButton:(NSInteger)button forInput:(NSString *)input {
    [self setTarget:button forInput:input system:@"3ds"
               kind:MKInputKindController];
}

+ (void)resetControllerButtonMap {
    [self resetInputMapForSystem:@"3ds" kind:MKInputKindController];
}

+ (BOOL)hasCustomControllerButtonMap {
    return [self hasCustomInputMapForSystem:@"3ds" kind:MKInputKindController];
}

+ (NSString *)controllerInputForButton:(NSInteger)button {
    return [self inputForTarget:button system:@"3ds" kind:MKInputKindController];
}

+ (NSString *)nameForControllerInput:(NSString *)input {
    NSDictionary<NSString *, NSString *> *names = @{
        @"dpadUp" : @"↑", @"dpadDown" : @"↓",
        @"dpadLeft" : @"←", @"dpadRight" : @"→",
        @"menu" : NSLocalizedString(@"mapping.input.menu", nil),
        @"options" : NSLocalizedString(@"mapping.input.options", nil),
        @"home" : NSLocalizedString(@"mapping.input.home", nil),
        @"leftStickUp" : NSLocalizedString(@"mapping.input.leftStickUp", nil),
        @"leftStickDown" : NSLocalizedString(@"mapping.input.leftStickDown", nil),
        @"leftStickLeft" : NSLocalizedString(@"mapping.input.leftStickLeft", nil),
        @"leftStickRight" : NSLocalizedString(@"mapping.input.leftStickRight", nil),
        @"rightStickUp" : NSLocalizedString(@"mapping.input.rightStickUp", nil),
        @"rightStickDown" : NSLocalizedString(@"mapping.input.rightStickDown", nil),
        @"rightStickLeft" : NSLocalizedString(@"mapping.input.rightStickLeft", nil),
        @"rightStickRight" : NSLocalizedString(@"mapping.input.rightStickRight", nil)};
    return names[input] ?: input;
}

+ (BOOL)controllerStickSwap {
    return [self stickSwapForSystem:@"3ds"];
}

+ (void)setControllerStickSwap:(BOOL)swap {
    [self setStickSwap:swap forSystem:@"3ds"];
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
