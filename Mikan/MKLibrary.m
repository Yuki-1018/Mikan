#import "MKLibrary.h"

@implementation MKLibrary

+ (instancetype)sharedLibrary {
    static MKLibrary *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [MKLibrary new]; });
    return shared;
}

- (NSURL *)documentsDirectory {
    return [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                inDomains:NSUserDomainMask].firstObject;
}

- (NSURL *)gamesDirectory  { return [self.documentsDirectory URLByAppendingPathComponent:@"Games" isDirectory:YES]; }
- (NSURL *)systemDirectory { return [self.documentsDirectory URLByAppendingPathComponent:@"System" isDirectory:YES]; }
- (NSURL *)savesDirectory  { return [self.documentsDirectory URLByAppendingPathComponent:@"Saves" isDirectory:YES]; }
- (NSURL *)statesDirectory { return [self.documentsDirectory URLByAppendingPathComponent:@"States" isDirectory:YES]; }
- (NSURL *)cheatsDirectory { return [self.documentsDirectory URLByAppendingPathComponent:@"Cheats" isDirectory:YES]; }

- (NSURL *)coreUserDirectory {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                          inDomains:NSUserDomainMask].firstObject;
    return [[support URLByAppendingPathComponent:@"Mikan" isDirectory:YES]
               URLByAppendingPathComponent:@"Core" isDirectory:YES];
}

- (void)prepareDirectories {
    // Bundled self-made demo homebrew so the app is usable (and reviewable)
    // before importing anything. Copied once; user may delete it.
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![defaults boolForKey:@"MKDemoInstalled"]) {
        NSURL *demo = [NSBundle.mainBundle URLForResource:@"mikan-test"
                                            withExtension:@"3dsx"];
        NSURL *dest = [self.gamesDirectory
            URLByAppendingPathComponent:@"Mikan Test.3dsx"];
        if (demo && ![NSFileManager.defaultManager fileExistsAtPath:dest.path]) {
            [NSFileManager.defaultManager createDirectoryAtURL:self.gamesDirectory
                                   withIntermediateDirectories:YES
                                                    attributes:nil
                                                         error:nil];
            if ([NSFileManager.defaultManager copyItemAtURL:demo toURL:dest error:nil])
                [defaults setBool:YES forKey:@"MKDemoInstalled"];
        }
    }
    for (NSURL *dir in @[self.gamesDirectory, self.systemDirectory, self.savesDirectory,
                         self.statesDirectory, self.cheatsDirectory, self.coreUserDirectory]) {
        [NSFileManager.defaultManager createDirectoryAtURL:dir
                               withIntermediateDirectories:YES
                                                attributes:nil
                                                     error:nil];
    }
}

+ (BOOL)isGameFileURL:(NSURL *)url {
    static NSSet<NSString *> *extensions;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        extensions = [NSSet setWithArray:@[@"3ds", @"cci", @"cxi", @"3dsx", @"app",
                                           @"bcxi", @"bcci", @"bcia", @"cia"]];
    });
    return [extensions containsObject:url.pathExtension.lowercaseString];
}

