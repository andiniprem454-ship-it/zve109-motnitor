#import "ZVTypes.h"

@implementation ZVMonitorSettings

- (instancetype)init {
    self = [super init];
    if (self) {
        _sourceMode = ZVSourceModeSimulator;
        _simFeed = ZVSimFeedNormal;
        _lutMix = 100.0f;
        [self applyPresetDefaults:ZVLutPresetNatural];

        _peakingColor = ZVPeakingColorOff;
        _peakThreshold = 38;
        _zebraLevel = 0;
        _falseColor = NO;
        _showHistogram = YES;
        _procWidth = 640;

        _aspectRatio = ZVAspectRatioOff;
        _maskAlpha = 60.0f;
        _gridMode = ZVGridMode3x3;
        _mirrorH = NO;
        _flipV = NO;
        _zoom2x = NO;
        _frozen = NO;
    }
    return self;
}

- (void)applyPresetDefaults:(ZVLutPreset)preset {
    _preset = preset;
    switch (preset) {
        case ZVLutPresetRaw:
            _exposure = 0.0f; _contrast = 0.0f; _saturation = 100.0f; _temp = 0.0f; _tint = 0.0f;
            break;
        case ZVLutPresetNatural:
            _exposure = 0.0f; _contrast = 6.0f; _saturation = 108.0f; _temp = 0.0f; _tint = 0.0f;
            break;
        case ZVLutPresetSLog2:
            _exposure = 12.0f; _contrast = 28.0f; _saturation = 138.0f; _temp = 2.0f; _tint = 0.0f;
            break;
        case ZVLutPresetSLog3:
            _exposure = 16.0f; _contrast = 34.0f; _saturation = 148.0f; _temp = 2.0f; _tint = 0.0f;
            break;
        case ZVLutPresetHLG:
            _exposure = 4.0f; _contrast = 18.0f; _saturation = 122.0f; _temp = 0.0f; _tint = 0.0f;
            break;
        case ZVLutPresetFixSunny:
            _exposure = -8.0f; _contrast = -14.0f; _saturation = 94.0f; _temp = 8.0f; _tint = 10.0f;
            break;
        case ZVLutPresetWarmCine:
            _exposure = 2.0f; _contrast = 16.0f; _saturation = 112.0f; _temp = 16.0f; _tint = -4.0f;
            break;
    }
}

- (NSString *)activeLutBadgeTitle {
    if (self.cubeRgbData && self.cubeName.length > 0) {
        return [NSString stringWithFormat:@"3D: %@", self.cubeName];
    }
    switch (self.preset) {
        case ZVLutPresetRaw:      return @"Raw";
        case ZVLutPresetNatural:  return @"Natural";
        case ZVLutPresetSLog2:    return @"S-Log2";
        case ZVLutPresetSLog3:    return @"S-Log3";
        case ZVLutPresetHLG:      return @"HLG 709";
        case ZVLutPresetFixSunny: return @"FixSunny";
        case ZVLutPresetWarmCine: return @"WarmCine";
    }
    return @"Natural";
}

@end
