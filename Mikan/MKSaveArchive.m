#import "MKSaveArchive.h"
#import <zlib.h>
#import <string.h>

// Minimal zip reader/writer (stored + deflate) sufficient for save archives.
// No zip64: 3DS save data is far below 4GB. Paths are validated against
// zip-slip (no absolute paths, no ".." components).

static NSString *const kZeroID = @"00000000000000000000000000000000";

static NSError *MKError(NSString *message) {
    return [NSError errorWithDomain:@"MKSaveArchive" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

static uint16_t ReadLE16(const uint8_t *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
static uint32_t ReadLE32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

@interface MKZipEntry : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic, strong) NSData *data;
@end
@implementation MKZipEntry
@end

static NSData *InflateRaw(NSData *compressed, NSUInteger expectedSize) {
    NSMutableData *out = [NSMutableData dataWithLength:expectedSize];
    z_stream strm = {0};
    strm.next_in = (Bytef *)compressed.bytes;
    strm.avail_in = (uInt)compressed.length;
    strm.next_out = out.mutableBytes;
    strm.avail_out = (uInt)out.length;
    if (inflateInit2(&strm, -15) != Z_OK) return nil;
    int ret = inflate(&strm, Z_FINISH);
    inflateEnd(&strm);
    if (ret != Z_STREAM_END && ret != Z_OK && ret != Z_BUF_ERROR) return nil;
    if (strm.total_out != expectedSize) return nil;
    return out;
}


// maxEntries/maxTotalBytes of 0 mean unlimited (save archives); skin
// import passes caps so a hostile or accidental huge zip is rejected
// from the central directory, before anything is inflated.
static NSArray<MKZipEntry *> *ReadZipLimited(NSData *zip, NSUInteger maxEntries,
                                             NSUInteger maxTotalBytes,
                                             NSError **error) {
    const uint8_t *bytes = zip.bytes;
    NSUInteger len = zip.length;
    if (len < 22) { if (error) *error = MKError(NSLocalizedString(@"error.zip.tooSmall", nil)); return nil; }
    // Find End Of Central Directory record (scan last 64KB).
    NSInteger eocd = -1;
    NSUInteger scanStart = len > 65557 ? len - 65557 : 0;
    for (NSInteger i = (NSInteger)len - 22; i >= (NSInteger)scanStart; i--) {
        if (ReadLE32(bytes + i) == 0x06054b50) { eocd = i; break; }
    }
    if (eocd < 0) { if (error) *error = MKError(NSLocalizedString(@"error.zip.notZip", nil)); return nil; }
    uint16_t count = ReadLE16(bytes + eocd + 10);
    uint32_t cdOffset = ReadLE32(bytes + eocd + 16);
    if (maxEntries && count > maxEntries) {
        if (error) *error = MKError(NSLocalizedString(@"error.zip.tooLarge", nil));
        return nil;
    }
    uint64_t totalRaw = 0;
    NSMutableArray<MKZipEntry *> *entries = [NSMutableArray array];
    NSUInteger pos = cdOffset;
    for (uint16_t i = 0; i < count; i++) {
        if (pos + 46 > len || ReadLE32(bytes + pos) != 0x02014b50) {
            if (error) *error = MKError(NSLocalizedString(@"error.zip.badDirectory", nil));
            return nil;
        }
        uint16_t method = ReadLE16(bytes + pos + 10);
        uint32_t compSize = ReadLE32(bytes + pos + 20);
        uint32_t rawSize = ReadLE32(bytes + pos + 24);
        uint16_t nameLen = ReadLE16(bytes + pos + 28);
        uint16_t extraLen = ReadLE16(bytes + pos + 30);
        uint16_t commentLen = ReadLE16(bytes + pos + 32);
        uint32_t localOffset = ReadLE32(bytes + pos + 42);
        NSString *name = [[NSString alloc] initWithBytes:bytes + pos + 46
                                                  length:nameLen
                                                encoding:NSUTF8StringEncoding];
        pos += 46 + nameLen + extraLen + commentLen;
        if (!name || [name hasSuffix:@"/"]) continue;
        totalRaw += rawSize;
        if (maxTotalBytes && totalRaw > maxTotalBytes) {
            if (error) *error = MKError(NSLocalizedString(@"error.zip.tooLarge", nil));
            return nil;
        }
        if (localOffset + 30 > len || ReadLE32(bytes + localOffset) != 0x04034b50) {
            if (error) *error = MKError(NSLocalizedString(@"error.zip.badHeader", nil));
            return nil;
        }
        uint16_t lNameLen = ReadLE16(bytes + localOffset + 26);
        uint16_t lExtraLen = ReadLE16(bytes + localOffset + 28);
        NSUInteger dataPos = localOffset + 30 + lNameLen + lExtraLen;
        if (dataPos + compSize > len) {
            if (error) *error = MKError(NSLocalizedString(@"error.zip.truncated", nil));
            return nil;
        }
        NSData *comp = [zip subdataWithRange:NSMakeRange(dataPos, compSize)];
        NSData *raw = nil;
        if (method == 0) raw = comp;
        else if (method == 8) raw = InflateRaw(comp, rawSize);
        if (!raw) {
            if (error) *error = MKError(NSLocalizedString(@"error.zip.extractFailed", nil));
            return nil;
        }
        MKZipEntry *entry = [MKZipEntry new];
        entry.path = name;
        entry.data = raw;
        [entries addObject:entry];
    }
    return entries;
}

static NSArray<MKZipEntry *> *ReadZip(NSData *zip, NSError **error) {
    return ReadZipLimited(zip, 0, 0, error);
}

static NSData *WriteZip(NSArray<MKZipEntry *> *entries) {
    NSMutableData *out = [NSMutableData data];
    NSMutableData *cd = [NSMutableData data];
    for (MKZipEntry *entry in entries) {
        NSData *nameData = [entry.path dataUsingEncoding:NSUTF8StringEncoding];
        // Manic's exporter stores entries uncompressed; match it exactly so
        // its importer sees the same shape it produces.
        NSData *comp = entry.data;
        uint16_t method = 0;
        uint32_t crc = (uint32_t)crc32(0, entry.data.bytes, (uInt)entry.data.length);
        uint32_t offset = (uint32_t)out.length;
        uint8_t local[30] = {0};
        memcpy(local, "PK\x03\x04", 4);
        local[4] = 20;                       // version needed
        local[6] = 0x00; local[7] = 0x08;    // UTF-8 filename flag
        local[8] = method & 0xff; local[9] = method >> 8;
        memcpy(local + 14, &crc, 4);
        uint32_t compLen = (uint32_t)comp.length;
        uint32_t rawLen = (uint32_t)entry.data.length;
        memcpy(local + 18, &compLen, 4);
        memcpy(local + 22, &rawLen, 4);
        uint16_t nameLen = (uint16_t)nameData.length;
        memcpy(local + 26, &nameLen, 2);
        [out appendBytes:local length:30];
        [out appendData:nameData];
        [out appendData:comp];

        uint8_t central[46] = {0};
        memcpy(central, "PK\x01\x02", 4);
        central[4] = 20; central[6] = 20;
        central[5] = 3; // creator: Unix, like Manic's exporter
        uint32_t extAttr = [entry.path hasSuffix:@"/"] ? 0x41ed0000u : 0x81a40000u;
        memcpy(central + 38, &extAttr, 4);
        central[8] = 0x00; central[9] = 0x08;
        central[10] = method & 0xff; central[11] = method >> 8;
        memcpy(central + 16, &crc, 4);
        memcpy(central + 20, &compLen, 4);
        memcpy(central + 24, &rawLen, 4);
        memcpy(central + 28, &nameLen, 2);
        memcpy(central + 42, &offset, 4);
        [cd appendBytes:central length:46];
        [cd appendData:nameData];
    }
    uint32_t cdOffset = (uint32_t)out.length;
    [out appendData:cd];
    uint8_t eocd[22] = {0};
    memcpy(eocd, "PK\x05\x06", 4);
    uint16_t count = (uint16_t)entries.count;
    memcpy(eocd + 8, &count, 2);
    memcpy(eocd + 10, &count, 2);
    uint32_t cdLen = (uint32_t)cd.length;
    memcpy(eocd + 12, &cdLen, 4);
    memcpy(eocd + 16, &cdOffset, 4);
    [out appendBytes:eocd length:22];
    return out;
}

static BOOL IsHex(NSString *s, NSUInteger length) {
    if (s.length != length) return NO;
    NSCharacterSet *hex = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"];
    return [s rangeOfCharacterFromSet:hex.invertedSet].location == NSNotFound;
}

// Maps a zip entry path to a path relative to
// sdmc/Nintendo 3DS/<zero>/<zero>/, plus the title ID it belongs to.
// Returns nil if the entry is not recognizable save data.
static NSString *MapEntryPath(NSString *path, NSString *expectedTitleID,
                              NSString **outTitleID) {
    NSMutableArray<NSString *> *parts =
        [[path componentsSeparatedByString:@"/"] mutableCopy];
    [parts removeObject:@""];
    [parts removeObject:@"."];
    if ([parts containsObject:@".."]) return nil;
    if (parts.count == 0) return nil;

    // Strip common prefixes: sdmc/, Nintendo 3DS/<id0>/<id1>/
    if ([parts.firstObject isEqualToString:@"sdmc"]) [parts removeObjectAtIndex:0];
    if (parts.count >= 3 && [parts[0] isEqualToString:@"Nintendo 3DS"]) {
        [parts removeObjectsInRange:NSMakeRange(0, 3)];
    }

    if (parts.count >= 4 && [parts[0] isEqualToString:@"title"] &&
        IsHex(parts[1], 8) && IsHex(parts[2], 8)) {
        *outTitleID = [parts[1].uppercaseString stringByAppendingString:parts[2].uppercaseString];
        parts[1] = parts[1].lowercaseString; // core paths are %08x
        parts[2] = parts[2].lowercaseString;
        return [parts componentsJoinedByString:@"/"];
    }
    if (parts.count >= 4 && [parts[0] isEqualToString:@"extdata"] &&
        IsHex(parts[1], 8) && IsHex(parts[2], 8)) {
        *outTitleID = [parts[1].uppercaseString stringByAppendingString:parts[2].uppercaseString];
        parts[1] = parts[1].lowercaseString;
        parts[2] = parts[2].lowercaseString;
        return [parts componentsJoinedByString:@"/"];
    }
    if (parts.count >= 3 && IsHex(parts[0], 8) && IsHex(parts[1], 8) &&
        [parts[2] isEqualToString:@"data"]) {
        *outTitleID = [parts[0].uppercaseString stringByAppendingString:parts[1].uppercaseString];
        parts[0] = parts[0].lowercaseString;
        parts[1] = parts[1].lowercaseString;
        return [@"title" stringByAppendingPathComponent:[parts componentsJoinedByString:@"/"]];
    }
    if (parts.count >= 3 && [parts[0] isEqualToString:@"00040000"] && IsHex(parts[1], 8)) {
        *outTitleID = [@"00040000" stringByAppendingString:parts[1].uppercaseString];
        NSArray<NSString *> *tail = [parts subarrayWithRange:NSMakeRange(2, parts.count - 2)];
        if ([tail.firstObject isEqualToString:@"data"]) {
            return [NSString stringWithFormat:@"title/00040000/%@/%@",
                    parts[1].lowercaseString, [tail componentsJoinedByString:@"/"]];
        }
        return [NSString stringWithFormat:@"title/00040000/%@/data/00000001/%@",
                parts[1].lowercaseString, [tail componentsJoinedByString:@"/"]];
    }
    if (expectedTitleID.length == 16 && IsHex(expectedTitleID, 16)) {
        // Bare save files: place under the expected title's save directory.
        *outTitleID = expectedTitleID.uppercaseString;
        NSString *hi = [expectedTitleID substringToIndex:8].lowercaseString;
        NSString *lo = [expectedTitleID substringFromIndex:8].lowercaseString;
        return [NSString stringWithFormat:@"title/%@/%@/data/00000001/%@",
                hi, lo, [parts componentsJoinedByString:@"/"]];
    }
    return nil;
}

@implementation MKSaveArchive

+ (NSURL *)sdmcTitleRoot:(NSURL *)coreUserDirectory {
    return [[[[[coreUserDirectory URLByAppendingPathComponent:@"sdmc" isDirectory:YES]
                URLByAppendingPathComponent:@"Nintendo 3DS" isDirectory:YES]
               URLByAppendingPathComponent:kZeroID isDirectory:YES]
              URLByAppendingPathComponent:kZeroID isDirectory:YES]
             URLByAppendingPathComponent:@"" isDirectory:YES];
}

+ (NSString *)importSaveArchiveAtURL:(NSURL *)url
              toCoreUserDirectory:(NSURL *)coreUserDirectory
                 expectedTitleID:(NSString *)expectedTitleID
                            error:(NSError **)error {
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSData *zipData = [NSData dataWithContentsOfURL:url];
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (!zipData) {
        if (error) *error = MKError(NSLocalizedString(@"error.file.unreadable", nil));
        return nil;
    }
    NSArray<MKZipEntry *> *entries = ReadZip(zipData, error);
    if (!entries) return nil;

    NSURL *root = [self sdmcTitleRoot:coreUserDirectory];
    NSString *titleID = nil;
    NSMutableArray<NSArray *> *mapped = [NSMutableArray array]; // [relativePath, data]
    for (MKZipEntry *entry in entries) {
        NSString *entryTitleID = nil;
        NSString *relative = MapEntryPath(entry.path, expectedTitleID, &entryTitleID);
        if (!relative) continue;
        if (titleID && ![titleID isEqualToString:entryTitleID]) continue;
        titleID = entryTitleID;
        [mapped addObject:@[relative, entry.data]];
    }
    if (!titleID || mapped.count == 0) {
        if (error) *error = MKError(NSLocalizedString(@"error.save.unrecognized", nil));
        return nil;
    }
    if (expectedTitleID.length == 16 &&
        ![titleID isEqualToString:expectedTitleID.uppercaseString]) {
        // Importing into a different title would look like "nothing
        // happened" in the game the user picked. Fail loudly instead.
        if (error) *error = MKError([NSString stringWithFormat:
            NSLocalizedString(@"error.save.titleMismatch", nil),
            titleID, expectedTitleID.uppercaseString]);
        return nil;
    }

    // Back up existing save data for this title before overwriting.
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *hi = [titleID substringToIndex:8].lowercaseString;
    NSString *lo = [titleID substringFromIndex:8].lowercaseString;
    NSURL *existing = [[root URLByAppendingPathComponent:
        [NSString stringWithFormat:@"title/%@/%@", hi, lo] isDirectory:YES]
        URLByAppendingPathComponent:@"data" isDirectory:YES];
    if ([fm fileExistsAtPath:existing.path]) {
        NSDateFormatter *fmt = [NSDateFormatter new];
        fmt.dateFormat = @"yyyyMMdd-HHmmss";
        NSURL *backup = [coreUserDirectory URLByAppendingPathComponent:
            [NSString stringWithFormat:@"save-backups/%@-%@", titleID,
             [fmt stringFromDate:NSDate.date]] isDirectory:YES];
        [fm createDirectoryAtURL:backup.URLByDeletingLastPathComponent
     withIntermediateDirectories:YES attributes:nil error:nil];
        [fm copyItemAtURL:existing toURL:backup error:nil];
    }

    for (NSArray *pair in mapped) {
        NSURL *dest = [root URLByAppendingPathComponent:pair[0]];
        [fm createDirectoryAtURL:dest.URLByDeletingLastPathComponent
     withIntermediateDirectories:YES attributes:nil error:nil];
        if (![(NSData *)pair[1] writeToURL:dest options:NSDataWritingAtomic error:error]) {
            return nil;
        }
    }
    return titleID;
}

+ (BOOL)exportSaveForTitleID:(NSString *)titleID
      fromCoreUserDirectory:(NSURL *)coreUserDirectory
                      toURL:(NSURL *)destinationURL
                      error:(NSError **)error {
    if (titleID.length != 16 || !IsHex(titleID, 16)) {
        if (error) *error = MKError(NSLocalizedString(@"error.save.badTitleID", nil));
        return NO;
    }
    // Verified against a real Manic Emu export (2026-12-14): entries are
    // stored uncompressed under the full sdmc tree with directory entries,
    // e.g. sdmc/Nintendo 3DS/000...0/000...0/title/00040000/001b5100/
    // data/00000001/main  (title-id low half in lowercase hex).
    NSString *hi = [titleID substringToIndex:8].lowercaseString;
    NSString *lo = [titleID substringFromIndex:8].lowercaseString;
    NSURL *root = [self sdmcTitleRoot:coreUserDirectory];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *prefix = [NSString stringWithFormat:
        @"sdmc/Nintendo 3DS/%@/%@/", kZeroID, kZeroID];
    NSMutableArray<MKZipEntry *> *entries = [NSMutableArray array];
    NSMutableSet<NSString *> *seenDirs = [NSMutableSet set];

    NSArray<NSString *> *subtrees = @[
        [NSString stringWithFormat:@"title/%@/%@/data", hi, lo],
        [NSString stringWithFormat:@"extdata/%@/%@", hi, lo],
    ];
    for (NSString *subtree in subtrees) {
        NSURL *dir = [root URLByAppendingPathComponent:subtree isDirectory:YES];
        NSDirectoryEnumerator<NSURL *> *enumerator =
            [fm enumeratorAtURL:dir includingPropertiesForKeys:@[NSURLIsDirectoryKey]
                        options:0 errorHandler:nil];
        for (NSURL *file in enumerator) {
            NSNumber *isDir = nil;
            [file getResourceValue:&isDir forKey:NSURLIsDirectoryKey error:nil];
            if (isDir.boolValue) continue;
            NSString *relative = [file.path substringFromIndex:root.path.length];
            if ([relative hasPrefix:@"/"]) relative = [relative substringFromIndex:1];
            NSData *data = [NSData dataWithContentsOfURL:file];
            if (!data) continue;
            NSString *fullPath = [prefix stringByAppendingString:relative];
            // Emit directory entries for every parent, like Manic does.
            NSArray<NSString *> *parts = [fullPath componentsSeparatedByString:@"/"];
            NSString *dirPath = @"";
            for (NSUInteger i = 0; i + 1 < parts.count; i++) {
                dirPath = [dirPath stringByAppendingFormat:@"%@/", parts[i]];
                if (![seenDirs containsObject:dirPath]) {
                    [seenDirs addObject:dirPath];
                    MKZipEntry *dirEntry = [MKZipEntry new];
                    dirEntry.path = dirPath;
                    dirEntry.data = [NSData data];
                    [entries addObject:dirEntry];
                }
            }
            MKZipEntry *entry = [MKZipEntry new];
            entry.path = fullPath;
            entry.data = data;
            [entries addObject:entry];
        }
    }
    BOOL hasFile = NO;
    for (MKZipEntry *entry in entries) {
        if (![entry.path hasSuffix:@"/"]) { hasFile = YES; break; }
    }
    if (!hasFile) {
        if (error) *error = MKError(NSLocalizedString(@"error.save.nothingToExport", nil));
        return NO;
    }
    return [WriteZip(entries) writeToURL:destinationURL
                                 options:NSDataWritingAtomic
                                   error:error];
}


+ (NSData *)modPatchDataFromZipAtURL:(NSURL *)url
                            fileName:(NSString **)fileName {
    NSData *zip = [NSData dataWithContentsOfURL:url];
    if (!zip) return nil;
    NSArray<MKZipEntry *> *entries = ReadZip(zip, nil);
    for (MKZipEntry *entry in entries) {
        NSString *base = entry.path.lastPathComponent.lowercaseString;
        if ([base isEqualToString:@"code.ips"] ||
            [base isEqualToString:@"code.bps"]) {
            if (fileName) *fileName = base;
            return entry.data;
        }
    }
    return nil;
}


static BOOL MKIsTitleIDComponent(NSString *c) {
    if (c.length != 16) return NO;
    return [c rangeOfCharacterFromSet:
        [NSCharacterSet characterSetWithCharactersInString:
            @"0123456789abcdefABCDEF"].invertedSet].location == NSNotFound;
}

// The core keys mods by base title ID, stripping the update category
// (0004000E... -> 00040000...). A zip packed with the update title ID
// therefore targets the same game; accept it instead of rejecting the
// whole import. DLC title IDs (0004008C...) are not equivalent.
static BOOL MKTitleIDMatchesGame(NSString *embeddedLower, NSString *tidLower) {
    if ([embeddedLower isEqualToString:tidLower]) return YES;
    NSString *embeddedBase = [embeddedLower hasPrefix:@"0004000e"]
        ? [@"00040000" stringByAppendingString:[embeddedLower substringFromIndex:8]]
        : embeddedLower;
    NSString *tidBase = [tidLower hasPrefix:@"0004000e"]
        ? [@"00040000" stringByAppendingString:[tidLower substringFromIndex:8]]
        : tidLower;
    return [embeddedBase isEqualToString:tidBase];
}

// Destination (relative to core user dir) for one zip entry, or nil to
// skip. Sets *mismatch when an embedded title ID disagrees.
static NSString *MKModDestination(NSArray<NSString *> *parts, NSString *tid,
                                  BOOL *mismatch) {
    NSArray<NSString *> *lower = [parts valueForKey:@"lowercaseString"];
    NSString *modsRoot = [NSString stringWithFormat:@"load/mods/%@", tid];
    // Anchored forms: [load/]mods/<tid>/..., [load/]textures/<tid>/...,
    // cheats/<tid>.txt, <tid>/(exefs|romfs|romfs_ext)/...
    for (NSUInteger i = 0; i < lower.count; i++) {
        NSString *c = lower[i];
        if (([c isEqualToString:@"mods"] || [c isEqualToString:@"textures"]) &&
            i + 2 < lower.count && MKIsTitleIDComponent(lower[i + 1])) {
            if (!MKTitleIDMatchesGame(lower[i + 1], tid.lowercaseString)) {
                *mismatch = YES; return nil;
            }
            NSArray *rest = [parts subarrayWithRange:
                NSMakeRange(i + 2, parts.count - i - 2)];
            NSString *base = [c isEqualToString:@"mods"]
                ? modsRoot
                : [NSString stringWithFormat:@"load/textures/%@", tid];
            // Structural first component normalized to lowercase.
            NSMutableArray *norm = [rest mutableCopy];
            norm[0] = lower[i + 2];
            return [base stringByAppendingFormat:@"/%@",
                    [norm componentsJoinedByString:@"/"]];
        }
        if (MKIsTitleIDComponent(c) && i + 2 < lower.count &&
            [@[@"exefs", @"romfs", @"romfs_ext"] containsObject:lower[i + 1]]) {
            if (!MKTitleIDMatchesGame(c, tid.lowercaseString)) {
                *mismatch = YES; return nil;
            }
            NSMutableArray *norm = [[parts subarrayWithRange:
                NSMakeRange(i + 1, parts.count - i - 1)] mutableCopy];
            norm[0] = lower[i + 1];
            return [modsRoot stringByAppendingFormat:@"/%@",
                    [norm componentsJoinedByString:@"/"]];
        }
    }
    // Bare folders at any wrapper depth: exefs/, romfs/, romfs_ext/,
    // textures/ (texture pack contents).
    for (NSUInteger i = 0; i < lower.count; i++) {
        NSString *c = lower[i];
        if ([@[@"exefs", @"romfs", @"romfs_ext"] containsObject:c] &&
            i + 1 < lower.count) {
            NSMutableArray *norm = [[parts subarrayWithRange:
                NSMakeRange(i, parts.count - i)] mutableCopy];
            norm[0] = c;
            return [modsRoot stringByAppendingFormat:@"/%@",
                    [norm componentsJoinedByString:@"/"]];
        }
        if ([c isEqualToString:@"textures"] && i + 1 < lower.count) {
            return [NSString stringWithFormat:@"load/textures/%@/%@", tid,
                    [[parts subarrayWithRange:
                        NSMakeRange(i + 1, parts.count - i - 1)]
                        componentsJoinedByString:@"/"]];
        }
    }
    // Loose well-known files at any depth.
    NSString *base = lower.lastObject;
    if ([@[@"code.ips", @"code.bps", @"code.ips.disabled",
           @"code.bps.disabled", @"code.bin", @"icon.bin",
           @"banner.bnr", @"logo.bcma.lz"] containsObject:base])
        return [modsRoot stringByAppendingFormat:@"/exefs/%@", base];
    // Texture pack configuration: without it the core falls back to
    // legacy texture hashing and new-hash packs never match.
    if ([base isEqualToString:@"pack.json"])
        return [NSString stringWithFormat:@"load/textures/%@/pack.json", tid];
    if ([base isEqualToString:@"exheader.bin"])
        return [modsRoot stringByAppendingString:@"/exheader.bin"];
    if ([base.pathExtension isEqualToString:@"txt"] &&
        MKIsTitleIDComponent(base.stringByDeletingPathExtension)) {
        if (!MKTitleIDMatchesGame(base.stringByDeletingPathExtension,
                                  tid.lowercaseString)) {
            *mismatch = YES; return nil;
        }
        return [NSString stringWithFormat:@"cheats/%@.txt", tid];
    }
    // Texture-only pack: png/dds anywhere -> load/textures/<tid>/,
    // keeping subfolders below the first wrapper component.
    if ([@[@"png", @"dds"] containsObject:base.pathExtension]) {
        NSArray *rest = parts.count > 1
            ? [parts subarrayWithRange:NSMakeRange(1, parts.count - 1)]
            : parts;
        // A lone wrapper folder name repeated as texture dir is fine;
        // keep the path as-is below textures/<tid>/.
        return [NSString stringWithFormat:@"load/textures/%@/%@", tid,
                [rest componentsJoinedByString:@"/"]];
    }
    return nil;
}

+ (NSDictionary<NSString *, NSData *> *)modFilesFromZipAtURL:(NSURL *)url
                                                  forTitleID:(NSString *)titleID {
    return [self modFilesFromZipAtURL:url forTitleID:titleID skippedEntries:nil];
}

+ (NSDictionary<NSString *, NSData *> *)modFilesFromZipAtURL:(NSURL *)url
                                                  forTitleID:(NSString *)titleID
                                              skippedEntries:(NSArray<NSString *> **)skippedEntries {
    if (skippedEntries) *skippedEntries = @[];
    NSData *zip = [NSData dataWithContentsOfURL:url];
    if (!zip || titleID.length != 16) return nil;
    NSArray<MKZipEntry *> *entries = ReadZip(zip, nil);
    if (!entries) return nil;
    NSMutableDictionary<NSString *, NSData *> *files =
        [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *skipped = [NSMutableArray array];
    // The core opens these exact lowercase names; a zip carrying
    // CODE.IPS must not depend on a case-insensitive filesystem.
    NSSet<NSString *> *knownExefsNames = [NSSet setWithArray:@[
        @"code.ips", @"code.bps", @"code.ips.disabled",
        @"code.bps.disabled", @"code.bin", @"icon.bin", @"banner.bnr",
        @"logo.bcma.lz"]];
    for (MKZipEntry *entry in entries) {
        NSString *path = [entry.path stringByReplacingOccurrencesOfString:@"\\"
                                                               withString:@"/"];
        if ([path hasSuffix:@"/"]) continue;
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        BOOL bad = [path hasPrefix:@"/"];
        for (NSString *c in [path componentsSeparatedByString:@"/"]) {
            if (c.length == 0 || [c isEqualToString:@"."]) continue;
            if ([c isEqualToString:@".."]) { bad = YES; break; }
            [parts addObject:c];
        }
        if (bad || parts.count == 0) {
            [skipped addObject:entry.path];
            continue;
        }
        // Skip macOS resource-fork noise without alarming the user.
        if ([parts.firstObject isEqualToString:@"__MACOSX"]) continue;
        BOOL mismatch = NO;
        NSString *dest = MKModDestination(parts, titleID, &mismatch);
        if (mismatch) return nil;
        if (!dest) {
            [skipped addObject:entry.path];
            continue;
        }
        NSString *lowerName = dest.lastPathComponent.lowercaseString;
        if ([knownExefsNames containsObject:lowerName] &&
            [dest.stringByDeletingLastPathComponent.lastPathComponent
                isEqualToString:@"exefs"] &&
            ![dest.lastPathComponent isEqualToString:lowerName]) {
            dest = [dest.stringByDeletingLastPathComponent
                stringByAppendingPathComponent:lowerName];
        }
        files[dest] = entry.data;
    }
    if (skippedEntries) *skippedEntries = skipped;
    return files.count ? files : nil;
}

+ (BOOL)isValidCheatText:(NSString *)text {
    if (!text.length || text.length > 2 * 1024 * 1024) return NO;
    NSRegularExpression *header = [NSRegularExpression
        regularExpressionWithPattern:@"^\\s*\\*?\\s*\\[[^\\]]+\\]"
                             options:NSRegularExpressionAnchorsMatchLines
                               error:nil];
    NSRegularExpression *code = [NSRegularExpression
        regularExpressionWithPattern:@"^[0-9A-Fa-f]{8}[ \\t]+[0-9A-Fa-f]{8}"
                             options:NSRegularExpressionAnchorsMatchLines
                               error:nil];
    NSRange range = NSMakeRange(0, text.length);
    return [header firstMatchInString:text options:0 range:range] &&
           [code firstMatchInString:text options:0 range:range];
}

+ (NSArray<NSString *> *)cheatNamesInText:(NSString *)text {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSRegularExpression *header = [NSRegularExpression
        regularExpressionWithPattern:@"^\\s*\\*?\\s*\\[([^\\]]+)\\]"
                             options:NSRegularExpressionAnchorsMatchLines
                               error:nil];
    for (NSTextCheckingResult *match in
         [header matchesInString:text options:0
                           range:NSMakeRange(0, text.length)]) {
        NSString *name = [[text substringWithRange:[match rangeAtIndex:1]]
            stringByTrimmingCharactersInSet:
                NSCharacterSet.whitespaceCharacterSet];
        if (name.length) [names addObject:name];
    }
    return names;
}

+ (MKCheatImportResult)importCheatFileAtURL:(NSURL *)url
                         toCheatsDirectory:(NSURL *)cheatsDirectory
                                  titleID:(uint64_t)titleID
                           forceOverwrite:(BOOL)forceOverwrite {
    if (!url || !titleID) return MKCheatImportResultFailed;
    // A file named <16 hex>.txt for a different title is a mistap
    // (the update title ID counts as the base title).
    NSString *base = url.lastPathComponent.stringByDeletingPathExtension;
    if (MKIsTitleIDComponent(base) &&
        !MKTitleIDMatchesGame(base.lowercaseString,
            [NSString stringWithFormat:@"%016llx",
                                       (unsigned long long)titleID]))
        return MKCheatImportResultTitleMismatch;
    NSNumber *cheatSize = nil;
    [url getResourceValue:&cheatSize forKey:NSURLFileSizeKey error:nil];
    if (cheatSize.longLongValue > 2 * 1024 * 1024)
        return MKCheatImportResultInvalid;
    NSData *data = [NSData dataWithContentsOfURL:url];
    NSString *text = data
        ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
        : nil;
    if (!text && data)
        text = [[NSString alloc] initWithData:data
                                     encoding:NSISOLatin1StringEncoding];
    if (![self isValidCheatText:text]) return MKCheatImportResultInvalid;
    NSURL *dest = [cheatsDirectory URLByAppendingPathComponent:
        [NSString stringWithFormat:@"%016llX.txt",
                                   (unsigned long long)titleID]];
    if (!forceOverwrite &&
        [NSFileManager.defaultManager fileExistsAtPath:dest.path])
        return MKCheatImportResultNeedsOverwrite;
    [NSFileManager.defaultManager createDirectoryAtURL:cheatsDirectory
                           withIntermediateDirectories:YES
                                            attributes:nil error:nil];
    return [data writeToURL:dest options:NSDataWritingAtomic error:nil]
        ? MKCheatImportResultImported : MKCheatImportResultFailed;
}

+ (NSDictionary<NSString *, NSData *> *)zipEntriesAtURL:(NSURL *)url
                                              maxEntries:(NSUInteger)maxEntries
                                           maxTotalBytes:(NSUInteger)maxTotalBytes
                                                   error:(NSError **)error {
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSData *zipData = [NSData dataWithContentsOfURL:url];
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (!zipData) {
        if (error) *error = MKError(NSLocalizedString(@"error.file.unreadable", nil));
        return nil;
    }
    NSArray<MKZipEntry *> *entries =
        ReadZipLimited(zipData, maxEntries, maxTotalBytes, error);
    if (!entries) return nil;
    NSMutableDictionary<NSString *, NSData *> *result =
        [NSMutableDictionary dictionary];
    for (MKZipEntry *entry in entries) {
        NSArray<NSString *> *parts =
            [entry.path componentsSeparatedByString:@"/"];
        if ([entry.path hasPrefix:@"/"] || [parts containsObject:@".."] ||
            [entry.path rangeOfString:@"\\"].location != NSNotFound) {
            if (error)
                *error = MKError(NSLocalizedString(@"error.zip.badDirectory", nil));
            return nil;
        }
        result[entry.path] = entry.data;
    }
    return result;
}

@end
