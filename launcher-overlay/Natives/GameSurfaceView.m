#import "GameSurfaceView.h"
#import "LauncherPreferences.h"
#import "PLProfiles.h"
#import "utils.h"
#import <QuartzCore/QuartzCore.h>

@interface Ame248FPSMetalLayer : CAMetalLayer
@end

@implementation Ame248FPSMetalLayer

- (id<CAMetalDrawable>)nextDrawable {
    ame223_bg_park_wait("metal_nextDrawable");
    id<CAMetalDrawable> drawable = [super nextDrawable];
    if (drawable != nil && pojavIsActualVulkanPath()) {
        pojavIncrementFpsCounter();
    }
    return drawable;
}

@end

@interface GameSurfaceView()
@end

@implementation GameSurfaceView

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    self.layer.drawsAsynchronously = YES;
    self.layer.opaque = YES;

    return self;
}

+ (Class)layerClass {
    NSString *renderer = [PLProfiles resolveKeyForCurrentProfile:@"renderer"];
    if ([renderer hasPrefix:@"libOSMesa"]) {
        return CALayer.class;
    } else if ([renderer isEqualToString:@ RENDERER_NAME_VULKAN]) {
        // MoltenVK needs a CAMetalLayer-backed surface directly; park on bg & count Vulkan frames.
        return Ame248FPSMetalLayer.class;
    } else {
        return Ame248FPSMetalLayer.class;
    }
}

@end
