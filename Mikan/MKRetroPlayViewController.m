#import "MKRetroPlayViewController.h"
#import "MKSystem.h"
#import "MKLibretro.h"
#import "MKCore.h" // localIPAddress for the netplay host prompt
#import "MKPrefs.h"
#import "MKButtonMappingViewController.h"
#import "MKSkin.h"
#import "MKSkinView.h"
#import "MKSkinListViewController.h"
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>
#import <GameController/GameController.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>

// Play screen for libretro systems: Metal texture presentation of the
// core's software framebuffer (nearest-neighbour, aspect-correct),
// AVAudioEngine playback with a small ring buffer, touch controls,
// external controllers, pause menu (states, speed, reset), and a debug
// performance overlay. All features are free, like the 3DS side.
@interface MKRetroPlayViewController () <UIDocumentPickerDelegate, MKSkinViewDelegate>
@property (nonatomic, strong) MKSystem *system;
@property (nonatomic, strong) NSURL *gameURL;
@property (nonatomic, strong) MKLibretroSession *session;
@property (nonatomic, strong) CAMetalLayer *metalLayer;
@property (nonatomic, strong) id<MTLDevice> device;
@property (nonatomic, strong) id<MTLCommandQueue> queue;
@property (nonatomic, strong) id<MTLTexture> texture;
@property (nonatomic) NSUInteger textureWidth, textureHeight;
@property (nonatomic, strong) AVAudioEngine *audioEngine;
@property (nonatomic, strong) AVAudioSourceNode *audioNode;
@property (nonatomic, strong) NSMutableData *audioRing;
@property (nonatomic, strong) NSLock *audioLock;
@property (nonatomic, strong) UILabel *debugLabel;
@property (nonatomic) NSTimeInterval lastFrameTime;
@property (nonatomic) double measuredFPS;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *cheats;
// Drag-to-position layout (per system + orientation, via MKPrefs).
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIView *> *layoutControls;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSValue *> *layoutDefaults;
@property (nonatomic) BOOL editingLayout;
@property (nonatomic, strong) UIView *layoutEditBarView;
// Input aggregation (see setupInput): per-source held sets.
@property (nonatomic, strong) NSMutableArray<GCController *> *controllers;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSSet<NSNumber *> *> *controllerButtonStates;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray<NSValue *> *> *controllerAnalogStates;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *touchButtons;
@property (nonatomic, strong) NSMutableSet<NSString *> *keyboardKeys;
@property (nonatomic, strong) NSMutableArray<NSMutableSet<NSNumber *> *> *appliedButtons;
@property (nonatomic) CGPoint touchAnalogLeft, touchAnalogRight;
// Skin input feeds the same aggregation as touch/keyboard/pads, so
// refreshInput never clobbers a skin-held button or stick (and vice
// versa). Buttons are stored already A/B-swap-mapped.
@property (nonatomic, strong) NSMutableSet<NSNumber *> *skinButtons;
@property (nonatomic) CGPoint skinAnalogLeft, skinAnalogRight;
// Imported controller skin (Delta/Manic/RetroArch) or legacy
// background image; nil skinView = built-in controls.
@property (nonatomic, strong) MKSkinView *skinView;
@property (nonatomic, strong) UIImageView *backgroundSkinView;
@property (nonatomic, strong) NSMutableArray<CAMetalLayer *> *screenLayers;
@property (nonatomic, weak) UIButton *menuButton;
@property (nonatomic) double speedBeforeFastForward;
@end

static const void *MKLayoutIDKey = &MKLayoutIDKey;

@implementation MKRetroPlayViewController

- (instancetype)initWithSystem:(MKSystem *)system gameURL:(NSURL *)url {
    if (self = [super init]) { _system = system; _gameURL = url; }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.device = MTLCreateSystemDefaultDevice();
    self.queue = [self.device newCommandQueue];
    self.metalLayer = [CAMetalLayer layer];
    self.metalLayer.device = self.device;
    self.metalLayer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    self.metalLayer.contentsGravity = kCAGravityResizeAspect;
    self.metalLayer.magnificationFilter = kCAFilterNearest;
    [self.view.layer addSublayer:self.metalLayer];

    self.debugLabel = [UILabel new];
    self.debugLabel.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightMedium];
    self.debugLabel.textColor = UIColor.whiteColor;
    self.debugLabel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
    self.debugLabel.numberOfLines = 0;
    self.debugLabel.hidden = ![NSUserDefaults.standardUserDefaults boolForKey:@"MKPerfOverlay"];
    [self.view addSubview:self.debugLabel];

    [self buildControls];
    [self applySkinSelection];
    [self applyFilter];
    [self startAudio];
    [self startSession];
    [self setupInput];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.skinView.frame = self.view.bounds;
    NSArray<NSValue *> *skinScreens = self.skinView.screenRects;
    if (skinScreens.count) {
        // The skin places the game screen(s); one Metal layer each.
        [self ensureScreenLayers:skinScreens.count];
        for (NSUInteger i = 0; i < skinScreens.count; i++) {
            CAMetalLayer *layer = self.screenLayers[i];
            layer.hidden = NO;
            layer.contentsGravity = kCAGravityResize;
            layer.frame = skinScreens[i].CGRectValue;
        }
        for (NSUInteger i = skinScreens.count;
             i < self.screenLayers.count; i++)
            self.screenLayers[i].hidden = YES;
        CGRect safe = self.view.safeAreaLayoutGuide.layoutFrame;
        [self.debugLabel sizeToFit];
        self.debugLabel.frame = CGRectMake(safe.origin.x + 6,
                                           safe.origin.y + 4,
                                           self.debugLabel.frame.size.width,
                                           self.debugLabel.frame.size.height);
        return;
    }
    for (NSUInteger i = 1; i < self.screenLayers.count; i++)
        self.screenLayers[i].hidden = YES;
    self.metalLayer.hidden = NO;
    self.metalLayer.contentsGravity = kCAGravityResizeAspect;
    CGRect safe = self.view.safeAreaLayoutGuide.layoutFrame;
    double aspect = self.session.aspectRatio > 0 ? self.session.aspectRatio : 4.0 / 3.0;
    CGFloat w = safe.size.width, h = w / aspect;
    CGFloat maxH = safe.size.height * 0.62;
    if (h > maxH) { h = maxH; w = h * aspect; }
    self.metalLayer.frame = CGRectMake(safe.origin.x + (safe.size.width - w) / 2,
                                       safe.origin.y, w, h);
    self.metalLayer.drawableSize = CGSizeMake(MAX(2, w * UIScreen.mainScreen.nativeScale),
                                               MAX(2, h * UIScreen.mainScreen.nativeScale));
    [self.debugLabel sizeToFit];
    self.debugLabel.frame = CGRectMake(safe.origin.x + 6, safe.origin.y + 4,
                                       self.debugLabel.frame.size.width,
                                       self.debugLabel.frame.size.height);
}

- (void)startSession {
    self.session = [[MKLibretroSession alloc] initWithSystem:self.system gameURL:self.gameURL];
    __weak typeof(self) weakSelf = self;
    self.session.onFrame = ^(NSData *bgra, NSUInteger w, NSUInteger h) {
        [weakSelf presentFrame:bgra width:w height:h];
    };
    self.session.onAudio = ^(NSData *pcm, NSUInteger frames) {
        [weakSelf enqueueAudio:pcm];
    };
    NSError *error = nil;
    if (![self.session startWithError:&error]) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:NSLocalizedString(@"retro.loadFailed", nil)
            message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.ok", nil)
            style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [weakSelf dismissViewControllerAnimated:YES completion:nil];
            }]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    [self loadCheats];
    [self rebindControllers];
    [self becomeFirstResponder];
    [self.view setNeedsLayout];
}

- (void)ensureScreenLayers:(NSUInteger)count {
    if (!self.screenLayers)
        self.screenLayers = [NSMutableArray arrayWithObject:self.metalLayer];
    while (self.screenLayers.count < count) {
        CAMetalLayer *layer = [CAMetalLayer layer];
        layer.device = self.device;
        layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
        layer.magnificationFilter = self.metalLayer.magnificationFilter;
        [self.view.layer insertSublayer:layer above:self.metalLayer];
        [self.screenLayers addObject:layer];
    }
}

/// Full console frame size for scaling skin inputFrame crops (Delta
/// inputFrames are in console pixels). Variable-resolution systems
/// use their common size; a missing inputFrame means the whole frame.
- (CGSize)consoleFrameSize {
    NSDictionary<NSString *, NSValue *> *sizes = @{
        @"gb": [NSValue valueWithCGSize:CGSizeMake(160, 144)],
        @"gbc": [NSValue valueWithCGSize:CGSizeMake(160, 144)],
        @"gba": [NSValue valueWithCGSize:CGSizeMake(240, 160)],
        @"nes": [NSValue valueWithCGSize:CGSizeMake(256, 240)],
        @"snes": [NSValue valueWithCGSize:CGSizeMake(256, 224)],
        @"n64": [NSValue valueWithCGSize:CGSizeMake(256, 224)],
        @"nds": [NSValue valueWithCGSize:CGSizeMake(256, 384)],
        @"psx": [NSValue valueWithCGSize:CGSizeMake(320, 240)],
        @"psp": [NSValue valueWithCGSize:CGSizeMake(480, 272)],
        @"gc": [NSValue valueWithCGSize:CGSizeMake(640, 480)],
        @"wii": [NSValue valueWithCGSize:CGSizeMake(640, 480)],
        @"ps2": [NSValue valueWithCGSize:CGSizeMake(640, 448)],
    };
    NSValue *size = sizes[self.system.identifier];
    return size ? size.CGSizeValue : CGSizeZero;
}

