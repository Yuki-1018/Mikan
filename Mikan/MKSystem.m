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
