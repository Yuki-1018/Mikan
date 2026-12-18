#import "MKExternalDisplay.h"
#import "MKCore.h"
#import "MKPrefs.h"
#import <QuartzCore/QuartzCore.h>

@interface MKExternalDisplay ()
- (void)externalViewDidLayout:(UIView *)view;
@end

@interface MKExternalViewController : UIViewController
@property (nonatomic, strong) UILabel *placeholderLabel;
@end

@implementation MKExternalViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    _placeholderLabel = [UILabel new];
    _placeholderLabel.text = [NSString
        stringWithFormat:@"Mikan3D\n%@",
                         NSLocalizedString(@"external.waiting", nil)];
    _placeholderLabel.textColor = [UIColor colorWithWhite:1 alpha:0.75];
    _placeholderLabel.font =
        [UIFont systemFontOfSize:28 weight:UIFontWeightSemibold];
    _placeholderLabel.textAlignment = NSTextAlignmentCenter;
    _placeholderLabel.numberOfLines = 0;
    [self.view addSubview:_placeholderLabel];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.placeholderLabel.frame = self.view.bounds;
    [MKExternalDisplay.sharedDisplay externalViewDidLayout:self.view];
}
@end

@interface MKExternalDisplay ()
@property (nonatomic, strong) UIWindow *externalWindow;
@property (nonatomic, strong) MKExternalViewController *viewController;
@property (nonatomic, assign) CGSize lastPixelSize;
- (void)externalViewDidLayout:(UIView *)view;
- (void)sceneConnected:(UIWindowScene *)scene;
- (void)sceneDisconnected:(UIWindowScene *)scene;
@end

@implementation MKExternalDisplay

+ (instancetype)sharedDisplay {
    static MKExternalDisplay *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [MKExternalDisplay new]; });
    return shared;
}

- (instancetype)init {
    if (self = [super init]) {
        [NSNotificationCenter.defaultCenter
            addObserver:self
               selector:@selector(refresh)
                   name:MKCoreDidStopNotification
                 object:nil];
    }
    return self;
}

- (BOOL)isConnected { return self.externalWindow != nil; }

- (void)sceneConnected:(UIWindowScene *)scene {
    MKExternalViewController *vc = [MKExternalViewController new];
    UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
    window.rootViewController = vc;
    window.backgroundColor = UIColor.blackColor;
    self.viewController = vc;
    self.externalWindow = window;
    self.lastPixelSize = CGSizeZero;
    [window makeKeyAndVisible];
    [self refresh];
}

- (void)sceneDisconnected:(UIWindowScene *)scene {
    if (self.externalWindow.windowScene != scene) return;
    // Stop presenting first; only then detach the layer, so the
    // core never presents into a layer leaving the hierarchy.
    [MKCoreSession.sharedSession setExternalDisplayEnabled:NO
                                                 pixelSize:CGSizeZero
                                                      mode:MKPrefs.externalDisplayMode];
    [MKCoreSession.sharedSession.secondaryMetalLayer removeFromSuperlayer];
    self.externalWindow.hidden = YES;
    self.externalWindow = nil;
    self.viewController = nil;
    self.lastPixelSize = CGSizeZero;
}

- (CGSize)externalPixelSize {
    UIView *view = self.viewController.view;
    if (!view) return CGSizeZero;
    CGFloat scale = self.externalWindow.screen.nativeScale;
    if (scale <= 0) scale = 1;
    return CGSizeMake(view.bounds.size.width * scale,
                      view.bounds.size.height * scale);
}

- (void)refresh {
    MKCoreSession *core = MKCoreSession.sharedSession;
    if (!self.isConnected || !core.isRunning) {
        if (core.externalDisplayActive)
            [core setExternalDisplayEnabled:NO
                                  pixelSize:CGSizeZero
                                       mode:MKPrefs.externalDisplayMode];
        if (self.isConnected)
            [core.secondaryMetalLayer removeFromSuperlayer];
        return;
    }
    UIView *view = self.viewController.view;
    if (view.bounds.size.width <= 0 || view.bounds.size.height <= 0)
        return; // layout callback retries once sized
    CAMetalLayer *layer = core.secondaryMetalLayer;
    CGFloat scale = self.externalWindow.screen.nativeScale;
    if (scale <= 0) scale = 1;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.frame = view.bounds;
    layer.contentsScale = scale;
    layer.drawableSize = [self externalPixelSize];
    if (layer.superlayer != view.layer)
        [view.layer addSublayer:layer];
    [CATransaction commit];
    self.lastPixelSize = layer.drawableSize;
    [core setExternalDisplayEnabled:YES
                          pixelSize:layer.drawableSize
                               mode:MKPrefs.externalDisplayMode];
}

- (void)externalViewDidLayout:(UIView *)view {
    if (!self.isConnected) return;
    MKCoreSession *core = MKCoreSession.sharedSession;
    if (!core.isRunning) return;
    CAMetalLayer *layer = core.secondaryMetalLayer;
    if (layer.superlayer != view.layer) {
        [self refresh];
        return;
    }
    CGSize pixelSize = [self externalPixelSize];
    if (CGSizeEqualToSize(pixelSize, self.lastPixelSize)) return;
    CGFloat scale = self.externalWindow.screen.nativeScale;
    if (scale <= 0) scale = 1;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.frame = view.bounds;
    layer.contentsScale = scale;
    layer.drawableSize = pixelSize;
    [CATransaction commit];
    self.lastPixelSize = pixelSize;
    [core resizeExternalDisplayToPixelSize:pixelSize];
}

@end

@implementation MKExternalSceneDelegate

- (void)scene:(UIScene *)scene
    willConnectToSession:(UISceneSession *)session
                 options:(UISceneConnectionOptions *)connectionOptions {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    [MKExternalDisplay.sharedDisplay
        sceneConnected:(UIWindowScene *)scene];
    self.window = MKExternalDisplay.sharedDisplay.externalWindow;
}

- (void)sceneDidDisconnect:(UIScene *)scene {
    if ([scene isKindOfClass:UIWindowScene.class])
        [MKExternalDisplay.sharedDisplay
            sceneDisconnected:(UIWindowScene *)scene];
    self.window = nil;
}

@end
