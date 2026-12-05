#import <UIKit/UIKit.h>
#import "ZVTypes.h"

@interface ZVImageProcessor : NSObject

+ (BOOL)parseCubeData:(NSData * _Nonnull)fileData
             fileName:(NSString * _Nonnull)fileName
         intoSettings:(ZVMonitorSettings * _Nonnull)settings
                error:(NSError * _Nullable * _Nullable)error;

- (void)rebuild1DLUTForSettings:(ZVMonitorSettings * _Nonnull)settings;

- (nullable CGImageRef)createSimulatorCGImageWithWidth:(NSInteger)width
                                                height:(NSInteger)height
                                               simFeed:(ZVSimFeed)simFeed
                                               timeSec:(double)timeSec CF_RETURNS_RETAINED;

- (nullable UIImage *)processCGImage:(CGImageRef _Nonnull)sourceImage
                            settings:(ZVMonitorSettings * _Nonnull)settings
                         timestampMs:(uint64_t)timestampMs
                      outHistogram64:(int32_t * _Nullable)outHistogram64;

@end
