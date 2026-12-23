#import <UIKit/UIKit.h>
#import "MKSkinCore.h"

NS_ASSUME_NONNULL_BEGIN

/// User-imported controller skins, cross-app compatible by format only
/// (no bundled third-party skins, code, or assets):
///
/// - Delta `.deltaskin` and Manic `.manicskin`: a zip with `info.json`
///   plus PDF/PNG assets. Representations per device (iphone/ipad),
///   display type (standard/edgeToEdge, ipad splitView) and orientation
///   (portrait/landscape); items with inputs/frame/extendedEdges,
///   dpad/thumbstick/touchscreen dictionaries, screens with
///   inputFrame/outputFrame. Manic `public.aoshuang.game.*` ids and
///   function buttons are accepted on top of the Delta base format.
/// - RetroArch overlays: a `.cfg` (bare, or in a zip with its PNGs)
///   with overlay pages and coordinate descriptors (radial/rect
///   hitboxes, analog_left/right, dpad_area/abxy_area, reach,
///   exclusive, range_mod/alpha_mod, overlay_next/next_target).
///   Overlays carry no system id, so the user assigns one at import.
///
/// The old per-system background image (Documents/Systems/<id>/skin.png)
/// stays available as a selection next to imported skins.
///
/// Input-name mapping and hit-test geometry live in MKSkinCore.h so
/// they can be unit-tested off-device (tests/test_skin.c).

typedef NS_ENUM(NSInteger, MKSkinFormat) {
    MKSkinFormatDelta,      // .deltaskin
    MKSkinFormatManic,      // .manicskin (Delta base + Manic extensions)
    MKSkinFormatRetroArch,  // overlay .cfg (+ images)
};

typedef NS_ENUM(NSInteger, MKSkinItemKind) {
    MKSkinItemKindButtons,     // one or more buttons/actions
    MKSkinItemKindDPad,        // 3x3 grid, direction binds
    MKSkinItemKindAnalog,      // thumbstick / analog_left/right
    MKSkinItemKindTouchscreen, // DS lower screen pointer
    MKSkinItemKindArea8,       // RetroArch dpad_area / abxy_area
    MKSkinItemKindDecoration,  // art only (nul, or unsupported inputs)
};

/// One resolved input: a joypad button, a host action, or a held
/// analog direction. Wraps MKSkinInput from MKSkinCore.h.
@interface MKSkinBind : NSObject
@property (nonatomic, readonly) MKSkinInput input;
+ (instancetype)bindWithInput:(MKSkinInput)input;
@end

@interface MKSkinItem : NSObject
@property (nonatomic) MKSkinItemKind kind;
/// Frame in mapping coordinates (Delta points, or RetroArch
/// normalized coordinates scaled to the representation mapping size).
@property (nonatomic) CGRect frame;
/// Extra touch padding per side, in mapping coordinates (Delta
/// extendedEdges; RetroArch reach is folded into hitFrame instead).
@property (nonatomic) UIEdgeInsets extendedEdges;
/// RetroArch radial hitbox (ellipse) instead of a rectangle.
@property (nonatomic) BOOL radial;
/// RetroArch reach multipliers per side (1 = frame as-is).
@property (nonatomic) UIEdgeInsets reach; // top/left/bottom/right multipliers
@property (nonatomic) BOOL exclusive;
@property (nonatomic) BOOL rangeModExclusive;
/// Hitbox growth factor while pressed (RetroArch range_mod, 1 = off).
@property (nonatomic) double rangeMod;
/// Alpha multiplier while pressed (RetroArch alpha_mod, 1 = off).
@property (nonatomic) double alphaMod;
/// Per-item art (Manic asset.normal / RetroArch desc overlay),
/// file name relative to the skin directory; nil for baked-in art.
@property (nonatomic, copy, nullable) NSString *assetName;
/// Art shown while pressed (Manic asset.selected), if any.
@property (nonatomic, copy, nullable) NSString *selectedAssetName;
/// Thumbstick knob art (Delta thumbstick.name) and its size in
/// mapping coordinates. movable = knob follows the finger.
@property (nonatomic, copy, nullable) NSString *thumbstickAssetName;
@property (nonatomic) CGSize thumbstickSize;
@property (nonatomic) BOOL movable;
/// Analog: 0 = left stick, 1 = right stick. saturatePct 0..1
/// (1 = full travel, RetroArch saturate_pct).
@property (nonatomic) NSInteger stick;
@property (nonatomic) double saturatePct;
/// Buttons kind: every bind fires together (combo buttons).
@property (nonatomic, copy) NSArray<MKSkinBind *> *binds;
/// DPad/Area8 kinds: binds per direction (keys up/down/left/right).
@property (nonatomic, copy) NSDictionary<NSString *, NSArray<MKSkinBind *> *> *directionBinds;
/// RetroArch overlay_next target page name (nil = next page).
@property (nonatomic, copy, nullable) NSString *nextTarget;
/// Inputs with no Mikan equivalent on this item (counted for the
/// import warning; the item still renders).
@property (nonatomic) NSUInteger unsupportedCount;
/// Hit rect in mapping coordinates: frame + extendedEdges, with
/// RetroArch reach applied around the center.
- (CGRect)hitFrame;
- (BOOL)hitTestPoint:(CGPoint)point; // mapping coordinates
@end