- (void)presentFrame:(NSData *)bgra width:(NSUInteger)w height:(NSUInteger)h {
    if (w == 0 || h == 0 || w > 8192 || h > 8192 ||
        bgra.length < w * h * 4) return;
    NSTimeInterval now = CACurrentMediaTime();
    if (self.lastFrameTime > 0) {
        double instant = 1.0 / MAX(0.001, now - self.lastFrameTime);
        self.measuredFPS = self.measuredFPS * 0.9 + instant * 0.1;
    }
    self.lastFrameTime = now;
    if (!self.texture || self.textureWidth != w || self.textureHeight != h) {
        MTLTextureDescriptor *desc = [MTLTextureDescriptor
            texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
            width:w height:h mipmapped:NO];
        desc.usage = MTLTextureUsageShaderRead;
        self.texture = [self.device newTextureWithDescriptor:desc];
        self.textureWidth = w; self.textureHeight = h;
    }
    [self.texture replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0
                      withBytes:bgra.bytes bytesPerRow:w * 4];
    NSArray<MKSkinScreen *> *skinScreens =
        self.skinView.representation.screens;
    if (skinScreens.count) {
        // One drawable per skin screen, blitting its inputFrame crop
        // at native resolution; the layer frame (outputFrame) scales.
        [self ensureScreenLayers:skinScreens.count];
        CGSize console = [self consoleFrameSize];
        for (NSUInteger i = 0; i < skinScreens.count; i++) {
            CGRect input = skinScreens[i].inputFrame;
            NSUInteger originX = 0, originY = 0, cropW = w, cropH = h;
            if (!CGRectIsNull(input) && console.width > 0) {
                originX = (NSUInteger)MAX(0, input.origin.x / console.width * w);
                originY = (NSUInteger)MAX(0, input.origin.y / console.height * h);
                cropW = (NSUInteger)MAX(1, input.size.width / console.width * w);
                cropH = (NSUInteger)MAX(1, input.size.height / console.height * h);
                if (originX + cropW > w) cropW = w - originX;
                if (originY + cropH > h) cropH = h - originY;
            }
            CAMetalLayer *layer = self.screenLayers[i];
            if (!CGSizeEqualToSize(layer.drawableSize,
                                   CGSizeMake(cropW, cropH)))
                layer.drawableSize = CGSizeMake(cropW, cropH);
            id<CAMetalDrawable> drawable = [layer nextDrawable];
            if (!drawable) continue;
            id<MTLCommandBuffer> buffer = [self.queue commandBuffer];
            id<MTLBlitCommandEncoder> blit = [buffer blitCommandEncoder];
            [blit copyFromTexture:self.texture sourceSlice:0 sourceLevel:0
                     sourceOrigin:MTLOriginMake(originX, originY, 0)
                       sourceSize:MTLSizeMake(
                           MIN(cropW, drawable.texture.width),
                           MIN(cropH, drawable.texture.height), 1)
                        toTexture:drawable.texture destinationSlice:0
                 destinationLevel:0
                destinationOrigin:MTLOriginMake(0, 0, 0)];
            [blit endEncoding];
            [buffer presentDrawable:drawable];
            [buffer commit];
        }
    } else {
        id<CAMetalDrawable> drawable = [self.metalLayer nextDrawable];
        if (!drawable) return;
        id<MTLCommandBuffer> buffer = [self.queue commandBuffer];
        id<MTLBlitCommandEncoder> blit = [buffer blitCommandEncoder];
        // Blit source must fit the drawable (small window + large frame).
        NSUInteger copyW = MIN(w, drawable.texture.width);
        NSUInteger copyH = MIN(h, drawable.texture.height);
        [blit copyFromTexture:self.texture sourceSlice:0 sourceLevel:0
                 sourceOrigin:MTLOriginMake(0, 0, 0)
                   sourceSize:MTLSizeMake(copyW, copyH, 1)
                    toTexture:drawable.texture destinationSlice:0
             destinationLevel:0
            destinationOrigin:MTLOriginMake(0, 0, 0)];
        [blit endEncoding];
        [buffer presentDrawable:drawable];
        [buffer commit];
    }
    if (!self.debugLabel.hidden) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self.debugLabel.text = [NSString stringWithFormat:@" %@  %.1f fps  %lux%lu  %.2fx ",
                self.system.displayName, self.measuredFPS,
                (unsigned long)w, (unsigned long)h, self.session.speedMultiplier];
            [self.view setNeedsLayout];
        });
    }
}

#pragma mark - Audio

- (void)startAudio {
    self.audioRing = [NSMutableData data];
    self.audioLock = [NSLock new];
    self.audioEngine = [AVAudioEngine new];
    AVAudioFormat *format = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatInt16
        sampleRate:48000 channels:2 interleaved:YES];
    __weak typeof(self) weakSelf = self;
    self.audioNode = [[AVAudioSourceNode alloc] initWithFormat:format
        renderBlock:^OSStatus(BOOL *isSilence, const AudioTimeStamp *ts,
                              AVAudioFrameCount frameCount, AudioBufferList *output) {
        (void)ts;
        NSUInteger needed = frameCount * 4;
        [weakSelf.audioLock lock];
        NSUInteger available = MIN(needed, weakSelf.audioRing.length);
        if (available) memcpy(output->mBuffers[0].mData, weakSelf.audioRing.bytes, available);
        if (available < needed)
            memset((uint8_t *)output->mBuffers[0].mData + available, 0, needed - available);
        [weakSelf.audioRing replaceBytesInRange:NSMakeRange(0, available)
                                      withBytes:NULL length:0];
        [weakSelf.audioLock unlock];
        *isSilence = available == 0;
        return noErr;
    }];
    [self.audioEngine attachNode:self.audioNode];
    [self.audioEngine connect:self.audioNode to:self.audioEngine.mainMixerNode format:format];
    [AVAudioSession.sharedInstance setCategory:AVAudioSessionCategoryPlayback error:nil];
    [AVAudioSession.sharedInstance setActive:YES error:nil];
    [self.audioEngine startAndReturnError:nil];
}

- (void)enqueueAudio:(NSData *)pcm {
    // Cores report their own sample rate; the common retro cores output
    // near 32-48 kHz. Resample linearly to 48 kHz when needed.
    double rate = self.session.sampleRate;
    if (!(rate >= 8000 && rate <= 192000)) rate = 48000;
    if (pcm.length < 4) return;
    NSData *out = pcm;
    if (fabs(rate - 48000) > 100) {
        NSUInteger inFrames = pcm.length / 4;
        NSUInteger outFrames = (NSUInteger)(inFrames * 48000.0 / rate);
        NSMutableData *resampled = [NSMutableData dataWithLength:outFrames * 4];
        const int16_t *in = pcm.bytes;
        int16_t *dst = resampled.mutableBytes;
        for (NSUInteger i = 0; i < outFrames; i++) {
            double pos = i * rate / 48000.0;
            NSUInteger j = MIN((NSUInteger)pos, inFrames - 1);
            dst[i*2] = in[j*2]; dst[i*2+1] = in[j*2+1];
        }
        out = resampled;
    }
    [self.audioLock lock];
    [self.audioRing appendData:out];
    if (self.audioRing.length > 48000 * 4 / 2) // cap latency at ~0.5 s
        [self.audioRing replaceBytesInRange:
            NSMakeRange(0, self.audioRing.length - 48000 * 4 / 2) withBytes:NULL length:0];
    [self.audioLock unlock];
}

#pragma mark - Controls

- (UIButton *)buttonWithTitle:(NSString *)title retroButton:(MKRetroButton)button
                        frame:(CGRect)frame {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = frame;
    b.autoresizingMask = UIViewAutoresizingFlexibleTopMargin |
                         UIViewAutoresizingFlexibleLeftMargin |
                         UIViewAutoresizingFlexibleRightMargin;
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    b.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
    b.layer.cornerRadius = frame.size.height / 2;
    b.layer.borderWidth = 1;
    b.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.35].CGColor;
    b.tag = button;
    [b addTarget:self action:@selector(buttonDown:) forControlEvents:UIControlEventTouchDown];
    [b addTarget:self action:@selector(buttonUp:)
        forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside |
                         UIControlEventTouchCancel];
    UILongPressGestureRecognizer *drag = [[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(buttonDragged:)];
    drag.minimumPressDuration = 0.6;
    [b addGestureRecognizer:drag];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(buttonDragged:)];
    pan.minimumNumberOfTouches = 2;
    [b addGestureRecognizer:pan];
    [self.view addSubview:b];
    // Title in the ID keeps duplicate retro buttons (GC/Wii Z vs ZR,
    // N64 C-buttons) independently positionable.
    [self registerLayoutControl:b
        controlID:[NSString stringWithFormat:@"%ld-%@", (long)button, title]];
    return b;
}
- (void)buttonDown:(UIButton *)sender {
    if (self.editingLayout) return;
    [self.touchButtons addObject:@(sender.tag)];
    [self refreshInput];
}
- (void)buttonUp:(UIButton *)sender {
    [self.touchButtons removeObject:@(sender.tag)];
    [self refreshInput];
}

#pragma mark - Controller layout editing (all libretro systems)

