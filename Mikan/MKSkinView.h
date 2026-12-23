#import <UIKit/UIKit.h>
#import "MKSkin.h"

NS_ASSUME_NONNULL_BEGIN

@class MKSkinView;

/// The play screen receives resolved input exactly as the built-in
/// controls produce it, so skins and built-in controls are
/// interchangeable from the core's point of view.
@protocol MKSkinViewDelegate <NSObject>
- (void)skinView:(MKSkinView *)view
       setButton:(NSInteger)button pressed:(BOOL)pressed;
- (void)skinView:(MKSkinView *)view
     setAnalogX:(float)x y:(float)y rightStick:(BOOL)right;
- (void)skinView:(MKSkinView *)view
    setPointerX:(float)x y:(float)y pressed:(BOOL)pressed;
/// Host actions (menu, quick save, fast-forward hold, ...).
/// Tap actions fire on press; hold actions also report release.
- (void)skinView:(MKSkinView *)view
   performAction:(MKSkinAction)action pressed:(BOOL)pressed;
/// Representation/page changed: screen placement may differ.
- (void)skinViewLayoutDidChange:(MKSkinView *)view;
@end

/// Renders one imported skin and turns touches into input.
///
/// Rendering: background art aspect-fit into the view (Delta) or into
/// the overlay placement rect (RetroArch), per-item art at item
/// frames, thumbstick knobs that follow the finger, pressed-state
/// feedback (selected art / alpha_mod / highlight), and red item
/// frames when the skin's debug flag is set.
///
/// Touch: multitouch, sliding between items, overlapping items all
/// fire when the touch is inside their frames (combo buttons); in
/// extendedEdges padding the nearest item wins. D-pads use the 3x3
/// grid, RetroArch areas 8-way angle sectors, sticks report analog
/// vectors. All inputs are released when the representation changes
/// or the view leaves the window.
@interface MKSkinView : UIView
@property (nonatomic, weak, nullable) id<MKSkinViewDelegate> delegate;
@property (nonatomic, strong, readonly) MKSkin *skin;
@property (nonatomic, strong, readonly, nullable)
    MKSkinRepresentation *representation;
/// YES when the current representation has a menu item, so the play
/// screen can hide its floating menu button.
@property (nonatomic, readonly) BOOL hasMenuItem;
- (instancetype)initWithSkin:(MKSkin *)skin;
/// Re-pick the representation for the current bounds (rotation,
/// window resize) and relayout. Safe to call from layoutSubviews.
- (void)reloadRepresentation;
/// Screen output rects in this view's coordinates, for the play
/// screen to place the game frame(s). Empty when the skin does not
/// place the screen.
- (NSArray<NSValue *> *)screenRects;
/// Release every held input (pause, quit, skin change).
- (void)releaseAllInputs;
@end

NS_ASSUME_NONNULL_END
