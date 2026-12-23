#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// On-disk layout (all inside the app container, user-visible via Files):
///   Documents/Games/          imported game files (all loader formats incl. Z3DS/elf/axf)
///   Documents/System/         aes_keys.txt and other user-supplied system files
///   Documents/Saves/          save data import/export staging (Manic-compatible)
///   Documents/States/         save states
///   Documents/Cheats/         cheat files
///   Documents/Covers/         user-chosen cover art (<titleID>.png)
///   Documents/Core/           core user dir (nand, sdmc, sysdata, config,
///                             shader caches); visible in Files so users can
///                             manually place files from their own 3DS.
///                             Migrated once from the old Application
///                             Support location, never overwriting files.
/// Caches deliberately do NOT live in Library/Caches: iOS may purge that
/// under storage pressure, which would reintroduce shader-compile stutter.
@interface MKLibrary : NSObject

+ (instancetype)sharedLibrary;

@property (nonatomic, readonly) NSURL *documentsDirectory;
@property (nonatomic, readonly) NSURL *gamesDirectory;
@property (nonatomic, readonly) NSURL *systemDirectory;
@property (nonatomic, readonly) NSURL *savesDirectory;
@property (nonatomic, readonly) NSURL *statesDirectory;
@property (nonatomic, readonly) NSURL *cheatsDirectory;
@property (nonatomic, readonly) NSURL *coversDirectory;
/// Custom cover art file for a title (may not exist).
- (NSURL *)coverURLForTitleID:(uint64_t)titleID;
@property (nonatomic, readonly) NSURL *coreUserDirectory;

- (void)prepareDirectories;

/// Game files currently in the library, sorted by name.
- (NSArray<NSURL *> *)gameFiles;
+ (BOOL)isGameFileURL:(NSURL *)url;

/// Copies a security-scoped URL into the library. Returns destination or nil.
- (nullable NSURL *)importGameFileAtURL:(NSURL *)url error:(NSError **)error;
- (BOOL)removeGameFileAtURL:(NSURL *)url error:(NSError **)error;

/// aes_keys.txt handling. The app never bundles keys; the user supplies them.
/// Imported copy (Documents/System/keys.txt, normalized on import).
@property (nonatomic, readonly) NSURL *aesKeysURL;
/// Where the core actually reads keys: Documents/Core/sysdata/keys.txt.
/// Users may also place a file there manually via Files.
@property (nonatomic, readonly) NSURL *sysdataKeysURL;
/// YES when an imported copy exists in Documents/System.
@property (nonatomic, readonly) BOOL hasImportedAESKeys;
/// YES when keys exist in either place (imported or manually placed in
/// sysdata). This is what prompts/settings must use: a manual sysdata
/// file is fully usable by the core.
@property (nonatomic, readonly) BOOL hasAESKeys;
/// Rewrite a manually placed sysdata/keys.txt in the canonical form the
/// core parses (":AES" header, UTF-8/LF, trimmed name=hex) when it is not
/// already in that form, so legacy/BOM/UTF-16/spacing variants are not
/// silently ignored by the core. Unparseable files are left untouched.
/// Returns YES when the file was rewritten.
- (BOOL)normalizeManualKeysFileIfNeeded;
/// Bitmask (MKKeysMissing* in MKKeysParser.h) of entries an encrypted-CIA
/// install needs that the effective keys file (sysdata, else imported)
/// does not contain. All bits set when there is no usable keys file.
- (unsigned)missingInstallKeyMask;
/// Entry names for a missingInstallKeyMask subset, for error messages.
/// Names only, never key material.
+ (NSArray<NSString *> *)namesForMissingKeyMask:(unsigned)mask;
/// Validates format (name=hex lines) without logging key material.
/// Returns the number of parsed keys, or -1 if the file is invalid.
- (NSInteger)validateAESKeysAtURL:(NSURL *)url;
- (BOOL)importAESKeysAtURL:(NSURL *)url error:(NSError **)error;

/// Validation of manually placed / Artic-installed system files in
/// Documents/Core. Returns issue dictionaries @{@"code": NSString,
/// @"severity": @"error"|@"warning"}; empty when everything checked is
/// in place. Only structure/existence is asserted — file contents are
/// not verified (except keys.txt format, read-only, never logged).
/// Codes: notPlaced, nestedCore, nestedNand, nestedSdmc,
/// misplacedNintendo3DS, misplacedMovable, movableMissing,
/// secureInfoMissing, lfcsMissing, homeMenuMissing, keysMalformed,
/// keysMissing (warning), otpMissing (warning),
/// sdmcStructureMissing (warning).
- (NSArray<NSDictionary<NSString *, NSString *> *> *)systemFileIssues;
/// YES when no system files appear to be placed at all.
@property (nonatomic, readonly) BOOL systemFilesNotPlaced;
/// Drop the cached system-file validation (after Artic setup, a
/// keys import, or a reset). Validation is otherwise cached against
/// a cheap fingerprint of the relevant directories/files, so Settings
/// cell rendering never walks the NAND/SD trees.
- (void)invalidateSystemFileCache;
/// Move Core/nand, Core/sdmc and Core/sysdata into a dated backup
/// folder in Documents and recreate them empty. Nothing is deleted;
/// imported keys (Documents/System) are kept. Returns the backup
/// folder name, or nil on failure. Caller must ensure no game runs.
- (nullable NSString *)resetSystemFiles;

@end

NS_ASSUME_NONNULL_END
