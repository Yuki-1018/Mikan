#import "MKSystem.h"

@interface MKSystem ()
- (instancetype)initWithIdentifier:(NSString *)identifier
                       displayName:(NSString *)displayName
                        extensions:(NSArray<NSString *> *)extensions
               coreFrameworkName:(nullable NSString *)core
                      experimental:(BOOL)experimental
                           backend:(MKSystemBackend)backend;
@end

@implementation MKSystem
- (instancetype)initWithIdentifier:(NSString *)identifier
                       displayName:(NSString *)displayName
                        extensions:(NSArray<NSString *> *)extensions
               coreFrameworkName:(NSString *)core
                      experimental:(BOOL)experimental
                           backend:(MKSystemBackend)backend {
    if (self = [super init]) {
        _identifier = [identifier copy];
        _displayName = [displayName copy];
        _extensions = [NSSet setWithArray:extensions];
        _coreFrameworkName = [core copy];
        _experimental = experimental;
        _backend = backend;
    }
    return self;
}
- (BOOL)is3DS { return self.backend == MKSystemBackend3DS; }
- (BOOL)isWiiU { return [self.identifier isEqualToString:@"wiiu"]; }
- (BOOL)isPS2 { return [self.identifier isEqualToString:@"ps2"]; }
@end

@implementation MKSystemRegistry
+ (NSArray<MKSystem *> *)allSystems {
    static NSArray<MKSystem *> *systems;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray *all = @[
            [[MKSystem alloc] initWithIdentifier:@"3ds" displayName:@"Nintendo 3DS"
                extensions:@[@"3ds", @"cci", @"cxi", @"3dsx", @"app", @"bcxi",
                             @"bcci", @"bcia", @"cia", @"zcci", @"zcxi",
                             @"z3dsx", @"zcia", @"elf", @"axf"]
                coreFrameworkName:nil experimental:NO backend:MKSystemBackend3DS],
            [[MKSystem alloc] initWithIdentifier:@"gb" displayName:@"Game Boy"
                extensions:@[@"gb", @"sgb"] coreFrameworkName:@"mgba" experimental:NO backend:MKSystemBackendLibretro],
            [[MKSystem alloc] initWithIdentifier:@"gbc" displayName:@"Game Boy Color"
                extensions:@[@"gbc"] coreFrameworkName:@"mgba" experimental:NO backend:MKSystemBackendLibretro],
            [[MKSystem alloc] initWithIdentifier:@"gba" displayName:@"Game Boy Advance"
                extensions:@[@"gba", @"agb"] coreFrameworkName:@"mgba" experimental:NO backend:MKSystemBackendLibretro],
            [[MKSystem alloc] initWithIdentifier:@"nes" displayName:@"Nintendo Entertainment System"
                extensions:@[@"nes", @"fds", @"unf", @"unif"]
                coreFrameworkName:@"mesen" experimental:NO backend:MKSystemBackendLibretro],
            [[MKSystem alloc] initWithIdentifier:@"nds" displayName:@"Nintendo DS"
                extensions:@[@"nds", @"dsi", @"ids"] coreFrameworkName:@"melonds" experimental:NO backend:MKSystemBackendLibretro],
            [[MKSystem alloc] initWithIdentifier:@"n64" displayName:@"Nintendo 64"
                extensions:@[@"n64", @"z64", @"v64", @"ndd"]
                coreFrameworkName:@"mupen64" experimental:NO backend:MKSystemBackendLibretro],
            [[MKSystem alloc] initWithIdentifier:@"psx" displayName:@"PlayStation"
                extensions:@[@"cue", @"chd", @"m3u"]
                coreFrameworkName:@"swanstation" experimental:NO backend:MKSystemBackendLibretro],
            [[MKSystem alloc] initWithIdentifier:@"psp" displayName:@"PlayStation Portable"
                extensions:@[@"iso", @"cso", @"pbp"]
                coreFrameworkName:@"ppsspp" experimental:NO backend:MKSystemBackendLibretro],
            [[MKSystem alloc] initWithIdentifier:@"gc" displayName:@"GameCube"
                extensions:@[@"gcm", @"gcz", @"rvz", @"wbfs", @"ciso", @"tgc"]
                coreFrameworkName:@"dolphin" experimental:YES backend:MKSystemBackendLibretro],
            [[MKSystem alloc] initWithIdentifier:@"wii" displayName:@"Wii"
                extensions:@[@"wbfs", @"wad", @"rvz"]
                coreFrameworkName:@"dolphin" experimental:YES backend:MKSystemBackendLibretro],
            [[MKSystem alloc] initWithIdentifier:@"wiiu" displayName:@"Wii U"
                extensions:@[@"wua", @"wud", @"wux", @"rpx", @"wuhb"]
                coreFrameworkName:@"melocafe" experimental:YES
                backend:MKSystemBackendDirect],
            // PS2: ARMSX2 libretro core (GPL-3.0), experimental and
            // opt-in (MIKAN_BUILD_PS2=1); hidden unless armsx2.framework
            // was actually packaged, which build-cores.sh only does once
            // a real presentation path exists (see docs/PS2.md).
            // Extensions are the subset of the core's list that does not
            // collide with earlier systems: iso/cso belong to PSP,
            // chd/m3u to PS1, elf to 3DS, ciso to GC. PS2 disc images in
            // those formats therefore route to the other system today;
            // .zso/.bin/.img/.mdf/.nrg/.dump/.irx route here. Multi-disc
            // .m3u swapping works in-core but the playlist extension is
            // claimed by PS1 (known limitation, same class as GC .iso).
            [[MKSystem alloc] initWithIdentifier:@"ps2" displayName:@"PlayStation 2"
                extensions:@[@"zso", @"bin", @"img", @"mdf", @"nrg", @"dump", @"irx"]
                coreFrameworkName:@"armsx2" experimental:YES
                backend:MKSystemBackendLibretro],
            [[MKSystem alloc] initWithIdentifier:@"snes" displayName:@"Super Nintendo"
                extensions:@[@"sfc", @"smc", @"swc", @"fig", @"bs", @"st"]
                coreFrameworkName:@"bsnes" experimental:NO backend:MKSystemBackendLibretro],
        ];
        NSMutableArray *available = [NSMutableArray array];
        for (MKSystem *system in all) {
            if (!system.coreFrameworkName) { [available addObject:system]; continue; }
            NSURL *fw = [NSBundle.mainBundle.privateFrameworksURL
                URLByAppendingPathComponent:
                    [system.coreFrameworkName stringByAppendingPathExtension:@"framework"]];
            if ([NSFileManager.defaultManager fileExistsAtPath:fw.path])
                [available addObject:system];
        }
        systems = available;
    });
    return systems;
}
+ (MKSystem *)systemForFileURL:(NSURL *)url {
    NSString *ext = url.pathExtension.lowercaseString;
    for (MKSystem *system in self.allSystems)
        if ([system.extensions containsObject:ext]) return system;
    return nil;
}
+ (MKSystem *)systemWithIdentifier:(NSString *)identifier {
    for (MKSystem *system in self.allSystems)
        if ([system.identifier isEqualToString:identifier]) return system;
    return nil;
}
@end
