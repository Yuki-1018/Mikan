#import "MKSkin.h"
#import "MKSaveArchive.h"
#import "MKLibretro.h"
#import <CoreGraphics/CoreGraphics.h>

// Button indices in MKSkinCore.h must match MKRetroButton.
_Static_assert(MK_SKIN_BTN_B == MKRetroButtonB && MK_SKIN_BTN_A == MKRetroButtonA &&
               MK_SKIN_BTN_R3 == MKRetroButtonR3,
               "MKSkinCore button indices must match MKRetroButton");

static NSError *MKSkinError(NSString *key, NSString *detail) {
    NSString *message = NSLocalizedString(key, nil);
    if (detail) message = [NSString stringWithFormat:message, detail];
    return [NSError errorWithDomain:@"MKSkinError" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

@implementation MKSkinBind
+ (instancetype)bindWithInput:(MKSkinInput)input {
    MKSkinBind *bind = [MKSkinBind new];
    bind->_input = input;
    return bind;
}
@end

@implementation MKSkinItem
- (instancetype)init {
    if (self = [super init]) {
        _reach = UIEdgeInsetsMake(1, 1, 1, 1);
        _rangeMod = 1;
        _alphaMod = 1;
        _saturatePct = 1;
        _binds = @[];
        _directionBinds = @{};
    }
    return self;
}
- (CGRect)hitFrame {
    CGRect frame = self.frame;
    frame.origin.x -= self.extendedEdges.left;
    frame.origin.y -= self.extendedEdges.top;
    frame.size.width += self.extendedEdges.left + self.extendedEdges.right;
    frame.size.height += self.extendedEdges.top + self.extendedEdges.bottom;
    // RetroArch reach multiplies each side's range from the center.
    CGPoint center = CGPointMake(CGRectGetMidX(self.frame),
                                 CGRectGetMidY(self.frame));
    CGFloat left = (center.x - CGRectGetMinX(frame)) * self.reach.left;
    CGFloat right = (CGRectGetMaxX(frame) - center.x) * self.reach.right;
    CGFloat top = (center.y - CGRectGetMinY(frame)) * self.reach.top;
    CGFloat bottom = (CGRectGetMaxY(frame) - center.y) * self.reach.bottom;
    return CGRectMake(center.x - left, center.y - top,
                      left + right, top + bottom);
}
- (BOOL)hitTestPoint:(CGPoint)point {
    CGRect hit = self.hitFrame;
    if (CGRectIsEmpty(hit)) return NO;
    return mk_skin_hit_test(point.x, point.y,
                            CGRectGetMidX(self.frame),
                            CGRectGetMidY(self.frame),
                            self.frame.size.width / 2 + (point.x < CGRectGetMidX(self.frame)
                                ? self.extendedEdges.left : self.extendedEdges.right),
                            self.frame.size.height / 2 + (point.y < CGRectGetMidY(self.frame)
                                ? self.extendedEdges.top : self.extendedEdges.bottom),
                            self.radial,
                            self.reach.left, self.reach.right,
                            self.reach.top, self.reach.bottom);
}
@end

@implementation MKSkinScreen
@end

@implementation MKSkinRepresentation
- (instancetype)init {
    if (self = [super init]) {
        _assets = @{};
        _items = @[];
        _screens = @[];
        _placement = CGRectNull;
    }
    return self;
}
@end

@implementation MKSkin
- (NSUInteger)unsupportedInputCount {
    if (!self.representations.count) return self.storedUnsupportedInputCount;
    NSUInteger total = 0;
    for (MKSkinRepresentation *rep in self.representations)
        for (MKSkinItem *item in rep.items)
            total += item.unsupportedCount;
    return total;
}

- (MKSkinRepresentation *)representationForViewSize:(CGSize)size
                                              isPad:(BOOL)isPad
                                         splitView:(BOOL)splitView
                                          pageIndex:(NSInteger)pageIndex {
    if (self.format == MKSkinFormatRetroArch) {
        if (pageIndex >= 0 && pageIndex < (NSInteger)self.representations.count)
            return self.representations[(NSUInteger)pageIndex];
        return self.representations.firstObject;
    }
    BOOL portrait = size.height >= size.width;
    NSString *device = isPad ? @"ipad" : @"iphone";
    NSString *otherDevice = isPad ? @"iphone" : @"ipad";
    NSString *orientation = portrait ? @"portrait" : @"landscape";
    NSString *otherOrientation = portrait ? @"landscape" : @"portrait";
    double viewAspect = size.height > 0 ? size.width / size.height : 1;
    // Device first, then orientation; within those, the display type
    // whose mapping aspect is closest to the window (edgeToEdge vs
    // standard, splitView vs standard) wins. This keeps a portrait
    // skin in portrait even on a device type it wasn't drawn for.
    for (NSString *dev in @[device, otherDevice]) {
        for (NSString *orient in @[orientation, otherOrientation]) {
            MKSkinRepresentation *best = nil;
            double bestScore = 1e100;
            for (MKSkinRepresentation *rep in self.representations) {
                NSArray<NSString *> *parts =
                    [rep.key componentsSeparatedByString:@"/"];
                if (parts.count != 3 ||
                    ![parts[0] isEqualToString:dev] ||
                    ![parts[2] isEqualToString:orient])
                    continue;
                double aspect = rep.mappingSize.height > 0
                    ? rep.mappingSize.width / rep.mappingSize.height : 1;
                double score = fabs(log(aspect / viewAspect));
                // Prefer the display type meant for this window shape
                // when aspects are otherwise close.
                BOOL wantsSplit = isPad && splitView;
                BOOL isSplit = [parts[1] isEqualToString:@"splitView"];
                if (isPad && wantsSplit != isSplit) score += 0.25;
                if (score < bestScore) { bestScore = score; best = rep; }
            }
            if (best) return best;
        }
    }
    return self.representations.firstObject;
}

- (UIImage *)imageForAssetName:(NSString *)assetName
                     targetSize:(CGSize)targetSize {
    if (!assetName.length || !self.directoryURL) return nil;
    NSURL *url = [self.directoryURL URLByAppendingPathComponent:assetName];
    // Asset names come from the skin file; never escape the skin dir.
    NSString *dir = self.directoryURL.standardizedURL.path;
    if (![url.standardizedURL.path hasPrefix:[dir stringByAppendingString:@"/"]])
        return nil;
    if ([assetName.pathExtension.lowercaseString isEqualToString:@"pdf"]) {
        CGPDFDocumentRef doc = CGPDFDocumentCreateWithURL((__bridge CFURLRef)url);
        if (!doc) return nil;
        CGPDFPageRef page = CGPDFDocumentGetPage(doc, 1);
        if (!page) { CGPDFDocumentRelease(doc); return nil; }
        CGRect media = CGPDFPageGetBoxRect(page, kCGPDFMediaBox);
        CGSize size = targetSize;
        if (size.width < 1 || size.height < 1) size = media.size;
        // Cap the raster so a huge window cannot allocate unboundedly.
        CGFloat scale = MIN(UIScreen.mainScreen.scale,
                            4096.0 / MAX(size.width, size.height));
        UIGraphicsImageRendererFormat *format =
            [UIGraphicsImageRendererFormat defaultFormat];
        format.scale = MAX(1.0, scale);
        format.opaque = NO;
        UIGraphicsImageRenderer *renderer =
            [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
        UIImage *image = [renderer imageWithActions:
            ^(UIGraphicsImageRendererContext *context) {
            CGContextRef ctx = context.CGContext;
            CGContextTranslateCTM(ctx, 0, size.height);
            CGContextScaleCTM(ctx, size.width / media.size.width,
                              -size.height / media.size.height);
            CGContextTranslateCTM(ctx, -media.origin.x, -media.origin.y);
            CGContextDrawPDFPage(ctx, page);
        }];
        CGPDFDocumentRelease(doc);
        return image;
    }
    return [UIImage imageWithContentsOfFile:url.path];
}

- (UIImage *)backgroundImageForRepresentation:(MKSkinRepresentation *)representation
                                   pixelWidth:(CGFloat)pixelWidth {
    NSDictionary<NSString *, NSString *> *assets = representation.assets;
    NSString *name = assets[@"resizable"];
    if (!name) {
        // small/medium/large PNG variants by needed pixel width.
        NSArray<NSString *> *order = pixelWidth <= 900
            ? @[@"small", @"medium", @"large"]
            : pixelWidth <= 1500 ? @[@"medium", @"large", @"small"]
                                 : @[@"large", @"medium", @"small"];
        for (NSString *variant in order)
            if (assets[variant]) { name = assets[variant]; break; }
    }
    if (!name) name = assets.allValues.firstObject;
    if (!name) return nil;
    return [self imageForAssetName:name
                        targetSize:representation.mappingSize];
}
@end

#pragma mark - Parsing helpers

static BOOL MKIsDict(id v) { return [v isKindOfClass:NSDictionary.class]; }
static BOOL MKIsArray(id v) { return [v isKindOfClass:NSArray.class]; }
static BOOL MKIsString(id v) { return [v isKindOfClass:NSString.class]; }
static double MKNumber(id v, double fallback) {
    return [v isKindOfClass:NSNumber.class] ? [v doubleValue] : fallback;
}
static BOOL MKParseRect(id v, CGRect *out) {
    if (!MKIsDict(v)) return NO;
    double x = MKNumber(v[@"x"], NAN), y = MKNumber(v[@"y"], NAN);
    double w = MKNumber(v[@"width"], NAN), h = MKNumber(v[@"height"], NAN);
    if (!isfinite(x) || !isfinite(y) || !(w > 0) || !(h > 0) ||
        w > 20000 || h > 20000)
        return NO;
    *out = CGRectMake(x, y, w, h);
    return YES;
}
static UIEdgeInsets MKParseEdges(id v, UIEdgeInsets fallback) {
    if (!MKIsDict(v)) return fallback;
    UIEdgeInsets edges = fallback;
    if (v[@"top"]) edges.top = MAX(0, MKNumber(v[@"top"], edges.top));
    if (v[@"bottom"]) edges.bottom = MAX(0, MKNumber(v[@"bottom"], edges.bottom));
    if (v[@"left"]) edges.left = MAX(0, MKNumber(v[@"left"], edges.left));
    if (v[@"right"]) edges.right = MAX(0, MKNumber(v[@"right"], edges.right));
    return edges;
}

/// Case-insensitive asset lookup: skins authored on case-insensitive
/// filesystems often disagree with the zip entry's exact case.
static NSString *MKResolveAsset(NSString *name,
                                NSDictionary<NSString *, NSData *> *files) {
    if (!name.length) return nil;
    if (files[name]) return name;
    NSString *lower = name.lowercaseString;
    for (NSString *path in files)
        if ([path.lowercaseString isEqualToString:lower]) return path;
    // Assets are usually flat; tolerate a wrapper folder difference.
    NSString *base = name.lastPathComponent.lowercaseString;
    NSString *match = nil;
    for (NSString *path in files) {
        if ([path.lastPathComponent.lowercaseString isEqualToString:base]) {
            if (match) return nil; // ambiguous
            match = path;
        }
    }
    return match;
}

static NSArray<MKSkinBind *> *MKResolveDeltaBinds(NSArray<NSString *> *names,
                                                  NSString *system,
                                                  NSUInteger *unsupported) {
    NSMutableArray<MKSkinBind *> *binds = [NSMutableArray array];
    for (NSString *name in names) {
        MKSkinInput input = mk_skin_delta_input(name.UTF8String,
                                                system.UTF8String);
        if (input.kind == MK_SKIN_INPUT_UNSUPPORTED) (*unsupported)++;
        else [binds addObject:[MKSkinBind bindWithInput:input]];
    }
    return binds;
}

#pragma mark - Delta / Manic parsing

static MKSkin *MKParseDeltaSkin(NSDictionary *info,
                                NSDictionary<NSString *, NSData *> *files,
                                BOOL manic, NSError **error) {
    NSString *identifier = MKIsString(info[@"identifier"]) ? info[@"identifier"] : nil;
    NSString *gameType = MKIsString(info[@"gameTypeIdentifier"])
        ? info[@"gameTypeIdentifier"] : nil;
    if (!identifier.length) {
        if (error) *error = MKSkinError(@"skins.error.missingInfo", @"identifier");
        return nil;
    }
    if (!gameType.length) {
        if (error) *error = MKSkinError(@"skins.error.missingInfo",
                                        @"gameTypeIdentifier");
        return nil;
    }
    const char *systems[2] = {NULL, NULL};
    int count = mk_skin_game_type_systems(gameType.UTF8String, systems, 2);
    if (count == 0) {
        if (error) *error = MKSkinError(@"skins.error.unknownGameType", gameType);
        return nil;
    }
    if (count < 0) {
        if (error) *error = MKSkinError(@"skins.error.unsupportedSystem", gameType);
        return nil;
    }
    NSMutableArray<NSString *> *systemIDs = [NSMutableArray array];
    for (int i = 0; i < count; i++)
        [systemIDs addObject:@(systems[i])];
    NSString *system = systemIDs.firstObject;

    NSDictionary *representations = MKIsDict(info[@"representations"])
        ? info[@"representations"] : nil;
    if (!representations.count) {
        if (error) *error = MKSkinError(@"skins.error.noRepresentations", nil);
        return nil;
    }

    NSMutableArray<MKSkinRepresentation *> *parsed = [NSMutableArray array];
    for (NSString *device in @[@"iphone", @"ipad"]) {
        NSDictionary *deviceDict = MKIsDict(representations[device])
            ? representations[device] : nil;
        if (!deviceDict) continue;
        // Display-type level; tolerate skins that put orientations
        // directly under the device (treated as "standard").
        NSMutableDictionary<NSString *, NSDictionary *> *displayTypes =
            [NSMutableDictionary dictionary];
        for (NSString *key in deviceDict)
            if (MKIsDict(deviceDict[key]) &&
                ![key isEqualToString:@"portrait"] &&
                ![key isEqualToString:@"landscape"])
                displayTypes[key] = deviceDict[key];
        if (!displayTypes.count &&
            (deviceDict[@"portrait"] || deviceDict[@"landscape"]))
            displayTypes[@"standard"] = deviceDict;

        for (NSString *display in displayTypes) {
            NSDictionary *displayDict = displayTypes[display];
            for (NSString *orientation in @[@"portrait", @"landscape"]) {
                NSDictionary *repDict = MKIsDict(displayDict[orientation])
                    ? displayDict[orientation] : nil;
                if (!repDict) continue;
                MKSkinRepresentation *rep = [MKSkinRepresentation new];
                rep.key = [NSString stringWithFormat:@"%@/%@/%@",
                           device, display, orientation];
                rep.translucent = [repDict[@"translucent"] boolValue];

                // Mapping size, with the documented defaults.
                CGSize mapping = CGSizeZero;
                if (MKIsDict(repDict[@"mappingSize"])) {
                    mapping = CGSizeMake(
                        MKNumber(repDict[@"mappingSize"][@"width"], 0),
                        MKNumber(repDict[@"mappingSize"][@"height"], 0));
                }
                if (!(mapping.width > 0) || !(mapping.height > 0) ||
                    mapping.width > 20000 || mapping.height > 20000) {
                    BOOL pad = [device isEqualToString:@"ipad"];
                    BOOL edge = [display isEqualToString:@"edgeToEdge"];
                    mapping = pad ? CGSizeMake(768, 1024)
                        : edge ? CGSizeMake(414, 896) : CGSizeMake(414, 736);
                    if ([orientation isEqualToString:@"landscape"])
                        mapping = CGSizeMake(mapping.height, mapping.width);
                }
                rep.mappingSize = mapping;
                UIEdgeInsets defaultEdges =
                    MKParseEdges(repDict[@"extendedEdges"], UIEdgeInsetsZero);

                // Background assets.
                NSMutableDictionary<NSString *, NSString *> *assets =
                    [NSMutableDictionary dictionary];
                if (MKIsDict(repDict[@"assets"])) {
                    for (NSString *variant in repDict[@"assets"]) {
                        id value = repDict[@"assets"][variant];
                        if (!MKIsString(value)) continue;
                        NSString *resolved = MKResolveAsset(value, files);
                        if (!resolved) {
                            if (error) *error = MKSkinError(
                                @"skins.error.missingAsset", value);
                            return nil;
                        }
                        assets[variant] = resolved;
                    }
                }
                rep.assets = assets;

                // Items.
                NSMutableArray<MKSkinItem *> *items = [NSMutableArray array];
                NSArray *itemDicts = MKIsArray(repDict[@"items"])
                    ? repDict[@"items"] : @[];
                for (id itemValue in itemDicts) {
                    if (!MKIsDict(itemValue)) continue;
                    NSDictionary *itemDict = itemValue;
                    MKSkinItem *item = [MKSkinItem new];
                    CGRect frame;
                    if (!MKParseRect(itemDict[@"frame"], &frame)) {
                        if (error) *error =
                            MKSkinError(@"skins.error.invalidItem", rep.key);
                        return nil;
                    }
                    item.frame = frame;
                    item.extendedEdges =
                        MKParseEdges(itemDict[@"extendedEdges"], defaultEdges);

                    // Per-item art (Manic press animations).
                    id asset = itemDict[@"asset"];
                    NSString *normal = nil, *selected = nil;
                    if (MKIsString(asset)) normal = asset;
                    else if (MKIsDict(asset)) {
                        normal = MKIsString(asset[@"normal"])
                            ? asset[@"normal"] : nil;
                        selected = MKIsString(asset[@"selected"])
                            ? asset[@"selected"] : nil;
                    }
                    if (normal) {
                        item.assetName = MKResolveAsset(normal, files);
                        if (!item.assetName) {
                            if (error) *error = MKSkinError(
                                @"skins.error.missingAsset", normal);
                            return nil;
                        }
                    }
                    if (selected)
                        item.selectedAssetName =
                            MKResolveAsset(selected, files);

                    // Thumbstick knob art.
                    BOOL hasThumbstick = NO;
                    if (MKIsDict(itemDict[@"thumbstick"])) {
                        NSDictionary *stick = itemDict[@"thumbstick"];
                        hasThumbstick = YES;
                        item.movable = YES;
                        item.thumbstickSize = CGSizeMake(
                            MKNumber(stick[@"width"], frame.size.width),
                            MKNumber(stick[@"height"], frame.size.height));
                        if (MKIsString(stick[@"name"])) {
                            item.thumbstickAssetName =
                                MKResolveAsset(stick[@"name"], files);
                            if (!item.thumbstickAssetName) {
                                if (error) *error = MKSkinError(
                                    @"skins.error.missingAsset",
                                    stick[@"name"]);
                                return nil;
                            }
                        }
                    }

                    id inputs = itemDict[@"inputs"];
                    NSUInteger unsupported = 0;
                    if (MKIsDict(inputs) && inputs[@"x"] && inputs[@"y"]) {
                        // DS touchscreen: {"x": "touchScreenX", ...}
                        item.kind = MKSkinItemKindTouchscreen;
                    } else if (MKIsDict(inputs)) {
                        // D-pad or thumbstick direction dictionary.
                        NSMutableDictionary *directions =
                            [NSMutableDictionary dictionary];
                        BOOL analog = hasThumbstick;
                        NSInteger stickSide = 0;
                        for (NSString *dir in @[@"up", @"down",
                                                @"left", @"right"]) {
                            id value = inputs[dir];
                            if (!MKIsString(value)) continue;
                            MKSkinInput input = mk_skin_delta_input(
                                ((NSString *)value).UTF8String,
                                system.UTF8String);
                            if (input.kind == MK_SKIN_INPUT_ANALOG_DIR) {
                                analog = YES;
                                stickSide = input.stick;
                            }
                            directions[dir] = MKResolveDeltaBinds(
                                @[value], system, &unsupported);
                        }
                        if (!directions.count) {
                            item.kind = MKSkinItemKindDecoration;
                            unsupported++;
                        } else if (analog) {
                            item.kind = MKSkinItemKindAnalog;
                            item.stick = stickSide;
                            item.movable = YES;
                            // Direction binds still apply if the skin
                            // mapped buttons onto a thumbstick.
                            item.directionBinds = directions;
                        } else {
                            item.kind = MKSkinItemKindDPad;
                            item.directionBinds = directions;
                        }
                    } else {
                        NSArray<NSString *> *names = @[];
                        if (MKIsArray(inputs)) {
                            NSMutableArray *strings = [NSMutableArray array];
                            for (id v in inputs)
                                if (MKIsString(v)) [strings addObject:v];
                            names = strings;
                        } else if (MKIsString(inputs)) {
                            names = @[inputs];
                        }
                        item.binds = MKResolveDeltaBinds(names, system,
                                                         &unsupported);
                        item.kind = item.binds.count
                            ? MKSkinItemKindButtons
                            : MKSkinItemKindDecoration;
                        if (!names.count) unsupported++;
                    }
                    item.unsupportedCount = unsupported;
                    [items addObject:item];
                }
                if (!items.count) continue; // empty representation: skip
                rep.items = items;

                // Screens.
                NSMutableArray<MKSkinScreen *> *screens =
                    [NSMutableArray array];
                if (MKIsArray(repDict[@"screens"])) {
                    for (id screenValue in repDict[@"screens"]) {
                        if (!MKIsDict(screenValue)) continue;
                        MKSkinScreen *screen = [MKSkinScreen new];
                        CGRect output;
                        if (!MKParseRect(screenValue[@"outputFrame"],
                                         &output))
                            continue;
                        screen.outputFrame = output;
                        CGRect input;
                        screen.inputFrame =
                            MKParseRect(screenValue[@"inputFrame"], &input)
                                ? input : CGRectNull;
                        // CoreImage "filters" are not applied; the
                        // screen is still placed (see docs/SKINS.md).
                        [screens addObject:screen];
                    }
                }
                if (!screens.count) {
                    CGRect legacy;
                    if (MKParseRect(repDict[@"gameScreenFrame"], &legacy)) {
                        MKSkinScreen *screen = [MKSkinScreen new];
                        screen.inputFrame = CGRectNull;
                        screen.outputFrame = legacy;
                        [screens addObject:screen];
                    }
                }
                rep.screens = screens;
                [parsed addObject:rep];
            }
        }
    }
    if (!parsed.count) {
        if (error) *error = MKSkinError(@"skins.error.noRepresentations", nil);
        return nil;
    }
    BOOL anyUsable = NO;
    for (MKSkinRepresentation *rep in parsed)
        for (MKSkinItem *item in rep.items)
            if (item.kind != MKSkinItemKindDecoration) anyUsable = YES;
    if (!anyUsable) {
        if (error) *error = MKSkinError(@"skins.error.noUsableButtons", nil);
        return nil;
    }

    MKSkin *skin = [MKSkin new];
    skin.name = MKIsString(info[@"name"]) && [info[@"name"] length]
        ? info[@"name"] : identifier;
    skin.identifier = identifier;
    skin.format = manic ? MKSkinFormatManic : MKSkinFormatDelta;
    skin.systemIdentifiers = systemIDs;
    skin.representations = parsed;
    skin.debug = [info[@"debug"] boolValue];
    return skin;
}

#pragma mark - RetroArch overlay parsing

static NSDictionary<NSString *, NSString *> *MKParseOverlayConfig(NSString *text) {
    NSMutableDictionary<NSString *, NSString *> *config =
        [NSMutableDictionary dictionary];
    for (NSString *rawLine in
         [text componentsSeparatedByCharactersInSet:
              NSCharacterSet.newlineCharacterSet]) {
        // Strip comments outside quotes.
        NSMutableString *line = [NSMutableString string];
        BOOL inQuotes = NO;
        for (NSUInteger i = 0; i < rawLine.length; i++) {
            unichar c = [rawLine characterAtIndex:i];
            if (c == '"') inQuotes = !inQuotes;
            if (c == '#' && !inQuotes) break;
            [line appendFormat:@"%C", c];
        }
        NSRange eq = [line rangeOfString:@"="];
        if (eq.location == NSNotFound) continue;
        NSString *key = [[line substringToIndex:eq.location]
            stringByTrimmingCharactersInSet:
                NSCharacterSet.whitespaceCharacterSet];
        NSString *value = [[line substringFromIndex:eq.location + 1]
            stringByTrimmingCharactersInSet:
                NSCharacterSet.whitespaceCharacterSet];
        if (value.length >= 2 && [value hasPrefix:@"\""] &&
            [value hasSuffix:@"\""])
            value = [value substringWithRange:
                         NSMakeRange(1, value.length - 2)];
        if (key.length) config[key] = value;
    }
    return config;
}

static BOOL MKConfigBool(NSDictionary *config, NSString *key, BOOL fallback) {
    NSString *value = config[key];
    if (!value) return fallback;
    return [value isEqualToString:@"true"] || [value isEqualToString:@"1"];
}
static double MKConfigDouble(NSDictionary *config, NSString *key,
                             double fallback) {
    NSString *value = config[key];
    return value ? value.doubleValue : fallback;
}

static NSArray<MKSkinBind *> *MKResolveRetroArchBinds(NSString *bindString,
                                                      NSUInteger *unsupported) {
    NSMutableArray<MKSkinBind *> *binds = [NSMutableArray array];
    for (NSString *name in [bindString componentsSeparatedByString:@"|"]) {
        NSString *trimmed = [name stringByTrimmingCharactersInSet:
                                 NSCharacterSet.whitespaceCharacterSet];
        if (!trimmed.length) continue;
        MKSkinInput input = mk_skin_retroarch_bind(trimmed.UTF8String);
        if (input.kind == MK_SKIN_INPUT_UNSUPPORTED) (*unsupported)++;
        else if (input.kind != MK_SKIN_INPUT_DECORATION)
            [binds addObject:[MKSkinBind bindWithInput:input]];
    }
    return binds;
}

static MKSkin *MKParseRetroArchSkin(NSString *cfgText, NSString *cfgName,
                                    NSDictionary<NSString *, NSData *> *files,
                                    BOOL strictAssets,
                                    NSString *preferredSystem,
                                    NSError **error) {
    if (!preferredSystem.length) {
        if (error) *error = MKSkinError(@"skins.error.needsSystem", nil);
        return nil;
    }
    NSDictionary<NSString *, NSString *> *config =
        MKParseOverlayConfig(cfgText);
    NSInteger pageCount = config[@"overlays"]
        ? config[@"overlays"].integerValue : 1;
    if (pageCount < 1 || pageCount > 16) {
        if (error) *error = MKSkinError(@"skins.error.invalidOverlay", cfgName);
        return nil;
    }
    NSMutableArray<MKSkinRepresentation *> *pages = [NSMutableArray array];
    for (NSInteger page = 0; page < pageCount; page++) {
        NSString *prefix = [NSString stringWithFormat:@"overlay%ld",
                            (long)page];
        MKSkinRepresentation *rep = [MKSkinRepresentation new];
        rep.key = [NSString stringWithFormat:@"page%ld", (long)page];
        rep.name = config[[prefix stringByAppendingString:@"_name"]];
        rep.fullScreen = MKConfigBool(
            config, [prefix stringByAppendingString:@"_full_screen"], NO);
        rep.aspectRatio = MKConfigDouble(
            config, [prefix stringByAppendingString:@"_aspect_ratio"], 0);
        BOOL pageNormalized = MKConfigBool(
            config, [prefix stringByAppendingString:@"_normalized"], NO);
        double pageRangeMod = MKConfigDouble(
            config, [prefix stringByAppendingString:@"_range_mod"], 1);
        double pageAlphaMod = MKConfigDouble(
            config, [prefix stringByAppendingString:@"_alpha_mod"], 1);

        NSString *rectValue = config[[prefix stringByAppendingString:@"_rect"]];
        if (rectValue) {
            NSArray<NSString *> *parts =
                [rectValue componentsSeparatedByString:@","];
            if (parts.count == 4) {
                rep.placement = CGRectMake(parts[0].doubleValue,
                                           parts[1].doubleValue,
                                           parts[2].doubleValue,
                                           parts[3].doubleValue);
                if (CGRectIsEmpty(rep.placement)) rep.placement = CGRectNull;
            }
        }

        // Page background image; its pixel size defines the mapping
        // size for non-normalized (pixel) coordinates.
        CGSize imageSize = CGSizeZero;
        NSString *overlayName =
            config[[prefix stringByAppendingString:@"_overlay"]];
        if (overlayName.length) {
            NSString *resolved = MKResolveAsset(overlayName, files);
            if (!resolved && strictAssets) {
                if (error) *error =
                    MKSkinError(@"skins.error.missingAsset", overlayName);
                return nil;
            }
            if (resolved) {
                rep.assets = @{@"resizable": resolved};
                UIImage *image = [UIImage imageWithData:files[resolved]];
                imageSize = CGSizeMake(image.size.width * image.scale,
                                       image.size.height * image.scale);
            }
        }
        // Normalized coordinates map onto a 1000x1000 space; the view
        // stretches it to the placement rect per-axis, preserving the
        // normalized hitbox semantics.
        rep.mappingSize = pageNormalized || CGSizeEqualToSize(imageSize, CGSizeZero)
            ? CGSizeMake(1000, 1000) : imageSize;

        // Optional viewport: where the game screen goes.
        NSString *viewport =
            config[[prefix stringByAppendingString:@"_viewport"]];
        if (viewport) {
            NSArray<NSString *> *parts =
                [viewport componentsSeparatedByString:@","];
            if (parts.count == 4) {
                MKSkinScreen *screen = [MKSkinScreen new];
                screen.inputFrame = CGRectNull;
                screen.outputFrame = CGRectMake(
                    parts[0].doubleValue * rep.mappingSize.width,
                    parts[1].doubleValue * rep.mappingSize.height,
                    parts[2].doubleValue * rep.mappingSize.width,
                    parts[3].doubleValue * rep.mappingSize.height);
                if (!CGRectIsEmpty(screen.outputFrame))
                    rep.screens = @[screen];
            }
        }

        NSInteger descCount = config[[prefix stringByAppendingString:@"_descs"]]
            ? config[[prefix stringByAppendingString:@"_descs"]].integerValue
            : 0;
        if (descCount < 0 || descCount > 256) {
            if (error) *error =
                MKSkinError(@"skins.error.invalidOverlay", cfgName);
            return nil;
        }
        NSMutableArray<MKSkinItem *> *items = [NSMutableArray array];
        for (NSInteger desc = 0; desc < descCount; desc++) {
            NSString *descKey = [NSString stringWithFormat:@"%@_desc%ld",
                                 prefix, (long)desc];
            NSString *value = config[descKey];
            if (!value) continue;
            char bindBuffer[256];
            double cx, cy, rangeX, rangeY;
            int radial;
            if (!mk_skin_parse_desc(value.UTF8String, bindBuffer,
                                    sizeof(bindBuffer), &cx, &cy, &radial,
                                    &rangeX, &rangeY)) {
                if (error) *error =
                    MKSkinError(@"skins.error.invalidOverlay", descKey);
                return nil;
            }
            BOOL normalized = MKConfigBool(
                config, [descKey stringByAppendingString:@"_normalized"],
                pageNormalized);
            // Heuristic guard: coordinates within 0..1.5 cannot be
            // pixels of any real overlay image, so overlays that
            // omit the normalized flag still work. Pixel overlays
            // have centers far beyond 1.5.
            if (!normalized && cx <= 1.5 && cy <= 1.5 &&
                rangeX <= 1.5 && rangeY <= 1.5)
                normalized = YES;
            double scaleX = normalized ? rep.mappingSize.width : 1;
            double scaleY = normalized ? rep.mappingSize.height : 1;
            if (!normalized && CGSizeEqualToSize(imageSize, CGSizeZero)) {
                if (error) *error =
                    MKSkinError(@"skins.error.invalidOverlay", descKey);
                return nil;
            }

            MKSkinItem *item = [MKSkinItem new];
            item.radial = radial != 0;
            item.frame = CGRectMake((cx - rangeX) * scaleX,
                                    (cy - rangeY) * scaleY,
                                    rangeX * 2 * scaleX,
                                    rangeY * 2 * scaleY);
            item.rangeMod = MKConfigDouble(
                config, [descKey stringByAppendingString:@"_range_mod"],
                pageRangeMod);
            item.alphaMod = MKConfigDouble(
                config, [descKey stringByAppendingString:@"_alpha_mod"],
                pageAlphaMod);
            item.exclusive = MKConfigBool(
                config, [descKey stringByAppendingString:@"_exclusive"], NO);
            item.rangeModExclusive = MKConfigBool(
                config,
                [descKey stringByAppendingString:@"_range_mod_exclusive"],
                NO);
            item.movable = MKConfigBool(
                config, [descKey stringByAppendingString:@"_movable"], NO);
            item.saturatePct = MKConfigDouble(
                config, [descKey stringByAppendingString:@"_saturate_pct"], 1);
            if (!(item.saturatePct > 0) || item.saturatePct > 1)
                item.saturatePct = 1;
            double reachX = MKConfigDouble(
                config, [descKey stringByAppendingString:@"_reach_x"], 1);
            double reachY = MKConfigDouble(
                config, [descKey stringByAppendingString:@"_reach_y"], 1);
            item.reach = UIEdgeInsetsMake(
                MKConfigDouble(config,
                    [descKey stringByAppendingString:@"_reach_up"], reachY),
                MKConfigDouble(config,
                    [descKey stringByAppendingString:@"_reach_left"], reachX),
                MKConfigDouble(config,
                    [descKey stringByAppendingString:@"_reach_down"], reachY),
                MKConfigDouble(config,
                    [descKey stringByAppendingString:@"_reach_right"], reachX));
            item.nextTarget =
                config[[descKey stringByAppendingString:@"_next_target"]];

            NSString *descArt =
                config[[descKey stringByAppendingString:@"_overlay"]];
            if (descArt.length) {
                item.assetName = MKResolveAsset(descArt, files);
                if (!item.assetName && strictAssets) {
                    if (error) *error =
                        MKSkinError(@"skins.error.missingAsset", descArt);
                    return nil;
                }
            }

            NSString *bind = @(bindBuffer);
            NSUInteger unsupported = 0;
            if ([bind isEqualToString:@"analog_left"] ||
                [bind isEqualToString:@"analog_right"]) {
                item.kind = MKSkinItemKindAnalog;
                item.stick = [bind isEqualToString:@"analog_right"] ? 1 : 0;
                item.movable = item.movable || item.assetName != nil;
                item.thumbstickAssetName = item.assetName;
                item.thumbstickSize = item.frame.size;
                item.assetName = nil;
            } else if ([bind isEqualToString:@"dpad_area"] ||
                       [bind isEqualToString:@"abxy_area"]) {
                item.kind = MKSkinItemKindArea8;
                BOOL abxy = [bind isEqualToString:@"abxy_area"];
                NSDictionary<NSString *, NSString *> *defaults = abxy
                    ? @{@"up": @"x", @"down": @"b",
                        @"left": @"y", @"right": @"a"}
                    : @{@"up": @"up", @"down": @"down",
                        @"left": @"left", @"right": @"right"};
                NSMutableDictionary *directions =
                    [NSMutableDictionary dictionary];
                for (NSString *dir in defaults) {
                    NSString *override = config[
                        [descKey stringByAppendingFormat:@"_%@", dir]];
                    directions[dir] = MKResolveRetroArchBinds(
                        override ?: defaults[dir], &unsupported);
                }
                item.directionBinds = directions;
            } else {
                item.binds = MKResolveRetroArchBinds(bind, &unsupported);
                item.kind = item.binds.count ? MKSkinItemKindButtons
                                             : MKSkinItemKindDecoration;
            }
            item.unsupportedCount = unsupported;
            [items addObject:item];
        }
        rep.items = items;
        [pages addObject:rep];
    }
    BOOL anyUsable = NO;
    for (MKSkinRepresentation *rep in pages)
        for (MKSkinItem *item in rep.items)
            if (item.kind != MKSkinItemKindDecoration) anyUsable = YES;
    if (!anyUsable) {
        if (error) *error = MKSkinError(@"skins.error.noUsableButtons", nil);
        return nil;
    }
    MKSkin *skin = [MKSkin new];
    skin.name = cfgName.stringByDeletingPathExtension;
    // Stable id from the cfg name + content, so re-importing the same
    // overlay replaces it (and merges assigned systems in the store).
    NSUInteger hash = 5381;
    for (NSUInteger i = 0; i < cfgText.length; i++)
        hash = hash * 33 + [cfgText characterAtIndex:i];
    skin.identifier = [NSString stringWithFormat:@"retroarch.%@.%lx",
                       skin.name.lowercaseString, (unsigned long)hash];
    skin.format = MKSkinFormatRetroArch;
    skin.systemIdentifiers = @[preferredSystem];
    skin.representations = pages;
    return skin;
}

#pragma mark - Store

static NSString *const MKSkinSelectionKey = @"MKSkinSelection";
static NSString *const MKSkinMetadataFile = @"mikan-skin.json";

static NSURL *MKSkinDocumentsDirectory(void) {
    return [NSFileManager.defaultManager
        URLsForDirectory:NSDocumentDirectory
               inDomains:NSUserDomainMask].firstObject;
}
static NSURL *MKSkinStoreDirectory(void) {
    return [MKSkinDocumentsDirectory()
        URLByAppendingPathComponent:@"Skins" isDirectory:YES];
}
static NSString *MKSkinDirectoryName(NSString *identifier) {
    NSMutableString *name = [NSMutableString string];
    for (NSUInteger i = 0; i < identifier.length && name.length < 100; i++) {
        unichar c = [identifier characterAtIndex:i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                  (c >= '0' && c <= '9') || c == '.' || c == '-' || c == '_';
        [name appendFormat:@"%C", ok ? c : (unichar)'_'];
    }
    NSUInteger hash = 5381;
    for (NSUInteger i = 0; i < identifier.length; i++)
        hash = hash * 33 + [identifier characterAtIndex:i];
    return [NSString stringWithFormat:@"%@-%lx", name, (unsigned long)hash];
}

/// Lightweight listing entry from metadata only: name, identifier,
/// format, systems, unsupported count. Representations stay empty
/// until the skin is actually selected, so listing never loads every
/// skin's images into memory.
static MKSkin *MKLoadStoredSkinSummary(NSURL *directory) {
    NSURL *metadataURL =
        [directory URLByAppendingPathComponent:MKSkinMetadataFile];
    NSData *metadataData = [NSData dataWithContentsOfURL:metadataURL];
    NSDictionary *metadata = metadataData
        ? [NSJSONSerialization JSONObjectWithData:metadataData
                                          options:0 error:nil]
        : nil;
    if (!MKIsDict(metadata) || !MKIsString(metadata[@"identifier"]))
        return nil;
    MKSkin *skin = [MKSkin new];
    skin.identifier = metadata[@"identifier"];
    skin.name = MKIsString(metadata[@"name"]) ? metadata[@"name"]
                                              : skin.identifier;
    NSString *format = metadata[@"format"];
    skin.format = [format isEqualToString:@"retroarch"]
        ? MKSkinFormatRetroArch
        : [format isEqualToString:@"manic"] ? MKSkinFormatManic
                                            : MKSkinFormatDelta;
    skin.systemIdentifiers = MKIsArray(metadata[@"systems"])
        ? metadata[@"systems"] : @[];
    skin.storedUnsupportedInputCount =
        [metadata[@"unsupported"] unsignedIntegerValue];
    skin.directoryURL = directory;
    skin.representations = @[];
    return skin;
}

/// Reads a stored skin directory back into a full model object by
/// re-parsing its info.json / overlay cfg. Returns nil when broken
/// (the directory is left alone; it just stops being listed).
static MKSkin *MKLoadStoredSkin(NSURL *directory) {
    NSURL *metadataURL =
        [directory URLByAppendingPathComponent:MKSkinMetadataFile];
    NSData *metadataData = [NSData dataWithContentsOfURL:metadataURL];
    NSDictionary *metadata = metadataData
        ? [NSJSONSerialization JSONObjectWithData:metadataData
                                          options:0 error:nil]
        : nil;
    if (!MKIsDict(metadata)) return nil;

    // Collect the skin's files (relative path -> data) for asset
    // resolution during parsing. Skins are small; caps were enforced
    // at import.
    NSMutableDictionary<NSString *, NSData *> *files =
        [NSMutableDictionary dictionary];
    NSDirectoryEnumerator<NSURL *> *enumerator =
        [NSFileManager.defaultManager
            enumeratorAtURL:directory
            includingPropertiesForKeys:@[NSURLIsDirectoryKey]
                               options:0
                          errorHandler:nil];
    NSString *base = directory.standardizedURL.path;
    for (NSURL *url in enumerator) {
        NSNumber *isDirectory = nil;
        [url getResourceValue:&isDirectory
                       forKey:NSURLIsDirectoryKey error:nil];
        if (isDirectory.boolValue) continue;
        NSString *path = url.standardizedURL.path;
        NSString *relative = [path hasPrefix:[base stringByAppendingString:@"/"]]
            ? [path substringFromIndex:base.length + 1]
            : url.lastPathComponent;
        NSData *data = [NSData dataWithContentsOfURL:url];
        if (data) files[relative] = data;
    }

    MKSkin *skin = nil;
    NSString *format = metadata[@"format"];
    if ([format isEqualToString:@"retroarch"]) {
        NSString *cfgName = metadata[@"cfgFile"];
        NSData *cfgData = cfgName ? files[cfgName] : nil;
        NSString *cfgText = cfgData
            ? [[NSString alloc] initWithData:cfgData
                                    encoding:NSUTF8StringEncoding]
            : nil;
        if (!cfgText) return nil;
        NSArray<NSString *> *systems = MKIsArray(metadata[@"systems"])
            ? metadata[@"systems"] : @[];
        skin = MKParseRetroArchSkin(cfgText, cfgName, files, NO,
                                    systems.firstObject, nil);
        if (skin) skin.systemIdentifiers = systems;
    } else {
        NSData *infoData = files[@"info.json"];
        NSDictionary *info = infoData
            ? [NSJSONSerialization JSONObjectWithData:infoData
                                              options:0 error:nil]
            : nil;
        if (!MKIsDict(info)) return nil;
        skin = MKParseDeltaSkin(info, files,
                                [format isEqualToString:@"manic"], nil);
    }
    if (!skin) return nil;
    skin.directoryURL = directory;
    if (MKIsString(metadata[@"name"])) skin.name = metadata[@"name"];
    return skin;
}

@implementation MKSkinStore

+ (NSArray<MKSkin *> *)allSkins {
    NSURL *store = MKSkinStoreDirectory();
    NSArray<NSURL *> *dirs = [NSFileManager.defaultManager
        contentsOfDirectoryAtURL:store
        includingPropertiesForKeys:@[NSURLIsDirectoryKey]
                           options:NSDirectoryEnumerationSkipsHiddenFiles
                             error:nil];
    NSMutableArray<MKSkin *> *skins = [NSMutableArray array];
    for (NSURL *dir in dirs) {
        NSNumber *isDirectory = nil;
        [dir getResourceValue:&isDirectory
                       forKey:NSURLIsDirectoryKey error:nil];
        if (!isDirectory.boolValue) continue;
        MKSkin *skin = MKLoadStoredSkinSummary(dir);
        if (skin) [skins addObject:skin];
    }
    [skins sortUsingComparator:^NSComparisonResult(MKSkin *a, MKSkin *b) {
        return [a.name localizedCaseInsensitiveCompare:b.name];
    }];
    return skins;
}

+ (NSArray<MKSkin *> *)skinsForSystem:(NSString *)systemIdentifier {
    NSMutableArray<MKSkin *> *result = [NSMutableArray array];
    for (MKSkin *skin in self.allSkins)
        if ([skin.systemIdentifiers containsObject:systemIdentifier])
            [result addObject:skin];
    return result;
}

+ (MKSkin *)skinWithIdentifier:(NSString *)identifier {
    for (MKSkin *skin in self.allSkins)
        if ([skin.identifier isEqualToString:identifier]) return skin;
    return nil;
}

+ (NSString *)selectionForSystem:(NSString *)systemIdentifier {
    NSDictionary *selections = [NSUserDefaults.standardUserDefaults
        dictionaryForKey:MKSkinSelectionKey];
    id value = selections[systemIdentifier];
    return MKIsString(value) ? value : nil;
}

+ (void)setSelection:(NSString *)selection
           forSystem:(NSString *)systemIdentifier {
    NSMutableDictionary *selections = [[NSUserDefaults.standardUserDefaults
        dictionaryForKey:MKSkinSelectionKey] mutableCopy]
        ?: [NSMutableDictionary dictionary];
    if (selection) selections[systemIdentifier] = selection;
    else [selections removeObjectForKey:systemIdentifier];
    [NSUserDefaults.standardUserDefaults setObject:selections
                                            forKey:MKSkinSelectionKey];
}

+ (MKSkin *)selectedSkinForSystem:(NSString *)systemIdentifier {
    NSString *selection = [self selectionForSystem:systemIdentifier];
    if (!selection || [selection hasPrefix:@"__"]) return nil;
    MKSkin *summary = [self skinWithIdentifier:selection];
    if (![summary.systemIdentifiers containsObject:systemIdentifier])
        return nil;
    // Full parse only for the skin that will actually be applied.
    MKSkin *skin = MKLoadStoredSkin(summary.directoryURL);
    return [skin.systemIdentifiers containsObject:systemIdentifier]
        ? skin : nil;
}

+ (NSURL *)backgroundImageURLForSystem:(NSString *)systemIdentifier {
    return [[[MKSkinDocumentsDirectory()
        URLByAppendingPathComponent:@"Systems" isDirectory:YES]
        URLByAppendingPathComponent:systemIdentifier isDirectory:YES]
        URLByAppendingPathComponent:@"skin.png"];
}

+ (BOOL)hasBackgroundImageForSystem:(NSString *)systemIdentifier {
    return [NSFileManager.defaultManager
        fileExistsAtPath:[self backgroundImageURLForSystem:systemIdentifier].path];
}

+ (MKSkin *)importSkinAtURL:(NSURL *)url
            preferredSystem:(NSString *)preferredSystem
                      error:(NSError **)error {
    NSString *extension = url.pathExtension.lowercaseString;
    NSDictionary *attributes = [NSFileManager.defaultManager
        attributesOfItemAtPath:url.path error:nil];
    if ([attributes[NSFileSize] unsignedLongLongValue] >
        256 * 1024 * 1024) {
        if (error) *error = MKSkinError(@"error.zip.tooLarge", nil);
        return nil;
    }
    NSDictionary<NSString *, NSData *> *files = nil;
    NSString *cfgName = nil;
    NSString *cfgText = nil;
    BOOL strictAssets = YES;

    NSError *zipError = nil;
    files = [MKSaveArchive zipEntriesAtURL:url
                                maxEntries:512
                             maxTotalBytes:128 * 1024 * 1024
                                     error:&zipError];
    if (!files) {
        // Not a zip: a bare RetroArch .cfg, or something else entirely.
        BOOL scoped = [url startAccessingSecurityScopedResource];
        NSData *data = [NSData dataWithContentsOfURL:url];
        if (scoped) [url stopAccessingSecurityScopedResource];
        NSString *text = data
            ? [[NSString alloc] initWithData:data
                                    encoding:NSUTF8StringEncoding]
            : nil;
        if (text && ([text containsString:@"overlay0_"] ||
                     [text containsString:@"overlays"])) {
            cfgName = url.lastPathComponent;
            cfgText = text;
            files = @{cfgName: data};
            strictAssets = NO; // images cannot come along; hitboxes work
        } else if ([@[@"png", @"jpg", @"jpeg", @"heic", @"gif"]
                       containsObject:extension]) {
            if (error) *error = MKSkinError(@"skins.error.image", nil);
            return nil;
        } else {
            if (error) *error = zipError
                ?: MKSkinError(@"skins.error.notSkin", url.lastPathComponent);
            return nil;
        }
    }

    // Strip a single wrapper folder: find info.json / the cfg at the
    // shallowest depth and re-key entries relative to its directory.
    NSString *infoPath = nil;
    for (NSString *path in files)
        if ([path.lastPathComponent.lowercaseString
                isEqualToString:@"info.json"] &&
            (!infoPath ||
             [path componentsSeparatedByString:@"/"].count <
                 [infoPath componentsSeparatedByString:@"/"].count))
            infoPath = path;
    if (!cfgText && !infoPath) {
        NSMutableArray<NSString *> *cfgs = [NSMutableArray array];
        for (NSString *path in files)
            if ([path.pathExtension.lowercaseString isEqualToString:@"cfg"])
                [cfgs addObject:path];
        [cfgs sortUsingSelector:@selector(compare:)];
        // Prefer a cfg named like the archive, then the shallowest.
        NSString *archiveBase =
            url.lastPathComponent.stringByDeletingPathExtension;
        for (NSString *path in cfgs)
            if ([path.lastPathComponent.stringByDeletingPathExtension
                    isEqualToString:archiveBase])
                cfgName = path;
        if (!cfgName) {
            for (NSString *path in cfgs)
                if (!cfgName ||
                    [path componentsSeparatedByString:@"/"].count <
                        [cfgName componentsSeparatedByString:@"/"].count)
                    cfgName = path;
        }
        if (cfgName) {
            cfgText = [[NSString alloc] initWithData:files[cfgName]
                                            encoding:NSUTF8StringEncoding];
            if (!cfgText) {
                if (error) *error =
                    MKSkinError(@"skins.error.invalidOverlay", cfgName);
                return nil;
            }
        }
    }
    NSString *anchor = infoPath ?: cfgName;
    if (!anchor) {
        if (error) *error =
            MKSkinError(@"skins.error.notSkin", url.lastPathComponent);
        return nil;
    }
    NSString *prefix = anchor.stringByDeletingLastPathComponent;
    if (prefix.length) {
        NSMutableDictionary<NSString *, NSData *> *stripped =
            [NSMutableDictionary dictionary];
        NSString *prefixSlash = [prefix stringByAppendingString:@"/"];
        for (NSString *path in files)
            if ([path hasPrefix:prefixSlash])
                stripped[[path substringFromIndex:prefixSlash.length]] =
                    files[path];
        files = stripped;
        if (cfgName) cfgName = cfgName.lastPathComponent;
    }

    if (infoPath && !files[@"info.json"]) {
        NSMutableDictionary<NSString *, NSData *> *renamed =
            [files mutableCopy];
        renamed[@"info.json"] = files[infoPath.lastPathComponent];
        files = renamed;
    }
    MKSkin *skin = nil;
    if (infoPath) {
        NSDictionary *info = [NSJSONSerialization
            JSONObjectWithData:files[@"info.json"] options:0 error:nil];
        if (!MKIsDict(info)) {
            if (error) *error =
                MKSkinError(@"skins.error.invalidJSON", nil);
            return nil;
        }
        BOOL manic = [extension isEqualToString:@"manicskin"] ||
            [info[@"gameTypeIdentifier"] hasPrefix:@"public.aoshuang."];
        skin = MKParseDeltaSkin(info, files, manic, error);
    } else {
        skin = MKParseRetroArchSkin(cfgText, cfgName, files, strictAssets,
                                    preferredSystem, error);
    }
    if (!skin) return nil;

    // Re-import replaces the old copy; RetroArch overlays keep every
    // system they were assigned to.
    MKSkin *existing = [self skinWithIdentifier:skin.identifier];
    if (existing && skin.format == MKSkinFormatRetroArch) {
        NSMutableArray<NSString *> *systems =
            [existing.systemIdentifiers mutableCopy];
        for (NSString *system in skin.systemIdentifiers)
            if (![systems containsObject:system]) [systems addObject:system];
        skin.systemIdentifiers = systems;
    }

    // Write to a staging directory, then swap into place so a failed
    // import never destroys the working copy.
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *store = MKSkinStoreDirectory();
    [fm createDirectoryAtURL:store withIntermediateDirectories:YES
                  attributes:nil error:nil];
    NSURL *destination = [store URLByAppendingPathComponent:
        MKSkinDirectoryName(skin.identifier) isDirectory:YES];
    NSURL *staging = [store URLByAppendingPathComponent:
        [NSString stringWithFormat:@".staging-%@",
            NSUUID.UUID.UUIDString] isDirectory:YES];
    [fm createDirectoryAtURL:staging withIntermediateDirectories:YES
                  attributes:nil error:nil];
    BOOL wrote = YES;
    for (NSString *path in files) {
        NSURL *target = [staging URLByAppendingPathComponent:path];
        [fm createDirectoryAtURL:target.URLByDeletingLastPathComponent
            withIntermediateDirectories:YES attributes:nil error:nil];
        if (![files[path] writeToURL:target atomically:YES]) wrote = NO;
    }
    NSDictionary *metadata = @{
        @"identifier": skin.identifier,
        @"name": skin.name,
        @"format": skin.format == MKSkinFormatRetroArch ? @"retroarch"
            : skin.format == MKSkinFormatManic ? @"manic" : @"delta",
        @"systems": skin.systemIdentifiers,
        @"cfgFile": cfgName ?: @"",
        @"unsupported": @(skin.unsupportedInputCount),
        @"source": url.lastPathComponent,
    };
    NSData *metadataData = [NSJSONSerialization
        dataWithJSONObject:metadata options:0 error:nil];
    if (![metadataData writeToURL:
            [staging URLByAppendingPathComponent:MKSkinMetadataFile]
                       atomically:YES])
        wrote = NO;
    if (!wrote) {
        [fm removeItemAtURL:staging error:nil];
        if (error) *error = MKSkinError(@"skins.error.writeFailed", nil);
        return nil;
    }
    if (existing) [fm removeItemAtURL:existing.directoryURL error:nil];
    [fm removeItemAtURL:destination error:nil];
    NSError *moveError = nil;
    if (![fm moveItemAtURL:staging toURL:destination error:&moveError]) {
        [fm removeItemAtURL:staging error:nil];
        if (error) *error = MKSkinError(@"skins.error.writeFailed", nil);
        return nil;
    }
    skin.directoryURL = destination;
    return skin;
}

+ (void)deleteSkin:(MKSkin *)skin {
    if (!skin) return;
    [NSFileManager.defaultManager removeItemAtURL:skin.directoryURL
                                            error:nil];
    NSMutableDictionary *selections = [[NSUserDefaults.standardUserDefaults
        dictionaryForKey:MKSkinSelectionKey] mutableCopy];
    BOOL changed = NO;
    for (NSString *system in selections.allKeys)
        if ([selections[system] isEqualToString:skin.identifier]) {
            selections[system] = @"__default__";
            changed = YES;
        }
    if (changed)
        [NSUserDefaults.standardUserDefaults setObject:selections
                                                forKey:MKSkinSelectionKey];
}

@end