- (NSArray<NSURL *> *)gameFiles {
    NSArray<NSURL *> *contents =
        [NSFileManager.defaultManager contentsOfDirectoryAtURL:self.gamesDirectory
                                    includingPropertiesForKeys:nil
                                                       options:NSDirectoryEnumerationSkipsHiddenFiles
                                                         error:nil] ?: @[];
    NSMutableArray<NSURL *> *games = [NSMutableArray array];
    for (NSURL *url in contents) {
        if ([MKLibrary isGameFileURL:url]) [games addObject:url];
    }
    // Installed titles (CIA games) live on the core SD card:
    // sdmc/Nintendo 3DS/<id0>/<id1>/title/00040000/<lo>/content/*.app
    // Updates (0004000e) and DLC (0004008c) are not listed; the core
    // applies them to the base game automatically.
    NSURL *sdmc = [self.coreUserDirectory URLByAppendingPathComponent:@"sdmc" isDirectory:YES];
    NSDirectoryEnumerator<NSURL *> *walker =
        [NSFileManager.defaultManager enumeratorAtURL:sdmc
                           includingPropertiesForKeys:@[NSURLFileSizeKey]
                                              options:NSDirectoryEnumerationSkipsHiddenFiles
                                         errorHandler:nil];
    NSMutableDictionary<NSString *, NSURL *> *installed = [NSMutableDictionary dictionary];
    for (NSURL *url in walker) {
        NSArray<NSString *> *parts = url.pathComponents;
        if (![url.pathExtension.lowercaseString isEqualToString:@"app"]) continue;
        NSUInteger titleIdx = [parts indexOfObject:@"title"];
        if (titleIdx == NSNotFound || titleIdx + 2 >= parts.count) continue;
        if (![parts[titleIdx + 1] isEqualToString:@"00040000"]) continue;
        NSString *key = parts[titleIdx + 2];
        NSURL *existing = installed[key];
        if (!existing) { installed[key] = url; continue; }
        NSNumber *a = nil, *b = nil;
        [url getResourceValue:&a forKey:NSURLFileSizeKey error:nil];
        [existing getResourceValue:&b forKey:NSURLFileSizeKey error:nil];
        if (a.longLongValue > b.longLongValue) installed[key] = url;
    }
    [games addObjectsFromArray:installed.allValues];
    [games sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
        return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
    }];
    return games;
}

- (NSURL *)importGameFileAtURL:(NSURL *)url error:(NSError **)error {
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSURL *destination = [self.gamesDirectory URLByAppendingPathComponent:url.lastPathComponent];
    if ([NSFileManager.defaultManager fileExistsAtPath:destination.path]) {
        [NSFileManager.defaultManager removeItemAtURL:destination error:nil];
    }
    BOOL ok = [NSFileManager.defaultManager copyItemAtURL:url toURL:destination error:error];
    if (scoped) [url stopAccessingSecurityScopedResource];
    return ok ? destination : nil;
}

- (BOOL)removeGameFileAtURL:(NSURL *)url error:(NSError **)error {
    return [NSFileManager.defaultManager removeItemAtURL:url error:error];
}

- (NSURL *)aesKeysURL {
    // Current Azahar reads sysdata/keys.txt; the import UI also accepts
    // the legacy aes_keys.txt name and stores it under the current name.
    return [self.systemDirectory URLByAppendingPathComponent:@"keys.txt"];
}

- (BOOL)hasAESKeys {
    return [NSFileManager.defaultManager fileExistsAtPath:self.aesKeysURL.path];
}

- (NSInteger)validateAESKeysAtURL:(NSURL *)url {
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSString *text = [NSString stringWithContentsOfURL:url
                                              encoding:NSUTF8StringEncoding
                                                 error:nil];
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (!text) return -1;
    NSCharacterSet *hex = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"];
    NSInteger count = 0;
    for (NSString *rawLine in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *line = [rawLine stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (line.length == 0 || [line hasPrefix:@"#"] || [line hasPrefix:@";"]) continue;
        NSRange eq = [line rangeOfString:@"="];
        if (eq.location == NSNotFound) return -1;
        NSString *name = [[line substringToIndex:eq.location]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        NSString *value = [[line substringFromIndex:eq.location + 1]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (name.length == 0 || value.length == 0 || (value.length % 2) != 0) return -1;
        if ([value rangeOfCharacterFromSet:hex.invertedSet].location != NSNotFound) return -1;
        count++;
    }
    return count > 0 ? count : -1;
}

- (BOOL)importAESKeysAtURL:(NSURL *)url error:(NSError **)error {
    if ([self validateAESKeysAtURL:url] < 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"MKLibrary" code:1 userInfo:@{
                NSLocalizedDescriptionKey: NSLocalizedString(@"error.keys.invalidFormat", nil)
            }];
        }
        return NO;
    }
    BOOL scoped = [url startAccessingSecurityScopedResource];
    if ([NSFileManager.defaultManager fileExistsAtPath:self.aesKeysURL.path]) {
        [NSFileManager.defaultManager removeItemAtURL:self.aesKeysURL error:nil];
    }
    BOOL ok = [NSFileManager.defaultManager copyItemAtURL:url toURL:self.aesKeysURL error:error];
    if (scoped) [url stopAccessingSecurityScopedResource];
    return ok;
}

@end