- (BOOL)layoutPortrait {
    CGSize size = self.view.bounds.size;
    if (size.width < 1) size = UIScreen.mainScreen.bounds.size;
    return size.height >= size.width;
}
- (void)registerLayoutControl:(UIView *)view controlID:(NSString *)controlID {
    if (!self.layoutControls) {
        self.layoutControls = [NSMutableDictionary dictionary];
        self.layoutDefaults = [NSMutableDictionary dictionary];
    }
    objc_setAssociatedObject(view, MKLayoutIDKey, controlID,
                             OBJC_ASSOCIATION_COPY_NONATOMIC);
    self.layoutControls[controlID] = view;
    self.layoutDefaults[controlID] = [NSValue valueWithCGPoint:view.center];
    CGSize size = UIScreen.mainScreen.bounds.size;
    CGPoint offset = [MKPrefs controlLayoutOffsetForSystem:self.system.identifier
                                                 controlID:controlID
                                                  portrait:size.height >= size.width];
    view.center = CGPointMake(view.center.x + offset.x * size.width,
                              view.center.y + offset.y * size.height);
}
- (void)saveLayoutForControl:(UIView *)view {
    NSString *controlID = objc_getAssociatedObject(view, MKLayoutIDKey);
    NSValue *def = self.layoutDefaults[controlID];
    if (!controlID || !def) return;
    CGSize size = self.view.bounds.size;
    if (size.width < 1 || size.height < 1) return;
    CGPoint d = def.CGPointValue;
    [MKPrefs setControlLayoutOffset:
        CGPointMake((view.center.x - d.x) / size.width,
                    (view.center.y - d.y) / size.height)
                          forSystem:self.system.identifier
                          controlID:controlID
                           portrait:[self layoutPortrait]];
}
- (void)resetControllerLayout {
    [MKPrefs resetControlLayoutForSystem:self.system.identifier
                                portrait:[self layoutPortrait]];
    for (NSString *controlID in self.layoutControls) {
        NSValue *def = self.layoutDefaults[controlID];
        if (def) self.layoutControls[controlID].center = def.CGPointValue;
    }
}
- (void)enterLayoutEditing {
    if (self.skinView) return; // skin frames are fixed
    self.editingLayout = YES;
    [self applyTouchVisibility];
    self.session.paused = YES;
    // Single-finger drag for every control while editing.
    for (UIView *view in self.layoutControls.allValues) {
        BOOL hasEditPan = NO;
        for (UIGestureRecognizer *g in view.gestureRecognizers)
            if (g.view == view && [g isKindOfClass:UIPanGestureRecognizer.class] &&
                ((UIPanGestureRecognizer *)g).minimumNumberOfTouches == 1 &&
                view.tag != 9001 && view.tag != 9002)
                hasEditPan = YES;
        if (!hasEditPan && view.tag != 9001 && view.tag != 9002) {
            UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
                initWithTarget:self action:@selector(editDragged:)];
            [view addGestureRecognizer:pan];
        }
    }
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
- (void)editDragged:(UIPanGestureRecognizer *)gesture {
    if (!self.editingLayout) return;
    UIView *view = gesture.view;
    CGPoint t = [gesture translationInView:self.view];
    view.center = CGPointMake(view.center.x + t.x, view.center.y + t.y);
    [gesture setTranslation:CGPointZero inView:self.view];
    if (gesture.state == UIGestureRecognizerStateEnded ||
        gesture.state == UIGestureRecognizerStateCancelled)
        [self saveLayoutForControl:view];
}
- (void)exitLayoutEditing {
    self.editingLayout = NO;
    [self applyTouchVisibility];
    [self.layoutEditBarView removeFromSuperview];
    self.layoutEditBarView = nil;
    self.session.paused = NO;
}
- (void)viewWillTransitionToSize:(CGSize)size
       withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    // Rebuild controls for the new orientation so per-orientation
    // saved offsets apply to the correct defaults.
    [coordinator animateAlongsideTransition:nil completion:^(__unused id ctx) {
        for (UIView *view in self.layoutControls.allValues)
            [view removeFromSuperview];
        self.layoutControls = nil;
        self.layoutDefaults = nil;
        [self buildControls];
        [self applySkinSelection];
        if (self.editingLayout) [self.view bringSubviewToFront:self.layoutEditBarView];
    }];
}

