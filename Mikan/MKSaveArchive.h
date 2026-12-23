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
/// code.ips/code.bps (also .disabled forms), exheader.bin, a texture
/// pack's pack.json, and texture-only zips (png/dds). An embedded
/// update title ID (0004000E...) counts as the base title ID, matching
/// how the core keys mods. Returns nil when nothing is recognized or an
/// embedded title ID belongs to a different game (16 hex digits, any
/// case). Zip-slip entries are rejected. Unrecognized entries are
/// reported through skippedEntries (entry paths) instead of being
/// dropped silently, so the UI can tell the user what did not land.
+ (nullable NSDictionary<NSString *, NSData *> *)modFilesFromZipAtURL:(NSURL *)url
                                                           forTitleID:(NSString *)titleID
                                                       skippedEntries:(NSArray<NSString *> *_Nullable *_Nullable)skippedEntries;
+ (nullable NSDictionary<NSString *, NSData *> *)modFilesFromZipAtURL:(NSURL *)url
                                                           forTitleID:(NSString *)titleID;

/// Outcome of a cheat-file import attempt.
typedef NS_ENUM(NSInteger, MKCheatImportResult) {
    MKCheatImportResultImported,
    /// A cheat file already exists and forceOverwrite was NO; nothing
    /// was written. Ask the user, then retry with forceOverwrite YES.
    MKCheatImportResultNeedsOverwrite,
    MKCheatImportResultInvalid,
    MKCheatImportResultTitleMismatch,
    MKCheatImportResultFailed,
};

/// Gateway/Action Replay cheat text: [name] blocks followed by
/// "XXXXXXXX YYYYYYYY" hex lines (at most 2 MiB).
+ (BOOL)isValidCheatText:(nullable NSString *)text;
/// Cheat names from [name] / *[name] blocks, in file order.
+ (NSArray<NSString *> *)cheatNamesInText:(NSString *)text;
/// Validate and install a cheat file as <cheatsDirectory>/<TID>.txt.
/// A source file named <16 hex>.txt for a different title (the update
/// title ID counts as the base title) is rejected as a mistap.
+ (MKCheatImportResult)importCheatFileAtURL:(NSURL *)url
                         toCheatsDirectory:(NSURL *)cheatsDirectory
                                  titleID:(uint64_t)titleID
                           forceOverwrite:(BOOL)forceOverwrite;

/// Reads every file entry of a zip archive into memory, keyed by entry
/// path. Used for user-imported controller skins (.deltaskin /
/// .manicskin / RetroArch overlay zips), so the caller passes hard caps:
/// archives with more entries, or more total uncompressed bytes, are
/// rejected before inflating. Zip-slip entries (absolute paths, ".."
/// components) are rejected. Returns nil with an error on failure.
+ (nullable NSDictionary<NSString *, NSData *> *)zipEntriesAtURL:(NSURL *)url
                                                     maxEntries:(NSUInteger)maxEntries
                                                  maxTotalBytes:(NSUInteger)maxTotalBytes
                                                          error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
