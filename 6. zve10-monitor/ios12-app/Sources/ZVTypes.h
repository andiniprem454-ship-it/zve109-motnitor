#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, ZVSourceMode) {
    ZVSourceModeSimulator = 0,
    ZVSourceModeSonyWiFi = 1,
    ZVSourceModeCustomMJPEG = 2
};

typedef NS_ENUM(NSInteger, ZVSimFeed) {
    ZVSimFeedNormal = 0,
    ZVSimFeedSLog3Flat = 1,
    ZVSimFeedSunnyCast = 2
};

typedef NS_ENUM(NSInteger, ZVLutPreset) {
    ZVLutPresetRaw = 0,
    ZVLutPresetNatural = 1,
    ZVLutPresetSLog2 = 2,
    ZVLutPresetSLog3 = 3,
    ZVLutPresetHLG = 4,
    ZVLutPresetFixSunny = 5,
    ZVLutPresetWarmCine = 6
};

typedef NS_ENUM(NSInteger, ZVPeakingColor) {
    ZVPeakingColorOff = 0,
    ZVPeakingColorRed = 1,
    ZVPeakingColorGreen = 2,
    ZVPeakingColorYellow = 3
};

typedef NS_ENUM(NSInteger, ZVAspectRatio) {
    ZVAspectRatioOff = 0,
    ZVAspectRatio16x9 = 1,
    ZVAspectRatio9x16 = 2,
    ZVAspectRatio4x5 = 3,
    ZVAspectRatio239 = 4
};

typedef NS_ENUM(NSInteger, ZVGridMode) {
    ZVGridModeOff = 0,
    ZVGridMode3x3 = 1,
    ZVGridModeCross = 2,
    ZVGridModeDiagonal = 3
};

@interface ZVMonitorSettings : NSObject

@property (nonatomic, assign) ZVSourceMode sourceMode;
@property (nonatomic, assign) ZVSimFeed simFeed;

// Color & LUT
@property (nonatomic, assign) ZVLutPreset preset;
@property (nonatomic, assign) float lutMix;       // 0..100
@property (nonatomic, assign) float exposure;     // -100..100
@property (nonatomic, assign) float contrast;     // -50..80
@property (nonatomic, assign) float saturation;   // 0..200
@property (nonatomic, assign) float temp;         // -50..50
@property (nonatomic, assign) float tint;         // -50..50

// Optional 3D .cube LUT
@property (nonatomic, assign) NSInteger cubeSize;
@property (nonatomic, strong, nullable) NSData *cubeRgbData;
@property (nonatomic, copy, nullable) NSString *cubeName;

// Assist tools
@property (nonatomic, assign) ZVPeakingColor peakingColor;
@property (nonatomic, assign) NSInteger peakThreshold; // 15..90
@property (nonatomic, assign) NSInteger zebraLevel;    // 0, 85, 95
@property (nonatomic, assign) BOOL falseColor;
@property (nonatomic, assign) BOOL showHistogram;
@property (nonatomic, assign) NSInteger procWidth;     // 480, 640, 854

// Guides & Orientation
@property (nonatomic, assign) ZVAspectRatio aspectRatio;
@property (nonatomic, assign) float maskAlpha;         // 0..90
@property (nonatomic, assign) ZVGridMode gridMode;
@property (nonatomic, assign) BOOL mirrorH;
@property (nonatomic, assign) BOOL flipV;

// Viewport tools
@property (nonatomic, assign) BOOL zoom2x;
@property (nonatomic, assign) BOOL frozen;

- (void)applyPresetDefaults:(ZVLutPreset)preset;
- (NSString * _Nonnull)activeLutBadgeTitle;

@end