- (void)buildControls {
    // Per-system layouts matching the real hardware's button set and
    // arrangement (user directive 2026-12-18: no generic layout reuse).
    // GB/GBC: D-pad + B/A diagonal + SELECT/START, no shoulders.
    // GBA: same + L/R shoulders. NES: D-pad + B/A + SELECT/START.
    // SNES: D-pad + ABXY diamond + L/R + SELECT/START.
    // Later systems get their own: DS dual-screen+touch, N64 stick+C
    // buttons+Z, GC stick/C-stick/analog triggers, Wii Remote pointer,
    // Wii U GamePad dual screen, PSP stick+shapes, PS1/PS2 dual sticks
    // + shapes + L1/L2/R1/R2. 3DS keeps its own play screen.
    CGFloat W = UIScreen.mainScreen.bounds.size.width;
    CGFloat H = UIScreen.mainScreen.bounds.size.height;
    CGFloat base = H - 210;
    NSString *sys = self.system.identifier;
    BOOL diamond = [sys isEqualToString:@"snes"] || [sys isEqualToString:@"nds"];
    BOOL playstation = [sys isEqualToString:@"psx"] || [sys isEqualToString:@"ps2"] ||
                       [sys isEqualToString:@"psp"];
    BOOL gamecube = [sys isEqualToString:@"gc"];
    BOOL wii = [sys isEqualToString:@"wii"] || [sys isEqualToString:@"wiiu"];
    BOOL n64 = [sys isEqualToString:@"n64"];
    BOOL shoulders = diamond || [sys isEqualToString:@"gba"] || playstation ||
                     gamecube || wii || n64;
    // D-pad (all stage-1 systems)
    [self buttonWithTitle:@"▲" retroButton:MKRetroButtonUp frame:CGRectMake(70, base, 52, 52)];
    [self buttonWithTitle:@"▼" retroButton:MKRetroButtonDown frame:CGRectMake(70, base + 104, 52, 52)];
    [self buttonWithTitle:@"◀" retroButton:MKRetroButtonLeft frame:CGRectMake(18, base + 52, 52, 52)];
    [self buttonWithTitle:@"▶" retroButton:MKRetroButtonRight frame:CGRectMake(122, base + 52, 52, 52)];
    if (playstation) {
        // DualShock/DualSense + PSP: triangle/circle/cross/square diamond,
        // dual analog sticks (PSP: one stick), L1/R1 (+L2/R2 on PS1/PS2).
        [self buttonWithTitle:@"△" retroButton:MKRetroButtonX frame:CGRectMake(W - 122, base, 52, 52)];
        [self buttonWithTitle:@"□" retroButton:MKRetroButtonY frame:CGRectMake(W - 174, base + 52, 52, 52)];
        [self buttonWithTitle:@"○" retroButton:MKRetroButtonA frame:CGRectMake(W - 70, base + 52, 52, 52)];
        [self buttonWithTitle:@"×" retroButton:MKRetroButtonB frame:CGRectMake(W - 122, base + 104, 52, 52)];
        [self stickAtCenter:CGPointMake(96, base + 196) rightStick:NO];
        if (![sys isEqualToString:@"psp"])
            [self stickAtCenter:CGPointMake(W - 96, base + 196) rightStick:YES];
        if ([sys isEqualToString:@"ps2"]) {
            // DualShock 2 stick clicks (L3/R3), beside each stick.
            [self buttonWithTitle:@"L3" retroButton:MKRetroButtonL3
                            frame:CGRectMake(18, base + 150, 48, 36)];
            [self buttonWithTitle:@"R3" retroButton:MKRetroButtonR3
                            frame:CGRectMake(W - 66, base + 150, 48, 36)];
        }
    } else if (n64) {
        // N64: analog stick left-center, A/B, C-button diamond, Z trigger.
        [self stickAtCenter:CGPointMake(96, base + 120) rightStick:NO];
        [self buttonWithTitle:@"B" retroButton:MKRetroButtonB frame:CGRectMake(W - 170, base + 96, 54, 54)];
        [self buttonWithTitle:@"A" retroButton:MKRetroButtonA frame:CGRectMake(W - 104, base + 130, 60, 60)];
        [self buttonWithTitle:@"C▲" retroButton:MKRetroButtonX frame:CGRectMake(W - 96, base, 44, 44)];
        [self buttonWithTitle:@"C◀" retroButton:MKRetroButtonY frame:CGRectMake(W - 142, base + 44, 44, 44)];
        [self buttonWithTitle:@"C▶" retroButton:MKRetroButtonR2 frame:CGRectMake(W - 52, base + 44, 44, 44)];
        [self buttonWithTitle:@"C▼" retroButton:MKRetroButtonL2 frame:CGRectMake(W - 96, base + 88, 44, 44)];
        [self buttonWithTitle:@"Z" retroButton:MKRetroButtonL3
                        frame:CGRectMake(W/2 - 30, base - 56, 60, 40)];
    } else if (gamecube) {
        // GameCube: big A, kidney B/X/Y, C-stick, analog L/R + Z.
        [self stickAtCenter:CGPointMake(96, base + 60) rightStick:NO];
        [self buttonWithTitle:@"A" retroButton:MKRetroButtonA frame:CGRectMake(W - 118, base + 44, 72, 72)];
        [self buttonWithTitle:@"B" retroButton:MKRetroButtonB frame:CGRectMake(W - 178, base + 92, 48, 48)];
        [self buttonWithTitle:@"X" retroButton:MKRetroButtonX frame:CGRectMake(W - 52, base + 40, 48, 48)];
        [self buttonWithTitle:@"Y" retroButton:MKRetroButtonY frame:CGRectMake(W - 122, base - 6, 48, 48)];
        [self stickAtCenter:CGPointMake(W - 96, base + 190) rightStick:YES];
        [self buttonWithTitle:@"Z" retroButton:MKRetroButtonR2
                        frame:CGRectMake(W - 82, base - 104, 64, 36)];
    } else if (wii) {
        // Wii Remote (+Nunchuk stick) / Wii U GamePad ABXY.
        [self stickAtCenter:CGPointMake(96, base + 150) rightStick:NO];
        [self buttonWithTitle:@"A" retroButton:MKRetroButtonA frame:CGRectMake(W - 110, base + 20, 64, 64)];
        [self buttonWithTitle:@"B" retroButton:MKRetroButtonB frame:CGRectMake(W - 176, base + 84, 52, 52)];
        [self buttonWithTitle:@"1" retroButton:MKRetroButtonY frame:CGRectMake(W - 120, base + 130, 48, 48)];
        [self buttonWithTitle:@"2" retroButton:MKRetroButtonX frame:CGRectMake(W - 64, base + 130, 48, 48)];
        [self buttonWithTitle:@"+" retroButton:MKRetroButtonStart
                        frame:CGRectMake(W/2 + 20, H - 52, 90, 36)];
        [self buttonWithTitle:@"−" retroButton:MKRetroButtonSelect
                        frame:CGRectMake(W/2 - 110, H - 52, 90, 36)];
    } else if (diamond) {
        [self buttonWithTitle:@"X" retroButton:MKRetroButtonX frame:CGRectMake(W - 122, base, 52, 52)];
        [self buttonWithTitle:@"Y" retroButton:MKRetroButtonY frame:CGRectMake(W - 174, base + 52, 52, 52)];
        [self buttonWithTitle:@"A" retroButton:MKRetroButtonA frame:CGRectMake(W - 70, base + 52, 52, 52)];
        [self buttonWithTitle:@"B" retroButton:MKRetroButtonB frame:CGRectMake(W - 122, base + 104, 52, 52)];
    } else {
        // GB/GBC/GBA/NES: B lower-left, A upper-right diagonal pair.
        [self buttonWithTitle:@"B" retroButton:MKRetroButtonB frame:CGRectMake(W - 150, base + 84, 60, 60)];
        [self buttonWithTitle:@"A" retroButton:MKRetroButtonA frame:CGRectMake(W - 78, base + 36, 60, 60)];
    }
    if (shoulders) {
        NSString *lTitle = playstation ? @"L1" : @"L";
        NSString *rTitle = playstation ? @"R1" : @"R";
        [self buttonWithTitle:lTitle retroButton:MKRetroButtonL frame:CGRectMake(18, base - 56, 64, 40)];
        [self buttonWithTitle:rTitle retroButton:MKRetroButtonR frame:CGRectMake(W - 82, base - 56, 64, 40)];
        if ([sys isEqualToString:@"psx"] || [sys isEqualToString:@"ps2"] || wii) {
            [self buttonWithTitle:playstation ? @"L2" : @"ZL" retroButton:MKRetroButtonL2
                            frame:CGRectMake(18, base - 104, 64, 40)];
            [self buttonWithTitle:playstation ? @"R2" : @"ZR" retroButton:MKRetroButtonR2
                            frame:CGRectMake(W - 82, base - 104, 64, 40)];
        }
    }
    if (!wii) {
        [self buttonWithTitle:[sys isEqualToString:@"psp"] ? @"SELECT" : @"SELECT"
                    retroButton:MKRetroButtonSelect
                        frame:CGRectMake(W/2 - 110, H - 52, 90, 36)];
        [self buttonWithTitle:@"START" retroButton:MKRetroButtonStart
                        frame:CGRectMake(W/2 + 20, H - 52, 90, 36)];
    }
    UIButton *menu = [UIButton buttonWithType:UIButtonTypeSystem];
    menu.frame = CGRectMake(W/2 - 24, H - 108, 48, 44);
    menu.accessibilityLabel = NSLocalizedString(@"play.menu", nil);
    menu.autoresizingMask = UIViewAutoresizingFlexibleTopMargin |
                            UIViewAutoresizingFlexibleLeftMargin |
                            UIViewAutoresizingFlexibleRightMargin;
    [menu setImage:[UIImage systemImageNamed:@"line.3.horizontal"] forState:UIControlStateNormal];
    menu.tintColor = UIColor.whiteColor;
    [menu addTarget:self action:@selector(showMenu) forControlEvents:UIControlEventTouchUpInside];
    UILongPressGestureRecognizer *menuDrag = [[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(buttonDragged:)];
    menuDrag.minimumPressDuration = 0.6;
    [menu addGestureRecognizer:menuDrag];
    [self.view addSubview:menu];
    self.menuButton = menu;
    [self registerLayoutControl:menu controlID:@"menu"];
    [self applyTouchVisibility];
}


- (void)stickAtCenter:(CGPoint)center rightStick:(BOOL)right {
    UIView *baseView = [[UIView alloc] initWithFrame:
        CGRectMake(center.x - 55, center.y - 55, 110, 110)];
    baseView.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
    baseView.layer.cornerRadius = 55;
    baseView.layer.borderWidth = 1;
    baseView.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.3].CGColor;
    baseView.tag = right ? 9002 : 9001;
    UIView *knob = [[UIView alloc] initWithFrame:CGRectMake(35, 35, 40, 40)];
    knob.backgroundColor = [UIColor colorWithWhite:1 alpha:0.25];
    knob.layer.cornerRadius = 20;
    knob.userInteractionEnabled = NO;
    [baseView addSubview:knob];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(stickPanned:)];
    [baseView addGestureRecognizer:pan];
    UILongPressGestureRecognizer *drag = [[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(buttonDragged:)];
    drag.minimumPressDuration = 0.6;
    [baseView addGestureRecognizer:drag];
    [self.view addSubview:baseView];
    [self registerLayoutControl:baseView
                      controlID:right ? @"stickR" : @"stickL"];
}
- (void)stickPanned:(UIPanGestureRecognizer *)gesture {
    UIView *baseView = gesture.view;
    if (self.editingLayout) {
        CGPoint t = [gesture translationInView:self.view];
        baseView.center = CGPointMake(baseView.center.x + t.x,
                                      baseView.center.y + t.y);
        [gesture setTranslation:CGPointZero inView:self.view];
        if (gesture.state == UIGestureRecognizerStateEnded ||
            gesture.state == UIGestureRecognizerStateCancelled)
            [self saveLayoutForControl:baseView];
        return;
    }
    UIView *knob = baseView.subviews.firstObject;
    CGPoint t = [gesture translationInView:baseView];
    CGFloat maxOffset = 35;
    CGFloat len = hypot(t.x, t.y);
    if (len > maxOffset) { t.x *= maxOffset / len; t.y *= maxOffset / len; }
    if (gesture.state == UIGestureRecognizerStateEnded ||
        gesture.state == UIGestureRecognizerStateCancelled) {
        knob.center = CGPointMake(55, 55);
        if (baseView.tag == 9002) self.touchAnalogRight = CGPointZero;
        else self.touchAnalogLeft = CGPointZero;
        [self refreshAnalog];
        return;
    }
    knob.center = CGPointMake(55 + t.x, 55 + t.y);
    CGPoint stick = CGPointMake(t.x / maxOffset, t.y / maxOffset);
    if (baseView.tag == 9002) self.touchAnalogRight = stick;
    else self.touchAnalogLeft = stick;
    [self refreshAnalog];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self updatePointer:touches pressed:YES];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self updatePointer:touches pressed:YES];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self.session setPointerX:0 y:0 pressed:NO];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self.session setPointerX:0 y:0 pressed:NO];
}
- (void)updatePointer:(NSSet<UITouch *> *)touches pressed:(BOOL)pressed {
    if (self.skinView) return; // skin touchscreen item handles it
    if (![self.system.identifier isEqualToString:@"nds"]) return;
    UITouch *touch = touches.anyObject;
    CGPoint point = [touch locationInView:self.view];
    CGRect frame = self.metalLayer.frame;
    if (!CGRectContainsPoint(frame, point)) return;
    float x = (float)((point.x - frame.origin.x) / frame.size.width) * 2 - 1;
    float y = (float)((point.y - frame.origin.y) / frame.size.height) * 2 - 1;
    [self.session setPointerX:x y:y pressed:pressed];
}

#pragma mark - External controllers, keyboard, input aggregation

// Every input source (touch, keyboard, each gamepad) keeps its own
// held set; the session only ever sees the union per player, so
// releasing one source cannot clear a button another source holds,
// and disconnect/background clears exactly that source. Offline,
// gamepads in connect order are Player 1 and Player 2 (further
// pads are ignored); in netplay every local source merges into the
// local player (host = P1, joiner = P2) and the peer drives the
// other port.

- (NSString *)controllerKey:(GCController *)controller {
    return [NSString stringWithFormat:@"%p", controller];
}