@interface MKSkinScreen : NSObject
/// Crop of the core frame, in console pixels; CGRectNull = whole frame.
@property (nonatomic) CGRect inputFrame;
/// Where it appears, in mapping coordinates.
@property (nonatomic) CGRect outputFrame;
@end

@interface MKSkinRepresentation : NSObject
/// Delta: "iphone/edgeToEdge/portrait" etc. RetroArch: "page0", ...
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy, nullable) NSString *name; // RetroArch page name
@property (nonatomic) CGSize mappingSize;
/// Background art variants: resizable/small/medium/large -> file name.
/// Empty when the skin is per-item art only.
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *assets;
@property (nonatomic, copy) NSArray<MKSkinItem *> *items;
@property (nonatomic, copy) NSArray<MKSkinScreen *> *screens;
/// Delta translucent: skin alpha follows the controller-opacity pref.
@property (nonatomic) BOOL translucent;
/// RetroArch placement: rect in normalized view coordinates
/// (or game-viewport coordinates when fullScreen is NO).
/// CGRectNull = aspect-fit the whole view (Delta behavior).
@property (nonatomic) CGRect placement;
@property (nonatomic) BOOL fullScreen;
/// RetroArch aspect_ratio (width/height); 0 = derive from mappingSize.
@property (nonatomic) double aspectRatio;
@end

@interface MKSkin : NSObject
@property (nonatomic, copy) NSString *name;
/// Unique id (Delta identifier, or generated for RetroArch overlays).
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic) MKSkinFormat format;
/// Mikan system identifiers this skin can be selected for.
@property (nonatomic, copy) NSArray<NSString *> *systemIdentifiers;
@property (nonatomic, copy) NSArray<MKSkinRepresentation *> *representations;
/// Directory holding the extracted skin files.
@property (nonatomic, strong) NSURL *directoryURL;
/// Delta debug flag: draw item frames in red.
@property (nonatomic) BOOL debug;
/// Total inputs with no Mikan equivalent (import warning).
@property (nonatomic, readonly) NSUInteger unsupportedInputCount;
/// Set on lightweight listings (representations not parsed) so the
/// count above still reports without loading every skin's files.
@property (nonatomic) NSUInteger storedUnsupportedInputCount;
/// Representation for a view size / device, with documented fallbacks
/// (other display type, then other orientation, then other device).
/// For RetroArch pages, pageIndex wins when >= 0.
- (nullable MKSkinRepresentation *)representationForViewSize:(CGSize)size
                                                      isPad:(BOOL)isPad
                                                 splitView:(BOOL)splitView
                                                  pageIndex:(NSInteger)pageIndex;
/// Loads an asset image (PDF rendered at targetSize, PNG/JPEG as-is).
- (nullable UIImage *)imageForAssetName:(NSString *)assetName
                             targetSize:(CGSize)targetSize;
/// Background art for a representation at a pixel width.
- (nullable UIImage *)backgroundImageForRepresentation:(MKSkinRepresentation *)representation
                                            pixelWidth:(CGFloat)pixelWidth;
@end

/// Import / list / select / delete. Skins live in Documents/Skins/<id>/;
/// the per-system selection is in NSUserDefaults. Selection values:
/// absent = unset (legacy background image applies if present),
/// @"__default__" = built-in controls, @"__background__" = legacy
/// background image, otherwise a skin identifier.
@interface MKSkinStore : NSObject
+ (NSArray<MKSkin *> *)allSkins;
+ (NSArray<MKSkin *> *)skinsForSystem:(NSString *)systemIdentifier;
+ (nullable MKSkin *)skinWithIdentifier:(NSString *)identifier;
/// Raw selection value for a system (see above), nil when unset.
+ (nullable NSString *)selectionForSystem:(NSString *)systemIdentifier;
+ (void)setSelection:(nullable NSString *)selection
           forSystem:(NSString *)systemIdentifier;
/// The imported skin selected for a system, if any (nil for default /
/// background / unset / deleted).
+ (nullable MKSkin *)selectedSkinForSystem:(NSString *)systemIdentifier;
+ (BOOL)hasBackgroundImageForSystem:(NSString *)systemIdentifier;
+ (NSURL *)backgroundImageURLForSystem:(NSString *)systemIdentifier;

/// Imports a .deltaskin/.manicskin/.zip/.cfg file (format sniffed from
/// content). Delta/Manic skins bring their own system; RetroArch
/// overlays are assigned to preferredSystem. Re-importing the same
/// identifier replaces the old copy. On failure returns nil and an
/// error whose localizedDescription is ready to show the user.
+ (nullable MKSkin *)importSkinAtURL:(NSURL *)url
                     preferredSystem:(nullable NSString *)preferredSystem
                               error:(NSError **)error;
/// Deletes a skin's files and clears any selection pointing at it.
+ (void)deleteSkin:(MKSkin *)skin;
@end

NS_ASSUME_NONNULL_END
