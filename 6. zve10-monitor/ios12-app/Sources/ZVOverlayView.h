#import <UIKit/UIKit.h>
#import "ZVTypes.h"

@interface ZVOverlayView : UIView

@property (nonatomic, assign) CGRect videoRect;
@property (nonatomic, assign) ZVGridMode gridMode;
@property (nonatomic, assign) ZVAspectRatio aspectRatio;
@property (nonatomic, assign) float maskAlpha;
@property (nonatomic, assign) BOOL showHistogram;
@property (nonatomic, assign) BOOL falseColor;

- (void)updateHistogramBins:(const int32_t * _Nonnull)bins64;

@end