- (void)setupInput {
    self.controllers = [NSMutableArray array];
    self.controllerButtonStates = [NSMutableDictionary dictionary];
    self.controllerAnalogStates = [NSMutableDictionary dictionary];
    self.touchButtons = [NSMutableSet set];
    self.skinButtons = [NSMutableSet set];
    self.keyboardKeys = [NSMutableSet set];
    self.appliedButtons = @[[NSMutableSet set], [NSMutableSet set]].mutableCopy;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(controllerConnected:)
        name:GCControllerDidConnectNotification object:nil];
    [center addObserver:self selector:@selector(controllerDisconnected:)
        name:GCControllerDidDisconnectNotification object:nil];
    [center addObserver:self selector:@selector(clearAllInputSources)
        name:UIApplicationWillResignActiveNotification object:nil];
    for (GCController *controller in GCController.controllers)
        [self addController:controller];
    [self applyTouchVisibility];
}

- (void)addController:(GCController *)controller {
    if (!controller.extendedGamepad ||
        [self.controllers containsObject:controller]) return;
    [self.controllers addObject:controller];
    [self bindController:controller];
    [self snapshotController:controller];
    [self applyTouchVisibility];
}

- (void)bindController:(GCController *)controller {
    GCExtendedGamepad *pad = controller.extendedGamepad;
    if (!pad) return;
    __weak typeof(self) weakSelf = self;
    __weak GCController *weakController = controller;
    pad.valueChangedHandler =
        ^(GCExtendedGamepad *gamepad, GCControllerElement *element) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (weakController)
                    [weakSelf snapshotController:weakController];
            });
        };
}

- (void)rebindControllers {
    // The mapping screen's listening handlers replace these;
    // restore them (and resnapshot) when it closes.
    for (GCController *controller in self.controllers) {
        [self bindController:controller];
        [self snapshotController:controller];
    }
    [self refreshInput];
}

- (void)controllerConnected:(NSNotification *)note {
    [self addController:note.object];
}

- (void)controllerDisconnected:(NSNotification *)note {
    GCController *controller = note.object;
    NSString *key = [self controllerKey:controller];
    [self.controllers removeObject:controller];
    [self.controllerButtonStates removeObjectForKey:key];
    [self.controllerAnalogStates removeObjectForKey:key];
    controller.extendedGamepad.valueChangedHandler = nil;
    // Remaining pads shift up (the next pad becomes Player 1).
    [self refreshInput];
    [self applyTouchVisibility];
}

- (void)applyTouchVisibility {
    // Touch controls hide while any external pad is connected
    // (the menu button stays); layout editing always shows them.
    BOOL hide = self.controllers.count > 0 && !self.editingLayout;
    for (NSString *controlID in self.layoutControls) {
        if ([controlID isEqualToString:@"menu"]) continue;
        self.layoutControls[controlID].hidden = hide;
    }
    if (hide) {
        [self.touchButtons removeAllObjects];
        self.touchAnalogLeft = CGPointZero;
        self.touchAnalogRight = CGPointZero;
        [self refreshInput];
    }
}

- (NSDictionary<NSString *, GCControllerButtonInput *> *)
    gamepadInputs:(GCExtendedGamepad *)pad {
    NSMutableDictionary *inputs = [@{
        @"A": pad.buttonA, @"B": pad.buttonB,
        @"X": pad.buttonX, @"Y": pad.buttonY,
        @"L": pad.leftShoulder, @"R": pad.rightShoulder,
        @"ZL": pad.leftTrigger, @"ZR": pad.rightTrigger,
        @"dpadUp": pad.dpad.up, @"dpadDown": pad.dpad.down,
        @"dpadLeft": pad.dpad.left, @"dpadRight": pad.dpad.right,
    } mutableCopy];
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
    NSString *system = self.system.identifier;
    NSMutableSet<NSNumber *> *pressed = [NSMutableSet set];
    NSDictionary<NSString *, GCControllerButtonInput *> *inputs =
        [self gamepadInputs:pad];
    for (NSString *inputID in inputs) {
        if (!inputs[inputID].pressed) continue;
        NSInteger target = [MKPrefs targetForInput:inputID system:system
                                              kind:MKInputKindController];
        target = [MKPrefs swappedTarget:target system:system];
        if (target >= 0) [pressed addObject:@(target)];
    }
    // Stick directions as digital inputs (firm push, 0.5).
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
            NSInteger target = [MKPrefs targetForInput:inputID system:system
                                                  kind:MKInputKindController];
            target = [MKPrefs swappedTarget:target system:system];
            if (target >= 0) [pressed addObject:@(target)];
        }
    }
    self.controllerButtonStates[key] = pressed;
    BOOL swap = [MKPrefs stickSwapForSystem:system];
    CGPoint left = CGPointMake(pad.leftThumbstick.xAxis.value,
                               -pad.leftThumbstick.yAxis.value);
    CGPoint right = CGPointMake(pad.rightThumbstick.xAxis.value,
                                -pad.rightThumbstick.yAxis.value);
    self.controllerAnalogStates[key] = @[
        [NSValue valueWithCGPoint:swap ? right : left],
        [NSValue valueWithCGPoint:swap ? left : right]];
    [self refreshInput];
}

- (NSInteger)playerForControllerAtIndex:(NSUInteger)index {
    if (self.session.netplayActive) return self.session.localPlayerIndex;
    return index == 0 ? 0 : index == 1 ? 1 : -1;
}

- (void)refreshInput {
    if (!self.session) return;
    NSMutableArray<NSMutableSet<NSNumber *> *> *unionSets =
        @[[NSMutableSet set], [NSMutableSet set]].mutableCopy;
    NSInteger local = self.session.localPlayerIndex;
    for (NSNumber *button in self.touchButtons) {
        NSInteger target = [MKPrefs touchTargetForSlot:button.integerValue
                                                system:self.system.identifier];
        if (target >= 0)
            [unionSets[(NSUInteger)local] addObject:
                @([self mappedButton:(MKRetroButton)target])];
    }
    [unionSets[(NSUInteger)local] unionSet:self.skinButtons ?: [NSSet set]];
    for (NSString *keyID in self.keyboardKeys) {
        NSInteger target = [MKPrefs targetForInput:keyID
                                            system:self.system.identifier
                                              kind:MKInputKindKeyboard];
        target = [MKPrefs swappedTarget:target system:self.system.identifier];
        if (target >= 0) [unionSets[(NSUInteger)local] addObject:@(target)];
    }
    [self.controllers enumerateObjectsUsingBlock:
        ^(GCController *controller, NSUInteger index, BOOL *stop) {
            NSInteger player = [self playerForControllerAtIndex:index];
            if (player < 0) return;
            NSSet *buttons =
                self.controllerButtonStates[[self controllerKey:controller]];
            [unionSets[(NSUInteger)player] unionSet:buttons ?: [NSSet set]];
        }];
    for (NSInteger player = 0; player < 2; player++) {
        NSMutableSet<NSNumber *> *applied =
            self.appliedButtons[(NSUInteger)player];
        NSSet<NSNumber *> *now = unionSets[(NSUInteger)player];
        for (NSNumber *button in now)
            if (![applied containsObject:button])
                [self.session setButton:(MKRetroButton)button.integerValue
                                pressed:YES player:player];
        for (NSNumber *button in applied)
            if (![now containsObject:button])
                [self.session setButton:(MKRetroButton)button.integerValue
                                pressed:NO player:player];
        self.appliedButtons[(NSUInteger)player] = [now mutableCopy];
    }
    [self refreshAnalog];
}

- (void)refreshAnalog {
    if (!self.session) return;
    // Per player/stick: the connected pad with the largest
    // deflection wins; the touch stick is the local fallback.
    for (NSInteger player = 0; player < 2; player++) {
        CGPoint best[2] = {CGPointZero, CGPointZero};
        for (NSUInteger index = 0; index < self.controllers.count; index++) {
            if ([self playerForControllerAtIndex:index] != player) continue;
            GCController *controller = self.controllers[index];
            NSArray<NSValue *> *analog =
                self.controllerAnalogStates[[self controllerKey:controller]];
            for (int stick = 0; stick < 2; stick++) {
                CGPoint point = analog[(NSUInteger)stick].CGPointValue;
                if (hypot(point.x, point.y) >
                    hypot(best[stick].x, best[stick].y))
                    best[stick] = point;
            }
        }
        if (player == self.session.localPlayerIndex) {
            // Skin stick wins over the built-in touch stick (the
            // built-in controls are hidden while a skin is active).
            CGPoint localLeft = hypot(self.skinAnalogLeft.x,
                                      self.skinAnalogLeft.y) >= 0.05
                ? self.skinAnalogLeft : self.touchAnalogLeft;
            CGPoint localRight = hypot(self.skinAnalogRight.x,
                                       self.skinAnalogRight.y) >= 0.05
                ? self.skinAnalogRight : self.touchAnalogRight;
            if (hypot(best[0].x, best[0].y) < 0.05) best[0] = localLeft;
            if (hypot(best[1].x, best[1].y) < 0.05) best[1] = localRight;
        }
        [self.session setAnalogX:(float)best[0].x y:(float)best[0].y
                      rightStick:NO player:player];
        [self.session setAnalogX:(float)best[1].x y:(float)best[1].y
                      rightStick:YES player:player];
    }
}

