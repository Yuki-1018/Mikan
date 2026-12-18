#import "MKRetroPlayViewController.h"
#import "MKSystem.h"
#import "MKLibretro.h"
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>
#import <GameController/GameController.h>

// Play screen for libretro systems: Metal texture presentation of the
// core's software framebuffer (nearest-neighbour, aspect-correct),
// AVAudioEngine playback with a small ring buffer, touch controls,
// external controllers, pause menu (states, speed, reset), and a debug
// performance overlay. All features are free, like the 3DS side.
@interface MKRetroPlayViewController ()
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
@end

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
    [self startAudio];
    [self startSession];
    [NSNotificationCenter.defaultCenter addObserver:self
        selector:@selector(controllerConnected:)
        name:GCControllerDidConnectNotification object:nil];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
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
    [self.view setNeedsLayout];
}

- (void)presentFrame:(NSData *)bgra width:(NSUInteger)w height:(NSUInteger)h {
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
    id<CAMetalDrawable> drawable = [self.metalLayer nextDrawable];
    if (!drawable) return;
    id<MTLCommandBuffer> buffer = [self.queue commandBuffer];
    id<MTLBlitCommandEncoder> blit = [buffer blitCommandEncoder];
    [blit copyFromTexture:self.texture sourceSlice:0 sourceLevel:0
             sourceOrigin:MTLOriginMake(0, 0, 0)
               sourceSize:MTLSizeMake(w, h, 1)
                toTexture:drawable.texture destinationSlice:0 destinationLevel:0
        destinationOrigin:MTLOriginMake(0, 0, 0)];
    [blit endEncoding];
    [buffer presentDrawable:drawable];
    [buffer commit];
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
    double rate = self.session.sampleRate > 0 ? self.session.sampleRate : 48000;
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
    [self.view addSubview:b];
    return b;
}
- (void)buttonDown:(UIButton *)sender {
    [self.session setButton:(MKRetroButton)sender.tag pressed:YES];
}
- (void)buttonUp:(UIButton *)sender {
    [self.session setButton:(MKRetroButton)sender.tag pressed:NO];
}

- (void)buildControls {
    CGFloat W = UIScreen.mainScreen.bounds.size.width;
    CGFloat H = UIScreen.mainScreen.bounds.size.height;
    CGFloat base = H - 210;
    // D-pad (left), ABXY diamond (right), shoulders, select/start, menu.
    [self buttonWithTitle:@"▲" retroButton:MKRetroButtonUp frame:CGRectMake(70, base, 52, 52)];
    [self buttonWithTitle:@"▼" retroButton:MKRetroButtonDown frame:CGRectMake(70, base + 104, 52, 52)];
    [self buttonWithTitle:@"◀" retroButton:MKRetroButtonLeft frame:CGRectMake(18, base + 52, 52, 52)];
    [self buttonWithTitle:@"▶" retroButton:MKRetroButtonRight frame:CGRectMake(122, base + 52, 52, 52)];
    [self buttonWithTitle:@"X" retroButton:MKRetroButtonX frame:CGRectMake(W - 122, base, 52, 52)];
    [self buttonWithTitle:@"Y" retroButton:MKRetroButtonY frame:CGRectMake(W - 174, base + 52, 52, 52)];
    [self buttonWithTitle:@"A" retroButton:MKRetroButtonA frame:CGRectMake(W - 70, base + 52, 52, 52)];
    [self buttonWithTitle:@"B" retroButton:MKRetroButtonB frame:CGRectMake(W - 122, base + 104, 52, 52)];
    [self buttonWithTitle:@"L" retroButton:MKRetroButtonL frame:CGRectMake(18, base - 56, 64, 40)];
    [self buttonWithTitle:@"R" retroButton:MKRetroButtonR frame:CGRectMake(W - 82, base - 56, 64, 40)];
    [self buttonWithTitle:@"SELECT" retroButton:MKRetroButtonSelect
                    frame:CGRectMake(W/2 - 110, H - 52, 90, 36)];
    [self buttonWithTitle:@"START" retroButton:MKRetroButtonStart
                    frame:CGRectMake(W/2 + 20, H - 52, 90, 36)];
    UIButton *menu = [UIButton buttonWithType:UIButtonTypeSystem];
    menu.frame = CGRectMake(W/2 - 24, H - 104, 48, 40);
    menu.autoresizingMask = UIViewAutoresizingFlexibleTopMargin |
                            UIViewAutoresizingFlexibleLeftMargin |
                            UIViewAutoresizingFlexibleRightMargin;
    [menu setImage:[UIImage systemImageNamed:@"line.3.horizontal"] forState:UIControlStateNormal];
    menu.tintColor = UIColor.whiteColor;
    [menu addTarget:self action:@selector(showMenu) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:menu];
}

- (void)controllerConnected:(NSNotification *)note {
    GCController *controller = note.object;
    GCExtendedGamepad *pad = controller.extendedGamepad;
    if (!pad) return;
    __weak typeof(self) weakSelf = self;
    pad.valueChangedHandler = ^(GCExtendedGamepad *gamepad, GCControllerElement *element) {
        MKLibretroSession *s = weakSelf.session;
        [s setButton:MKRetroButtonA pressed:gamepad.buttonA.pressed];
        [s setButton:MKRetroButtonB pressed:gamepad.buttonB.pressed];
        [s setButton:MKRetroButtonX pressed:gamepad.buttonX.pressed];
        [s setButton:MKRetroButtonY pressed:gamepad.buttonY.pressed];
        [s setButton:MKRetroButtonL pressed:gamepad.leftShoulder.pressed];
        [s setButton:MKRetroButtonR pressed:gamepad.rightShoulder.pressed];
        [s setButton:MKRetroButtonL2 pressed:gamepad.leftTrigger.pressed];
        [s setButton:MKRetroButtonR2 pressed:gamepad.rightTrigger.pressed];
        [s setButton:MKRetroButtonUp pressed:gamepad.dpad.up.pressed];
        [s setButton:MKRetroButtonDown pressed:gamepad.dpad.down.pressed];
        [s setButton:MKRetroButtonLeft pressed:gamepad.dpad.left.pressed];
        [s setButton:MKRetroButtonRight pressed:gamepad.dpad.right.pressed];
        [s setButton:MKRetroButtonStart pressed:gamepad.buttonMenu.pressed];
        [s setButton:MKRetroButtonSelect pressed:gamepad.buttonOptions.pressed];
        [s setAnalogX:gamepad.leftThumbstick.xAxis.value
                    y:-gamepad.leftThumbstick.yAxis.value rightStick:NO];
        [s setAnalogX:gamepad.rightThumbstick.xAxis.value
                    y:-gamepad.rightThumbstick.yAxis.value rightStick:YES];
    };
}

#pragma mark - Menu

- (void)showMenu {
    self.session.paused = YES;
    __weak typeof(self) weakSelf = self;
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:self.system.displayName
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.resume", nil)
        style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *a) {
            weakSelf.session.paused = NO;
        }]];
    for (NSInteger slot = 1; slot <= 5; slot++) {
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
    for (NSNumber *speed in @[@0.5, @1.0, @2.0, @3.0, @5.0]) {
        NSString *title = [NSString stringWithFormat:
            NSLocalizedString(@"retro.speed", nil), speed.doubleValue];
        [menu addAction:[UIAlertAction actionWithTitle:title
            style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                weakSelf.session.speedMultiplier = speed.doubleValue;
                weakSelf.session.paused = NO;
            }]];
    }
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

- (void)quit {
    [self.session stop];
    [self.audioEngine stop];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)dealloc {
    [_session stop];
    [_audioEngine stop];
}

@end
