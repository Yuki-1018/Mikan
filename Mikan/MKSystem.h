#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// How a system's core is hosted. 3DS (Azahar) and Wii U (MeloCafe/Cemu)
/// are direct integrations with their own play screens; every other
/// system runs through the libretro host. Direct/libretro cores ship as
/// embedded frameworks fetched at build time.
typedef NS_ENUM(NSInteger, MKSystemBackend) {
    MKSystemBackend3DS,
    MKSystemBackendLibretro,
    MKSystemBackendDirect,
};

/// A game system Mikan can run. Systems whose core framework is absent
/// from the bundle are hidden by the registry — no placeholder entries
/// are ever shown as playable.
@interface MKSystem : NSObject
@property (nonatomic, readonly) NSString *identifier;   // e.g. @"gba"
@property (nonatomic, readonly) NSString *displayName;  // e.g. @"Game Boy Advance"
@property (nonatomic, readonly) NSSet<NSString *> *extensions;
/// Embedded framework name of the libretro core; nil for 3DS.
@property (nonatomic, readonly, nullable) NSString *coreFrameworkName;
@property (nonatomic, readonly) MKSystemBackend backend;
@property (nonatomic, readonly) BOOL is3DS;
@property (nonatomic, readonly) BOOL isWiiU;
@property (nonatomic, readonly) BOOL isPS2;
/// YES for systems that cannot reach full speed JIT-less on current
/// iPhones (GC/Wii/PS2/Wii U). The UI must label these experimental.
@property (nonatomic, readonly) BOOL experimental;
@end

@interface MKSystemRegistry : NSObject
+ (NSArray<MKSystem *> *)allSystems;
+ (nullable MKSystem *)systemForFileURL:(NSURL *)url;
+ (nullable MKSystem *)systemWithIdentifier:(NSString *)identifier;
@end

NS_ASSUME_NONNULL_END
