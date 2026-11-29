#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString * const AMEMetal4PackTypeIdentifier;
FOUNDATION_EXPORT NSString * const AMEShaderPackLibraryDidChange;
FOUNDATION_EXPORT NSArray<NSString *> *AMEMetal4PackFiles(void);
FOUNDATION_EXPORT NSArray<UTType *> *AMEShaderPackPickerTypes(void);
FOUNDATION_EXPORT NSString *AMEShaderPackText(NSString *english, NSString *chinese);
FOUNDATION_EXPORT void AMEImportShaderPacks(NSArray<NSURL *> *urls, NSString *gameDirectory,
    void (^completion)(NSUInteger imported, NSArray<NSString *> *errors));
FOUNDATION_EXPORT void AMEShowShaderPackImportResult(UIViewController *presenter,
    NSUInteger imported, NSArray<NSString *> *errors);

NS_ASSUME_NONNULL_END
