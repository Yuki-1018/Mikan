#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A game system Mikan can run. 3DS uses the direct Azahar integration;
/// every other system runs through the libretro host with a core shipped
/// as an embedded framework. Systems are only listed here once their core
/// is actually bundled — no placeholder entries.
@interface MKSystem : NSObject
@property (nonatomic, readonly) NSString *identifier;   // e.g. @"gba"
@property (nonatomic, readonly) NSString *displayName;  // e.g. @"Game Boy Advance"
@property (nonatomic, readonly) NSSet<NSString *> *extensions;
/// Embedded framework name of the libretro core; nil for 3DS.
@property (nonatomic, readonly, nullable) NSString *coreFrameworkName;
@property (nonatomic, readonly) BOOL is3DS;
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