- (void)clearAllInputSources {
    [self.touchButtons removeAllObjects];
    [self.skinButtons removeAllObjects];
    self.skinAnalogLeft = CGPointZero;
    self.skinAnalogRight = CGPointZero;
    [self.keyboardKeys removeAllObjects];
    [self.controllerButtonStates removeAllObjects];
    [self.controllerAnalogStates removeAllObjects];
    self.touchAnalogLeft = CGPointZero;
    self.touchAnalogRight = CGPointZero;
    [self.session clearAllInput];
    self.appliedButtons = @[[NSMutableSet set], [NSMutableSet set]].mutableCopy;
    [self.session setPointerX:0 y:0 pressed:NO];
}

- (void)showButtonMapping:(MKButtonMappingMode)mode {
    [self clearAllInputSources];
    self.session.paused = YES;
    MKButtonMappingViewController *mapping =
        [[MKButtonMappingViewController alloc]
            initWithMode:mode
            systemIdentifier:self.system.identifier
                 displayName:self.system.displayName];
    __weak typeof(self) weakSelf = self;
    mapping.onFinish = ^{
        [weakSelf rebindControllers];
        weakSelf.session.paused = NO;
        [weakSelf becomeFirstResponder];
    };
    UINavigationController *nav =
        [[UINavigationController alloc] initWithRootViewController:mapping];
    [self presentViewController:nav animated:YES completion:^{
        nav.presentationController.delegate = mapping;
    }];
}

#pragma mark - Menu

- (void)showMenu {
    [self clearAllInputSources];
    self.session.paused = YES;
    __weak typeof(self) weakSelf = self;
    BOOL netplay = self.session.netplayActive;
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:self.system.displayName
        message:netplay ? NSLocalizedString(@"retro.netplayActive", nil) : nil
        preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.resume", nil)
        style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *a) {
            weakSelf.session.paused = NO;
        }]];
    for (NSInteger slot = 1; !netplay && slot <= 5; slot++) {
        NSString *saveTitle = [NSString stringWithFormat:
            NSLocalizedString(@"retro.saveSlot", nil), (long)slot];
        [menu addAction:[UIAlertAction actionWithTitle:saveTitle
            style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                NSError *e = nil;
                [weakSelf.session saveStateToSlot:slot error:&e];
                weakSelf.session.paused = NO;
            }]];
        if ([self.session stateExistsForSlot:slot]) {
            NSString *loadTitle = [NSString stringWithFormat:
                NSLocalizedString(@"retro.loadSlot", nil), (long)slot];
            [menu addAction:[UIAlertAction actionWithTitle:loadTitle
                style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                    NSError *e = nil;
                    [weakSelf.session loadStateFromSlot:slot error:&e];
                    weakSelf.session.paused = NO;
                }]];
        }
    }
    for (NSNumber *speed in netplay ? @[] : @[@0.5, @1.0, @2.0, @3.0, @5.0]) {
        NSString *title = [NSString stringWithFormat:
            NSLocalizedString(@"retro.speed", nil), speed.doubleValue];
        [menu addAction:[UIAlertAction actionWithTitle:title
            style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                weakSelf.session.speedMultiplier = speed.doubleValue;
                weakSelf.session.paused = NO;
            }]];
    }
    if (!netplay)
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.cheats", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            if (weakSelf.system.isPS2) {
                // ARMSX2's retro_cheat_set is a no-op upstream; PS2
                // cheats are .pnach files the core loads itself from
                // Documents/Systems/ps2/system/pcsx2/cheats/. Say so
                // instead of showing a .cht UI that would do nothing.
                UIAlertController *note = [UIAlertController
                    alertControllerWithTitle:NSLocalizedString(@"retro.cheats", nil)
                    message:NSLocalizedString(@"retro.ps2Cheats", nil)
                    preferredStyle:UIAlertControllerStyleAlert];
                [note addAction:[UIAlertAction
                    actionWithTitle:NSLocalizedString(@"common.ok", nil)
                    style:UIAlertActionStyleDefault
                    handler:^(__unused UIAlertAction *act) {
                        weakSelf.session.paused = NO;
                    }]];
                [weakSelf presentViewController:note animated:YES completion:nil];
            } else {
                [weakSelf showCheats];
            }
        }]];
    [menu addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"mapping.touch.title", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [weakSelf showButtonMapping:MKButtonMappingModeTouch];
        }]];
    [menu addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"mapping.controller.title", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [weakSelf showButtonMapping:MKButtonMappingModeController];
        }]];
    [menu addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"mapping.keyboard.title", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [weakSelf showButtonMapping:MKButtonMappingModeKeyboard];
        }]];
    if ([MKPrefs systemSupportsSwapAB:self.system.identifier]) {
        NSString *swapTitle = [NSString stringWithFormat:@"%@%@",
            [MKPrefs swapABForSystem:self.system.identifier] ? @"✓ " : @"　",
            NSLocalizedString(@"retro.swapAB", nil)];
        [menu addAction:[UIAlertAction actionWithTitle:swapTitle
            style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [MKPrefs setSwapAB:![MKPrefs swapABForSystem:weakSelf.system.identifier]
                         forSystem:weakSelf.system.identifier];
                [weakSelf refreshInput];
                weakSelf.session.paused = NO;
            }]];
    }
    // Lockstep netplay only where it can actually work (real Player-2
    // port + deterministic interpreter: NES/SNES/N64/PS1). Offering it
    // on single-player systems (GB/DS/PSP...), GC/Wii, or PS2 would be
    // a control that does nothing or desyncs; those systems use their
    // native online settings instead (Settings > By System > Online).
    if (!netplay && [MKLibretroSession
            netplaySupportedForSystemIdentifier:self.system.identifier]) {
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.netplayHost", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [weakSelf restartWithNetplayHost:YES address:nil];
        }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.netplayJoin", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            UIAlertController *prompt = [UIAlertController
                alertControllerWithTitle:NSLocalizedString(@"retro.netplayJoin", nil)
                message:NSLocalizedString(@"retro.netplayAddress", nil)
                preferredStyle:UIAlertControllerStyleAlert];
            [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) {
                field.placeholder = @"192.168.1.10";
                field.text = [NSUserDefaults.standardUserDefaults
                    stringForKey:@"MKNetplayLastAddress"];
                field.keyboardType = UIKeyboardTypeURL;
                field.autocapitalizationType = UITextAutocapitalizationTypeNone;
                field.autocorrectionType = UITextAutocorrectionTypeNo;
            }];
            [prompt addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.ok", nil)
                style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
                    NSString *address = [prompt.textFields.firstObject.text
                        stringByTrimmingCharactersInSet:
                            NSCharacterSet.whitespaceAndNewlineCharacterSet];
                    if (!address.length) {
                        weakSelf.session.paused = NO;
                        return;
                    }
                    [NSUserDefaults.standardUserDefaults setObject:address
                        forKey:@"MKNetplayLastAddress"];
                    [weakSelf restartWithNetplayHost:NO address:address];
                }]];
            [prompt addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *act) {
                    weakSelf.session.paused = NO;
                }]];
            [weakSelf presentViewController:prompt animated:YES completion:nil];
        }]];
    } // netplay-supported systems
    if (!netplay && self.session.discCount > 1) {
        for (NSUInteger disc = 0; disc < self.session.discCount; disc++) {
            NSString *title = [NSString stringWithFormat:
                NSLocalizedString(@"retro.discSwap", nil), (unsigned long)disc + 1];
            if (disc == self.session.currentDisc) title = [@"✓ " stringByAppendingString:title];
            [menu addAction:[UIAlertAction actionWithTitle:title
                style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                    [weakSelf.session swapToDisc:disc];
                    weakSelf.session.paused = NO;
                }]];
        }
    }
    if (!netplay && !self.system.isPS2) {
    [menu addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(weakSelf.session.rewindEnabled
            ? @"retro.rewindOff" : @"retro.rewindOn", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            weakSelf.session.rewindEnabled = !weakSelf.session.rewindEnabled;
            weakSelf.session.paused = NO;
        }]];
    if (self.session.rewindEnabled) {
        [menu addAction:[UIAlertAction
            actionWithTitle:NSLocalizedString(@"retro.rewindStep", nil)
            style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [weakSelf.session rewindStep];
                weakSelf.session.paused = NO;
            }]];
    }
    } // !isPS2 (rewind)
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.filter", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
            NSInteger mode = ([d integerForKey:@"MKRetroFilter"] + 1) % 3;
            [d setInteger:mode forKey:@"MKRetroFilter"];
            [weakSelf applyFilter];
            weakSelf.session.paused = NO;
        }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"skins.title", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [weakSelf presentSkinList];
        }]];
    if (!self.skinView) {
        // Layout editing moves the built-in controls; skin frames are
        // fixed by the skin file, so it is not offered with a skin.
        [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"play.editLayout", nil)
            style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [weakSelf enterLayoutEditing];
            }]];
        [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"layout.reset", nil)
            style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [weakSelf resetControllerLayout];
                weakSelf.session.paused = NO;
            }]];
    }
    if (!netplay)
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.reset", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [weakSelf.session resetGame];
            weakSelf.session.paused = NO;
        }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.quit", nil)
        style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a) {
            [weakSelf quit];
        }]];
    menu.popoverPresentationController.sourceView = self.view;
    menu.popoverPresentationController.sourceRect =
        CGRectMake(self.view.bounds.size.width / 2, self.view.bounds.size.height / 2, 1, 1);
    [self presentViewController:menu animated:YES completion:nil];
}


#pragma mark - Cheats (all systems, libretro .cht format)

