#import "ShaderPackImporter.h"
#import "UnzipKit.h"
#import "utils.h"

NSString * const AMEMetal4PackTypeIdentifier = @"org.angelauramc.amethyst.metal4pack";
static NSString * const AMEShaderPackErrorDomain = @"AMEShaderPackImport";
NSString * const AMEShaderPackLibraryDidChange = @"AMEShaderPackLibraryDidChange";
static const NSUInteger AMEMaxManifestBytes = 65536;

NSString *AMEShaderPackText(NSString *english, NSString *chinese) {
    return [AmeLauncherEffectiveLanguageCode() hasPrefix:@"zh"] ? chinese : english;
}

NSArray<UTType *> *AMEShaderPackPickerTypes(void) {
    UTType *metal4Type = [UTType typeWithIdentifier:AMEMetal4PackTypeIdentifier];
    return metal4Type ? @[metal4Type, UTTypeZIP] : @[UTTypeZIP];
}

static NSURL *Metal4PackDirectory(void) {
    const char *home = getenv("POJAV_HOME");
    if (!home || !*home) return nil;
    return [[NSURL fileURLWithPath:@(home) isDirectory:YES] URLByAppendingPathComponent:@"metal4packs" isDirectory:YES];
}

NSArray<NSString *> *AMEMetal4PackFiles(void) {
    NSURL *directory = Metal4PackDirectory();
    if (!directory) return @[];
    NSMutableArray<NSString *> *files = [NSMutableArray array];
    NSArray<NSURL *> *urls = [NSFileManager.defaultManager contentsOfDirectoryAtURL:directory
        includingPropertiesForKeys:@[NSURLIsRegularFileKey] options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
    for (NSURL *url in urls) {
        NSNumber *regular = nil;
        if ([url.pathExtension.lowercaseString isEqualToString:@"metal4pack"] &&
            [url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil] && regular.boolValue) {
            [files addObject:url.path];
        }
    }
    [files sortUsingSelector:@selector(localizedStandardCompare:)];
    return files;
}

static NSError *ImportError(NSString *english, NSString *chinese) {
    return [NSError errorWithDomain:AMEShaderPackErrorDomain code:1 userInfo:@{
        NSLocalizedDescriptionKey: AMEShaderPackText(english, chinese)
    }];
}

static BOOL SafeArchivePath(NSString *path) {
    if (path.length == 0 || [path hasPrefix:@"/"] || [path containsString:@"\\"] ||
        [path rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) {
        return NO;
    }
    for (NSString *component in [path componentsSeparatedByString:@"/"]) {
        if (component.length == 0 || [component isEqualToString:@"."] || [component isEqualToString:@".."]) {
            return NO;
        }
    }
    return YES;
}

static BOOL ManifestEntryExists(NSDictionary *manifest, NSDictionary<NSString *, UZKFileInfo *> *entries,
                                NSString *key, NSString *extension) {
    NSString *path = manifest[key];
    if (![path isKindOfClass:NSString.class] || !SafeArchivePath(path) ||
        ![path.pathExtension.lowercaseString isEqualToString:extension]) {
        return NO;
    }
    UZKFileInfo *entry = entries[path];
    return entry != nil && !entry.isDirectory && entry.uncompressedSize > 0;
}

static NSString *ClassifyArchive(NSURL *url, NSError **error) {
    UZKArchive *archive = [[UZKArchive alloc] initWithURL:url error:error];
    NSArray<UZKFileInfo *> *files = [archive listFileInfo:error];
    if (!archive || !files) return nil;

    NSMutableDictionary<NSString *, UZKFileInfo *> *entries = [NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *entryNames = [NSMutableSet set];
    BOOL hasShaders = NO;
    for (UZKFileInfo *file in files) {
        NSString *path = file.filename;
        NSString *canonical = path.precomposedStringWithCanonicalMapping;
        if (!SafeArchivePath(path) || file.isEncryptedWithPassword || [entryNames containsObject:canonical]) {
            *error = ImportError(@"The ZIP contains an unsafe, duplicate, or password-protected entry.",
                                 @"ZIP 含无效路径、重复或受密码保护的条目。");
            return nil;
        }
        [entryNames addObject:canonical];
        entries[path] = file;
        if (!file.isDirectory && [path hasPrefix:@"shaders/"]) hasShaders = YES;
    }

    UZKFileInfo *pipeline = entries[@"pipeline.json"];
    if (!pipeline && hasShaders) return @"zip";
    if (!pipeline || pipeline.isDirectory || pipeline.uncompressedSize == 0 ||
        pipeline.uncompressedSize > AMEMaxManifestBytes || hasShaders) {
        *error = ImportError(@"Expected a root pipeline.json or a shaders/ directory in the ZIP.",
                             @"ZIP 根目录必须含有效的 pipeline.json 或 shaders/ 目录。");
        return nil;
    }

    NSMutableData *data = [NSMutableData dataWithCapacity:(NSUInteger)pipeline.uncompressedSize];
    NSProgress *progress = [NSProgress discreteProgressWithTotalUnitCount:(int64_t)pipeline.uncompressedSize];
    archive.progress = progress;
    BOOL extracted = [archive extractBufferedDataFromFile:@"pipeline.json" error:error
        action:^(NSData *chunk, CGFloat percent) {
            (void)percent;
            if (chunk.length > AMEMaxManifestBytes - data.length) {
                [progress cancel];
                return;
            }
            [data appendData:chunk];
        }];
    if (!extracted || progress.cancelled) {
        if (!*error) *error = ImportError(@"Cannot read pipeline.json.", @"无法读取 pipeline.json。");
        return nil;
    }
    id value = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (![value isKindOfClass:NSDictionary.class]) {
        if (!*error) *error = ImportError(@"pipeline.json must be a JSON object.", @"pipeline.json 必须是 JSON 对象。");
        return nil;
    }

    NSDictionary *manifest = value;
    id version = manifest[@"formatVersion"];
    id packageID = manifest[@"id"];
    id lightingEntry = manifest[@"lighting"];
    id requires = manifest[@"requires"];
    BOOL supportedVersion = [version isKindOfClass:NSNumber.class] &&
        CFGetTypeID((__bridge CFTypeRef)version) != CFBooleanGetTypeID() &&
        [version isEqualToNumber:@1];
    if (!supportedVersion) {
        *error = ImportError(@"Only Metal 4 pack format version 1 is supported.", @"仅支持 Metal 4 光影包格式第 1 版。");
        return nil;
    }
    if (![packageID isKindOfClass:NSString.class] || [packageID length] == 0 ||
        ![lightingEntry isKindOfClass:NSString.class] || [lightingEntry length] == 0 ||
        (requires && ![requires isKindOfClass:NSArray.class])) {
        *error = ImportError(@"The Metal 4 pack manifest has invalid ID, entry point, or requirements.",
                             @"Metal 4 光影包清单中的 ID、着色入口或能力声明无效。");
        return nil;
    }
    for (id capability in requires ?: @[]) {
        if (![capability isEqual:@"rayTracing"]) {
            *error = ImportError(@"The Metal 4 pack requires an unrecognized rendering capability.",
                                 @"Metal 4 光影包声明的渲染能力无法识别。");
            return nil;
        }
    }
    if (!ManifestEntryExists(manifest, entries, @"library", @"metallib") &&
        !ManifestEntryExists(manifest, entries, @"source", @"metal")) {
        *error = ImportError(@"The manifest must name an existing .metallib or .metal file.",
                             @"清单必须指定包内已有的 .metallib 或 .metal 文件。");
        return nil;
    }
    return @"metal4pack";
}

static BOOL CopyProviderFile(NSURL *source, NSURL *staged, NSError **error) {
    BOOL scoped = [source startAccessingSecurityScopedResource];
    __block BOOL copied = NO;
    __block NSError *copyError = nil;
    NSError *readError = nil;
    NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    [coordinator coordinateReadingItemAtURL:source options:NSFileCoordinatorReadingWithoutChanges
        error:&readError byAccessor:^(NSURL *readable) {
            NSNumber *regular = nil;
            NSNumber *symlink = nil;
            if (![readable getResourceValue:&regular forKey:NSURLIsRegularFileKey error:&copyError] ||
                ![readable getResourceValue:&symlink forKey:NSURLIsSymbolicLinkKey error:&copyError]) {
                return;
            }
            if (!regular.boolValue || symlink.boolValue) {
                copyError = ImportError(@"Choose a shader pack file.", @"请选择光影包文件。");
                return;
            }
            copied = [NSFileManager.defaultManager copyItemAtURL:readable toURL:staged error:&copyError];
        }];
    if (scoped) [source stopAccessingSecurityScopedResource];
    if (!copied) *error = readError ?: copyError;
    return copied;
}

static BOOL InstallArchive(NSURL *staged, NSURL *source, NSString *gameDirectory, NSError **error) {
    NSString *extension = ClassifyArchive(staged, error);
    if (!extension) return NO;

    NSURL *destinationDirectory;
    if ([extension isEqualToString:@"metal4pack"]) {
        destinationDirectory = Metal4PackDirectory();
    } else if (gameDirectory.length > 0) {
        destinationDirectory = [[NSURL fileURLWithPath:gameDirectory isDirectory:YES]
            URLByAppendingPathComponent:@"shaderpacks" isDirectory:YES];
    }
    if (!destinationDirectory) {
        *error = ImportError(@"The selected game's shader directory is unavailable.",
                             @"当前游戏的光影目录不可用。");
        return NO;
    }
    NSFileManager *files = NSFileManager.defaultManager;
    if (![files createDirectoryAtURL:destinationDirectory withIntermediateDirectories:YES attributes:nil error:error]) {
        return NO;
    }

    NSString *baseName = source.lastPathComponent.stringByDeletingPathExtension;
    if (baseName.length == 0) baseName = @"shader";
    NSString *fileName = [baseName stringByAppendingPathExtension:extension];
    NSURL *destination = [destinationDirectory URLByAppendingPathComponent:fileName];
    for (NSUInteger copy = 2; [files fileExistsAtPath:destination.path]; ++copy) {
        fileName = [[NSString stringWithFormat:@"%@ (%lu)", baseName, (unsigned long)copy]
            stringByAppendingPathExtension:extension];
        destination = [destinationDirectory URLByAppendingPathComponent:fileName];
    }
    return [files moveItemAtURL:staged toURL:destination error:error];
}

void AMEImportShaderPacks(NSArray<NSURL *> *urls, NSString *gameDirectory,
                          void (^completion)(NSUInteger, NSArray<NSString *> *)) {
    static dispatch_queue_t importQueue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        importQueue = dispatch_queue_create("org.angelauramc.amethyst.shader-import", DISPATCH_QUEUE_SERIAL);
    });
    dispatch_async(importQueue, ^{
        NSFileManager *manager = NSFileManager.defaultManager;
        NSUInteger imported = 0;
        NSMutableArray<NSString *> *errors = [NSMutableArray array];
        for (NSURL *url in urls) {
            @autoreleasepool {
                NSError *error = nil;
                NSURL *folder = [manager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
                NSURL *staged = [folder URLByAppendingPathComponent:@"shader.zip"];
                BOOL folderCreated = [manager createDirectoryAtURL:folder withIntermediateDirectories:NO attributes:nil error:&error];
                if (folderCreated && CopyProviderFile(url, staged, &error) &&
                    InstallArchive(staged, url, gameDirectory, &error)) {
                    ++imported;
                } else {
                    NSString *reason = error.localizedDescription ?: AMEShaderPackText(@"Invalid ZIP.", @"ZIP 无效。");
                    [errors addObject:[NSString stringWithFormat:@"%@ — %@", url.lastPathComponent, reason]];
                }
                if (folderCreated) [manager removeItemAtURL:folder error:nil];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (imported) {
                [NSNotificationCenter.defaultCenter postNotificationName:AMEShaderPackLibraryDidChange object:nil];
            }
            completion(imported, errors);
        });
    });
}

void AMEShowShaderPackImportResult(UIViewController *presenter, NSUInteger imported, NSArray<NSString *> *errors) {
    if (!presenter.viewIfLoaded.window) return;
    while (presenter.presentedViewController && !presenter.presentedViewController.isBeingDismissed) {
        presenter = presenter.presentedViewController;
    }
    NSString *title = AMEShaderPackText(@"Shader pack import", @"导入光影");
    NSString *countFormat = AMEShaderPackText(@"Imported %lu pack(s).", @"已导入 %lu 个光影包。");
    NSString *message = [NSString stringWithFormat:countFormat, (unsigned long)imported];
    if (errors.count) message = [@[message, [errors componentsJoinedByString:@"\n"]] componentsJoinedByString:@"\n\n"];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:AMEShaderPackText(@"OK", @"好") style:UIAlertActionStyleCancel handler:nil]];
    [presenter presentViewController:alert animated:YES completion:nil];
}
