#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Manic Emu compatible save import/export.
///
/// Manic exports 3DS saves as `.3ds.sav` files (a zip archive). The exact
/// internal layout is not publicly documented, so import is deliberately
/// tolerant: it scans zip entry paths for any of the known Azahar/Citra
/// save-tree shapes and maps them into our core user directory:
///
///   sdmc/Nintendo 3DS/<id0>/<id1>/title/<hi>/<lo>/data/00000001/...
///   sdmc/Nintendo 3DS/<id0>/<id1>/extdata/<hi>/<lo>/...
///
/// Accepted import shapes include full sdmc paths, `title/<hi>/<lo>/...`,
/// `<hi>/<lo>/data/...`, `00040000/<lo>/...`, `extdata/<hi>/<lo>/...`, and
/// (when an expected title ID is given) bare save files at the zip root.
///
/// Export matches Manic's exporter exactly (verified against a real
/// `.3ds.sav` sample, 2026-12-14): uncompressed entries under the full
/// `sdmc/Nintendo 3DS/<zero>/<zero>/title/<hi>/<lo>/data/00000001/...`
/// tree, directory entries included, title-id low half in lowercase hex.
@interface MKSaveArchive : NSObject

/// Imports a .3ds.sav (zip) into the core user directory.
/// Existing save data for the title is backed up (timestamped) first.
/// Returns the 16-hex-digit title ID, or nil on failure.
+ (nullable NSString *)importSaveArchiveAtURL:(NSURL *)url
                       toCoreUserDirectory:(NSURL *)coreUserDirectory
                          expectedTitleID:(nullable NSString *)expectedTitleID
                                     error:(NSError **)error;

/// Exports save data (and extdata, if present) for a title ID to a
/// `.3ds.sav` zip at the destination URL.
+ (BOOL)exportSaveForTitleID:(NSString *)titleID
      fromCoreUserDirectory:(NSURL *)coreUserDirectory
                      toURL:(NSURL *)destinationURL
                      error:(NSError **)error;

/// Extracts code.ips/code.bps from a MOD zip (any folder depth, e.g.
/// the Ultra Sun 60 FPS release zip). Returns nil if none is present;
/// fileName receives @"code.ips" or @"code.bps".
+ (nullable NSData *)modPatchDataFromZipAtURL:(NSURL *)url
                                     fileName:(NSString *_Nullable *_Nullable)fileName;

/// Maps every recognized file in an Azahar MOD zip to its destination
/// relative to the core user directory: load/mods/<tid>/exefs|romfs|
/// romfs_ext/..., load/mods/<tid>/exheader.bin, load/textures/<tid>/...,
/// cheats/<tid>.txt. Accepts full load/ trees, mods/<tid>/ trees, bare
/// exefs/romfs/romfs_ext/textures folders (any wrapper depth), loose
/// code.ips/code.bps/exheader.bin, and texture-only zips (png/dds).
/// Returns nil when nothing is recognized or an embedded title ID does
/// not match titleID (16 hex digits, any case). Zip-slip entries are
/// rejected.
+ (nullable NSDictionary<NSString *, NSData *> *)modFilesFromZipAtURL:(NSURL *)url
                                                           forTitleID:(NSString *)titleID;

@end

NS_ASSUME_NONNULL_END