- (NSURL *)cheatFileURL {
    NSURL *base = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
        inDomains:NSUserDomainMask].firstObject;
    NSURL *dir = [[base URLByAppendingPathComponent:@"Systems" isDirectory:YES]
        URLByAppendingPathComponent:self.system.identifier isDirectory:YES];
    dir = [dir URLByAppendingPathComponent:@"cheats" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir
        withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *name = [self.gameURL.lastPathComponent.stringByDeletingPathExtension
        stringByAppendingPathExtension:@"json"];
    return [dir URLByAppendingPathComponent:name];
}
- (void)loadCheats {
    NSData *data = [NSData dataWithContentsOfURL:self.cheatFileURL];
    NSArray *saved = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    self.cheats = saved ? [saved mutableCopy] : [NSMutableArray array];
    [self applyAllCheats];
}
- (void)saveCheats {
    NSData *data = [NSJSONSerialization dataWithJSONObject:self.cheats options:0 error:nil];
    [data writeToURL:self.cheatFileURL atomically:YES];
}
- (void)applyAllCheats {
    NSUInteger i = 0;
    for (NSDictionary *cheat in self.cheats) {
        [self.session applyCheatCode:cheat[@"code"]
                             enabled:[cheat[@"enabled"] boolValue] index:i++];
    }
}
- (void)importCheatsTapped {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[UTTypeData] asCopy:YES];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSString *text = [NSString stringWithContentsOfURL:urls.firstObject
        encoding:NSUTF8StringEncoding error:nil];
    if (!text) { self.session.paused = NO; return; }
    // libretro .cht: cheatN_desc = "...", cheatN_code = "...", cheatN_enable = true
    NSMutableDictionary<NSNumber *, NSMutableDictionary *> *parsed = [NSMutableDictionary dictionary];
    NSRegularExpression *re = [NSRegularExpression
        regularExpressionWithPattern:@"cheat(\\d+)_(desc|code|enable)\\s*=\\s*\"?([^\"]*)\"?"
        options:0 error:nil];
    [re enumerateMatchesInString:text options:0 range:NSMakeRange(0, text.length)
        usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags f, BOOL *stop) {
        NSNumber *idx = @([[text substringWithRange:[m rangeAtIndex:1]] integerValue]);
        NSString *field = [text substringWithRange:[m rangeAtIndex:2]];
        NSString *value = [text substringWithRange:[m rangeAtIndex:3]];
        NSMutableDictionary *entry = parsed[idx] ?: [NSMutableDictionary dictionary];
        if ([field isEqualToString:@"desc"]) entry[@"desc"] = value;
        else if ([field isEqualToString:@"code"]) entry[@"code"] = value;
        else entry[@"enabled"] = @([value isEqualToString:@"true"]);
        parsed[idx] = entry;
    }];
    if (parsed.count == 0 && text.length) {
        // Plain code list: one code per line.
        for (NSString *line in [text componentsSeparatedByCharactersInSet:
                 NSCharacterSet.newlineCharacterSet]) {
            NSString *code = [line stringByTrimmingCharactersInSet:
                NSCharacterSet.whitespaceCharacterSet];
            if (code.length)
                [self.cheats addObject:@{@"desc": code, @"code": code, @"enabled": @YES}];
        }
    } else {
        for (NSNumber *idx in [parsed.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            NSDictionary *entry = parsed[idx];
            if (entry[@"code"])
                [self.cheats addObject:@{@"desc": entry[@"desc"] ?: entry[@"code"],
                                          @"code": entry[@"code"],
                                          @"enabled": entry[@"enabled"] ?: @NO}];
        }
    }
    [self saveCheats];
    [self applyAllCheats];
    self.session.paused = NO;
}
- (void)applyFilter {
    // 0 nearest (sharp pixels), 1 linear, 2 linear + scanline overlay.
    NSInteger mode = [NSUserDefaults.standardUserDefaults integerForKey:@"MKRetroFilter"];
    self.metalLayer.magnificationFilter =
        mode == 0 ? kCAFilterNearest : kCAFilterLinear;
    UIView *scan = [self.view viewWithTag:9100];
    if (mode == 2 && !scan) {
        scan = [UIView new];
        scan.tag = 9100;
        scan.userInteractionEnabled = NO;
        scan.backgroundColor = [UIColor colorWithWhite:0 alpha:0.18];
        if (self.skinView)
            [self.view insertSubview:scan belowSubview:self.skinView];
        else
            [self.view insertSubview:scan aboveSubview:self.debugLabel];
    }
    scan.hidden = mode != 2;
    scan.frame = self.metalLayer.frame;
}
#pragma mark - Controller skins (Delta / Manic / RetroArch / background)

- (void)applySkinSelection {
    NSString *systemID = self.system.identifier;
    MKSkin *skin = [MKSkinStore selectedSkinForSystem:systemID];
    if (skin) {
        [self.backgroundSkinView removeFromSuperview];
        self.backgroundSkinView = nil;
        if (![self.skinView.skin.identifier isEqualToString:skin.identifier]) {
            [self.skinView releaseAllInputs];
            [self.skinView removeFromSuperview];
            self.skinView = [[MKSkinView alloc] initWithSkin:skin];
            self.skinView.delegate = self;
            self.skinView.frame = self.view.bounds;
            self.skinView.autoresizingMask =
                UIViewAutoresizingFlexibleWidth |
                UIViewAutoresizingFlexibleHeight;
            [self.view addSubview:self.skinView];
        }
        [self.skinView reloadRepresentation];
        // Built-in controls hide; the floating menu button stays only
        // when the skin has no menu item of its own.
        for (UIView *view in self.layoutControls.allValues)
            view.hidden = YES;
        self.menuButton.hidden = self.skinView.hasMenuItem;
        [self.view bringSubviewToFront:self.debugLabel];
        if (!self.menuButton.hidden)
            [self.view bringSubviewToFront:self.menuButton];
    } else {
        [self.skinView releaseAllInputs];
        [self.skinView removeFromSuperview];
        self.skinView = nil;
        for (UIView *view in self.layoutControls.allValues)
            view.hidden = NO;
        // Legacy background image selection (or unset with an old
        // skin.png present, as before skins existed).
        NSString *selection = [MKSkinStore selectionForSystem:systemID];
        BOOL showBackground =
            [selection isEqualToString:@"__background__"] ||
            (!selection &&
             [MKSkinStore hasBackgroundImageForSystem:systemID]);
        [self.backgroundSkinView removeFromSuperview];
        self.backgroundSkinView = nil;
        if (showBackground) {
            UIImage *image = [UIImage imageWithContentsOfFile:
                [MKSkinStore backgroundImageURLForSystem:systemID].path];
            if (image) {
                UIImageView *bg =
                    [[UIImageView alloc] initWithImage:image];
                bg.frame = self.view.bounds;
                bg.contentMode = UIViewContentModeScaleAspectFill;
                bg.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                      UIViewAutoresizingFlexibleHeight;
                [self.view insertSubview:bg atIndex:0];
                self.backgroundSkinView = bg;
            }
        }
    }
    [self.view setNeedsLayout];
}

- (void)presentSkinList {
    self.session.paused = YES;
    MKSkinListViewController *list =
        [[MKSkinListViewController alloc] initWithSystem:self.system];
    __weak typeof(self) weakSelf = self;
    list.onSelectionChanged = ^{ [weakSelf applySkinSelection]; };
    UINavigationController *nav =
        [[UINavigationController alloc] initWithRootViewController:list];
    list.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                             target:self
                             action:@selector(skinListDone)];
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)skinListDone {
    [self dismissViewControllerAnimated:YES completion:nil];
    self.session.paused = NO;
}

#pragma mark MKSkinViewDelegate

