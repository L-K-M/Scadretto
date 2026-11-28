#import "ScadrettoDocumentBase.h"

@implementation ScadrettoDocumentBase
- (instancetype)init {
    return [super init];
}
@end

@implementation ScadrettoDocumentController {
    NSString *_openSCADType;
}

- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _openSCADType = [self.defaultType copy];
    }
    return self;
}

// AppKit also calls this method on its document opening queue. The type is set once at launch.
- (NSString *)typeForContentsOfURL:(NSURL *)url error:(NSError **)outError {
    // Launch Services can resolve .scad to a type registered by another editor or an old build.
    if (_openSCADType != nil && url.isFileURL && !url.hasDirectoryPath &&
        [url.pathExtension caseInsensitiveCompare:@"scad"] == NSOrderedSame) {
        return _openSCADType;
    }
    return [super typeForContentsOfURL:url error:outError];
}
@end