- (void)skinView:(MKSkinView *)view
       setButton:(NSInteger)button pressed:(BOOL)pressed {
    NSNumber *mapped = @([self mappedButton:(MKRetroButton)button]);
    if (pressed) [self.skinButtons addObject:mapped];
    else [self.skinButtons removeObject:mapped];
    [self refreshInput];
}
- (void)skinView:(MKSkinView *)view
     setAnalogX:(float)x y:(float)y rightStick:(BOOL)right {
    if (right) self.skinAnalogRight = CGPointMake(x, y);
    else self.skinAnalogLeft = CGPointMake(x, y);
    [self refreshAnalog];
}
- (void)skinView:(MKSkinView *)view
    setPointerX:(float)x y:(float)y pressed:(BOOL)pressed {
    [self.session setPointerX:x y:y pressed:pressed];
}
- (void)skinViewLayoutDidChange:(MKSkinView *)view {
    self.menuButton.hidden = view.hasMenuItem;
    if (!self.menuButton.hidden)
        [self.view bringSubviewToFront:self.menuButton];
    [self.view setNeedsLayout];
}
- (void)skinView:(MKSkinView *)view
   performAction:(MKSkinAction)action pressed:(BOOL)pressed {
    if (self.session.netplayActive &&
        action != MK_SKIN_ACTION_MENU)
        return; // quick save/load/fast-forward would desync the peer
    switch (action) {
    case MK_SKIN_ACTION_MENU:
        if (pressed) [self showMenu];
        break;
    case MK_SKIN_ACTION_QUICK_SAVE:
        if (pressed) [self.session saveStateToSlot:1 error:nil];
        break;
    case MK_SKIN_ACTION_QUICK_LOAD:
        if (pressed && [self.session stateExistsForSlot:1])
            [self.session loadStateFromSlot:1 error:nil];
        break;
    case MK_SKIN_ACTION_FAST_FORWARD:
    case MK_SKIN_ACTION_FAST_FORWARD_2X:
    case MK_SKIN_ACTION_FAST_FORWARD_3X:
    case MK_SKIN_ACTION_FAST_FORWARD_4X: {
        double factor = action == MK_SKIN_ACTION_FAST_FORWARD_2X ? 2
            : action == MK_SKIN_ACTION_FAST_FORWARD_4X ? 4 : 3;
        if (pressed) {
            self.speedBeforeFastForward = self.session.speedMultiplier;
            self.session.speedMultiplier = factor;
        } else {
            self.session.speedMultiplier =
                self.speedBeforeFastForward > 0
                    ? self.speedBeforeFastForward : 1;
        }
        break;
    }
    case MK_SKIN_ACTION_TOGGLE_FAST_FORWARD:
        if (pressed)
            self.session.speedMultiplier =
                self.session.speedMultiplier > 1 ? 1 : 3;
        break;
    case MK_SKIN_ACTION_SLOW_MOTION:
        if (pressed)
            self.session.speedMultiplier =
                self.session.speedMultiplier < 1 ? 1 : 0.5;
        break;
    case MK_SKIN_ACTION_RESTART:
        if (pressed) [self.session resetGame];
        break;
    case MK_SKIN_ACTION_QUIT:
        if (pressed) [self quit];
        break;
    case MK_SKIN_ACTION_CHEATS:
        if (pressed && !self.system.isPS2) {
            self.session.paused = YES;
            [self showCheats];
        }
        break;
    case MK_SKIN_ACTION_SKINS:
        if (pressed) [self presentSkinList];
        break;
    case MK_SKIN_ACTION_FILTERS:
        if (pressed) {
            NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
            [d setInteger:([d integerForKey:@"MKRetroFilter"] + 1) % 3
                   forKey:@"MKRetroFilter"];
            [self applyFilter];
        }
        break;
    case MK_SKIN_ACTION_REWIND:
        if (pressed) [self.session rewindStep];
        break;
    case MK_SKIN_ACTION_SWAP_DISC:
        if (pressed && self.session.discCount > 1)
            [self.session swapToDisc:
                (self.session.currentDisc + 1) % self.session.discCount];
        break;
    default:
        break;
    }
}

- (void)showCheats {
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:NSLocalizedString(@"retro.cheats", nil)
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    NSUInteger i = 0;
    for (NSDictionary *cheat in self.cheats) {
        NSUInteger index = i++;
        NSString *mark = [cheat[@"enabled"] boolValue] ? @"✓ " : @"";
        [sheet addAction:[UIAlertAction
            actionWithTitle:[mark stringByAppendingString:cheat[@"desc"]]
            style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                NSMutableDictionary *entry = [weakSelf.cheats[index] mutableCopy];
                entry[@"enabled"] = @(![entry[@"enabled"] boolValue]);
                weakSelf.cheats[index] = entry;
                [weakSelf saveCheats];
                [weakSelf applyAllCheats];
                weakSelf.session.paused = NO;
            }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.cheatImport", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [weakSelf importCheatsTapped];
        }]];
    [sheet addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.cancel", nil)
        style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *a) {
            weakSelf.session.paused = NO;
        }]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect =
        CGRectMake(self.view.bounds.size.width/2, self.view.bounds.size.height/2, 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - JP/US A-B swap, keyboard, layout editing

// JP/US swap applies to touch here; controller/keyboard targets
// are swapped in refreshInput/snapshotController. All three use
// the per-system MKPrefs setting (legacy global as fallback).
- (MKRetroButton)mappedButton:(MKRetroButton)button {
    return (MKRetroButton)[MKPrefs swappedTarget:button
                                          system:self.system.identifier];
}
- (BOOL)canBecomeFirstResponder { return YES; }
// Hardware keyboard: pressesBegan/Ended give real key-down/up, so
// keys hold like buttons (no pulse). Assignments are per system
// in MKPrefs; Escape is never captured here (mapping screen only).
- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    BOOL changed = NO;
    for (UIPress *press in presses) {
        if (!press.key) continue;
        [self.keyboardKeys addObject:@(press.key.keyCode).stringValue];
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
- (void)buttonDragged:(UIGestureRecognizer *)gesture {
    // Long-press (or two-finger pan, or any drag in layout-edit mode)
    // repositions a control; the normalized offset is persisted per
    // system + orientation via MKPrefs.
    UIView *button = gesture.view;
    if ([gesture isKindOfClass:UILongPressGestureRecognizer.class]) {
        UILongPressGestureRecognizer *press = (UILongPressGestureRecognizer *)gesture;
        if (press.state == UIGestureRecognizerStateBegan) {
            if ([button isKindOfClass:UIButton.class])
                [self buttonUp:(UIButton *)button];
            return;
        }
        if (press.state != UIGestureRecognizerStateChanged &&
            press.state != UIGestureRecognizerStateEnded) return;
        CGPoint point = [press locationInView:self.view];
        button.center = point;
    } else {
        UIPanGestureRecognizer *pan = (UIPanGestureRecognizer *)gesture;
        CGPoint t = [pan translationInView:self.view];
        button.center = CGPointMake(button.center.x + t.x, button.center.y + t.y);
        [pan setTranslation:CGPointZero inView:self.view];
    }
    if (gesture.state == UIGestureRecognizerStateEnded ||
        gesture.state == UIGestureRecognizerStateCancelled)
        [self saveLayoutForControl:button];
}


- (void)restartWithNetplayHost:(BOOL)host address:(NSString *)address {
    // Netplay is lockstep from frame 0, so the game restarts with the
    // connection (and identity handshake) established before the core
    // loads. The wait is shown with a Cancel button; failure is
    // reported and only then does solo play restart, instead of the
    // old silent fall-back that looked like netplay had started.
    [self clearAllInputSources];
    [self.skinView releaseAllInputs];
    [self.session stop];
    self.session = [[MKLibretroSession alloc] initWithSystem:self.system gameURL:self.gameURL];
    __weak typeof(self) weakSelf = self;
    self.session.onFrame = ^(NSData *bgra, NSUInteger w, NSUInteger h) {
        [weakSelf presentFrame:bgra width:w height:h];
    };
    self.session.onAudio = ^(NSData *pcm, NSUInteger frames) {
        [weakSelf enqueueAudio:pcm];
    };
    self.session.onError = ^(NSString *message) {
        dispatch_async(dispatch_get_main_queue(), ^{
            UIAlertController *alert = [UIAlertController
                alertControllerWithTitle:NSLocalizedString(@"retro.netplayHost", nil)
                message:message preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction
                actionWithTitle:NSLocalizedString(@"common.ok", nil)
                style:UIAlertActionStyleDefault handler:nil]];
            [weakSelf presentViewController:alert animated:YES completion:nil];
        });
    };
    NSString *waiting = host
        ? [NSString stringWithFormat:
              NSLocalizedString(@"retro.netplayWaiting", nil),
              MKCoreSession.localIPAddress ?: @"-", 55435]
        : NSLocalizedString(@"retro.netplayConnecting", nil);
    UIAlertController *waitAlert = [UIAlertController
        alertControllerWithTitle:NSLocalizedString(
            host ? @"retro.netplayHost" : @"retro.netplayJoin", nil)
        message:waiting preferredStyle:UIAlertControllerStyleAlert];
    MKLibretroSession *session = self.session;
    [waitAlert addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(@"common.cancel", nil)
        style:UIAlertActionStyleCancel
        handler:^(__unused UIAlertAction *a) { [session cancelNetplay]; }]];
    [self presentViewController:waitAlert animated:YES completion:nil];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        BOOL connected = host
            ? [session hostNetplayOnPort:55435 error:&error]
            : [session joinNetplayAtHost:address port:55435 error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            void (^finish)(void) = ^{
                if (!connected) {
                    UIAlertController *alert = [UIAlertController
                        alertControllerWithTitle:NSLocalizedString(
                            @"retro.netplayFailed", nil)
                        message:error.localizedDescription
                        preferredStyle:UIAlertControllerStyleAlert];
                    [alert addAction:[UIAlertAction
                        actionWithTitle:NSLocalizedString(@"common.ok", nil)
                        style:UIAlertActionStyleDefault
                        handler:^(__unused UIAlertAction *a) {
                            [weakSelf startSession];
                        }]];
                    [weakSelf presentViewController:alert animated:YES
                                         completion:nil];
                    return;
                }
                NSError *startError = nil;
                // No cheats in netplay: they are local-only and would
                // desync the peer unless both sides match exactly.
                if ([session startWithError:&startError]) {
                    [weakSelf rebindControllers];
                    [weakSelf becomeFirstResponder];
                } else {
                    [weakSelf startSession];
                }
            };
            // After Cancel the alert is already gone; dismissing a
            // non-presented controller may not call its completion.
            if (waitAlert.presentingViewController)
                [waitAlert dismissViewControllerAnimated:YES completion:finish];
            else
                finish();
        });
    });
}

- (void)quit {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    for (GCController *controller in self.controllers)
        controller.extendedGamepad.valueChangedHandler = nil;
    [self clearAllInputSources];
    [self.skinView releaseAllInputs];
    [self.session stop];
    [self.audioEngine stop];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_session stop];
    [_audioEngine stop];
}

@end
