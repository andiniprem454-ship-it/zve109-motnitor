#import "ZVImageProcessor.h"
#import <math.h>

typedef struct {
    float gamma;
    float lift;
    float gain;
    float sCurve;
} ZVPresetCurve;

static ZVPresetCurve ZVCurveForPreset(ZVLutPreset preset) {
    switch (preset) {
        case ZVLutPresetRaw:      return (ZVPresetCurve){ 1.00f,   0.0f, 1.00f,  0.00f };
        case ZVLutPresetNatural:  return (ZVPresetCurve){ 0.96f,   0.0f, 1.03f,  0.12f };
        case ZVLutPresetSLog2:    return (ZVPresetCurve){ 0.82f, -14.0f, 1.28f,  0.35f };
        case ZVLutPresetSLog3:    return (ZVPresetCurve){ 0.78f, -18.0f, 1.35f,  0.42f };
        case ZVLutPresetHLG:      return (ZVPresetCurve){ 0.88f,  -6.0f, 1.15f,  0.25f };
        case ZVLutPresetFixSunny: return (ZVPresetCurve){ 1.14f,   4.0f, 0.96f, -0.10f };
        case ZVLutPresetWarmCine: return (ZVPresetCurve){ 0.94f,  -4.0f, 1.08f,  0.22f };
    }
    return (ZVPresetCurve){ 1.00f, 0.0f, 1.00f, 0.00f };
}

static inline uint8_t ZVClampByte(int v) {
    if (v < 0) return 0;
    if (v > 255) return 255;
    return (uint8_t)v;
}

static inline uint8_t ZVClampFloatByte(float v) {
    if (v <= 0.0f) return 0;
    if (v >= 255.0f) return 255;
    return (uint8_t)(v + 0.5f);
}

@interface ZVImageProcessor () {
    uint8_t _lutR[256];
    uint8_t _lutG[256];
    uint8_t _lutB[256];

    uint8_t *_rgbaBuf;
    size_t _rgbaBufCapacity;

    uint8_t *_lumaBuf;
    size_t _lumaBufCapacity;

    uint8_t *_simBuf;
    size_t _simBufCapacity;
}
@end

@implementation ZVImageProcessor

- (instancetype)init {
    self = [super init];
    if (self) {
        for (int i = 0; i < 256; i++) {
            _lutR[i] = (uint8_t)i;
            _lutG[i] = (uint8_t)i;
            _lutB[i] = (uint8_t)i;
        }
    }
    return self;
}

- (void)dealloc {
    if (_rgbaBuf) { free(_rgbaBuf); _rgbaBuf = NULL; }
    if (_lumaBuf) { free(_lumaBuf); _lumaBuf = NULL; }
    if (_simBuf) { free(_simBuf); _simBuf = NULL; }
}

+ (BOOL)parseCubeData:(NSData *)fileData
             fileName:(NSString *)fileName
         intoSettings:(ZVMonitorSettings *)settings
                error:(NSError **)error {
    NSString *text = [[NSString alloc] initWithData:fileData encoding:NSUTF8StringEncoding];
    if (!text) {
        text = [[NSString alloc] initWithData:fileData encoding:NSISOLatin1StringEncoding];
    }
    if (!text) {
        if (error) {
            *error = [NSError errorWithDomain:@"ZVMonitor" code:1 userInfo:@{NSLocalizedDescriptionKey: @"File tidak bisa dibaca sebagai teks"}];
        }
        return NO;
    }

    NSInteger size = 0;
    NSMutableData *rgbData = [NSMutableData data];
    NSArray<NSString *> *lines = [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];

    for (NSString *rawLine in lines) {
        NSString *line = [rawLine stringByTrimmingCharactersInSet:ws];
        if (line.length == 0 || [line hasPrefix:@"#"]) continue;
        if ([line hasPrefix:@"LUT_3D_SIZE"]) {
            NSArray<NSString *> *parts = [line componentsSeparatedByCharactersInSet:ws];
            for (NSInteger i = 1; i < (NSInteger)parts.count; i++) {
                if (parts[i].length > 0) {
                    size = [parts[i] integerValue];
                    break;
                }
            }
            continue;
        }
        unichar firstChar = [line characterAtIndex:0];
        if ((firstChar >= 'A' && firstChar <= 'Z') || (firstChar >= 'a' && firstChar <= 'z') || firstChar == '_') {
            continue;
        }
        NSArray<NSString *> *parts = [line componentsSeparatedByCharactersInSet:ws];
        float vals[3] = {0, 0, 0};
        int found = 0;
        for (NSString *p in parts) {
            if (p.length == 0) continue;
            vals[found++] = [p floatValue];
            if (found == 3) break;
        }
        if (found == 3) {
            uint8_t triple[3] = {
                ZVClampFloatByte(vals[0] * 255.0f),
                ZVClampFloatByte(vals[1] * 255.0f),
                ZVClampFloatByte(vals[2] * 255.0f)
            };
            [rgbData appendBytes:triple length:3];
        }
    }

    NSUInteger expectedBytes = (size >= 2) ? (NSUInteger)(size * size * size * 3) : 0;
    if (size < 2 || rgbData.length < expectedBytes) {
        if (error) {
            *error = [NSError errorWithDomain:@"ZVMonitor" code:2 userInfo:@{NSLocalizedDescriptionKey: @"Format .cube 3D LUT tidak valid"}];
        }
        return NO;
    }

    settings.cubeSize = size;
    settings.cubeRgbData = rgbData;
    NSString *shortName = [fileName stringByDeletingPathExtension];
    if (shortName.length > 14) shortName = [shortName substringToIndex:14];
    settings.cubeName = shortName;
    return YES;
}

- (void)rebuild1DLUTForSettings:(ZVMonitorSettings *)settings {
    ZVPresetCurve curve = ZVCurveForPreset(settings.preset);
    float mix = settings.lutMix / 100.0f;

    float expGain = powf(2.0f, settings.exposure / 50.0f);
    float conFactor = (settings.contrast + 100.0f) / 100.0f;
    float gamma = 1.0f + (curve.gamma - 1.0f) * mix;
    float lift = curve.lift * mix;
    float gain = 1.0f + (curve.gain - 1.0f) * mix;
    float sCurve = curve.sCurve * mix;

    float tempShiftR = settings.temp * 0.9f;
    float tempShiftB = -settings.temp * 0.9f;
    float tintShiftG = -settings.tint * 0.7f;
    float tintShiftRB = settings.tint * 0.35f;

    for (int i = 0; i < 256; i++) {
        float x = (float)i / 255.0f;
        x = (x + lift / 255.0f) * gain * expGain;
        if (x < 0.0f) x = 0.0f;
        if (x > 1.5f) x = 1.5f;

        float clamped = (x > 1.0f) ? 1.0f : x;
        x = powf(clamped, gamma);

        if (sCurve != 0.0f) {
            float s = x * x * (3.0f - 2.0f * x);
            x = x + (s - x) * sCurve;
        }

        x = (x - 0.5f) * conFactor + 0.5f;
        float base255 = x * 255.0f;

        _lutR[i] = ZVClampFloatByte(base255 + tempShiftR + tintShiftRB);
        _lutG[i] = ZVClampFloatByte(base255 + tintShiftG);
        _lutB[i] = ZVClampFloatByte(base255 + tempShiftB + tintShiftRB);
    }
}

#pragma mark - Built-in Cinema Simulator

- (nullable CGImageRef)createSimulatorCGImageWithWidth:(NSInteger)width
                                                height:(NSInteger)height
                                               simFeed:(ZVSimFeed)simFeed
                                               timeSec:(double)timeSec CF_RETURNS_RETAINED {
    if (width <= 0 || height <= 0) return NULL;
    size_t needed = (size_t)width * (size_t)height * 4;
    if (needed > _simBufCapacity) {
        uint8_t *nb = (uint8_t *)realloc(_simBuf, needed);
        if (!nb) return NULL;
        _simBuf = nb;
        _simBufCapacity = needed;
    }

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(_simBuf, (size_t)width, (size_t)height, 8, (size_t)width * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    if (!ctx) {
        CGColorSpaceRelease(cs);
        return NULL;
    }

    // CoreGraphics bottom-left origin -> flip to top-left coordinates
    CGContextTranslateCTM(ctx, 0, (CGFloat)height);
    CGContextScaleCTM(ctx, 1.0, -1.0);

    CGFloat w = (CGFloat)width;
    CGFloat h = (CGFloat)height;

    // 1. Studio backdrop gradient
    CGFloat bgColors[] = {
        20.0/255.0, 25.0/255.0, 35.0/255.0, 1.0,
        33.0/255.0, 43.0/255.0, 56.0/255.0, 1.0,
        16.0/255.0, 19.0/255.0, 24.0/255.0, 1.0
    };
    CGFloat bgLocs[] = { 0.0, 0.55, 1.0 };
    CGGradientRef bgGrad = CGGradientCreateWithColorComponents(cs, bgColors, bgLocs, 3);
    CGContextDrawLinearGradient(ctx, bgGrad, CGPointMake(0, 0), CGPointMake(w, h), 0);
    CGGradientRelease(bgGrad);

    // Subtle rim glow
    CGFloat rimColors[] = {
        65.0/255.0, 130.0/255.0, 210.0/255.0, 0.35,
        0.0, 0.0, 0.0, 0.0
    };
    CGGradientRef rimGrad = CGGradientCreateWithColorComponents(cs, rimColors, NULL, 2);
    CGContextDrawRadialGradient(ctx, rimGrad, CGPointMake(w * 0.25, h * 0.28), w * 0.02,
                                CGPointMake(w * 0.25, h * 0.28), w * 0.45, 0);
    CGGradientRelease(rimGrad);

    // 2. Specular highlight window (triggers Zebra 85/95%)
    CGRect winRect = CGRectMake(w * 0.72, h * 0.10, w * 0.21, h * 0.26);
    CGContextSaveGState(ctx);
    CGContextClipToRect(ctx, winRect);
    CGFloat winColors[] = {
        1.0, 1.0, 1.0, 1.0,
        0.96, 0.95, 0.91, 1.0,
        0.78, 0.82, 0.87, 1.0
    };
    CGFloat winLocs[] = { 0.0, 0.6, 1.0 };
    CGGradientRef winGrad = CGGradientCreateWithColorComponents(cs, winColors, winLocs, 3);
    CGContextDrawLinearGradient(ctx, winGrad, CGPointMake(winRect.origin.x, winRect.origin.y),
                                CGPointMake(winRect.origin.x, CGRectGetMaxY(winRect)), 0);
    CGGradientRelease(winGrad);
    CGContextRestoreGState(ctx);

    CGContextSetRGBStrokeColor(ctx, 32.0/255.0, 36.0/255.0, 44.0/255.0, 1.0);
    CGContextSetLineWidth(ctx, fmax(2.0, w * 0.006));
    CGContextStrokeRect(ctx, winRect);
    CGContextMoveToPoint(ctx, CGRectGetMidX(winRect), winRect.origin.y);
    CGContextAddLineToPoint(ctx, CGRectGetMidX(winRect), CGRectGetMaxY(winRect));
    CGContextMoveToPoint(ctx, winRect.origin.x, CGRectGetMidY(winRect));
    CGContextAddLineToPoint(ctx, CGRectGetMaxX(winRect), CGRectGetMidY(winRect));
    CGContextStrokePath(ctx);

    // 3. Portrait Subject (Skin tone + gentle motion)
    CGFloat bobY = (CGFloat)(sin(timeSec * 1.4) * (double)(h * 0.012));
    CGFloat cx = w * 0.44;
    CGFloat cy = h * 0.45 + bobY;
    CGFloat headR = h * 0.135;

    // Shoulders
    CGContextSetRGBFillColor(ctx, 45.0/255.0, 58.0/255.0, 75.0/255.0, 1.0);
    CGContextFillEllipseInRect(ctx, CGRectMake(cx - headR * 1.85, cy + headR * 0.90, headR * 3.70, headR * 2.50));

    // Neck
    CGContextSetRGBFillColor(ctx, 207.0/255.0, 160.0/255.0, 126.0/255.0, 1.0);
    CGContextFillRect(ctx, CGRectMake(cx - headR * 0.28, cy + headR * 0.68, headR * 0.56, headR * 0.55));

    // Head radial skin gradient
    CGContextSaveGState(ctx);
    CGContextAddEllipseInRect(ctx, CGRectMake(cx - headR, cy - headR, headR * 2.0, headR * 2.0));
    CGContextClip(ctx);
    CGFloat skinColors[] = {
        241.0/255.0, 198.0/255.0, 165.0/255.0, 1.0,
        217.0/255.0, 164.0/255.0, 127.0/255.0, 1.0,
        169.0/255.0, 116.0/255.0,  85.0/255.0, 1.0
    };
    CGFloat skinLocs[] = { 0.0, 0.65, 1.0 };
    CGGradientRef skinGrad = CGGradientCreateWithColorComponents(cs, skinColors, skinLocs, 3);
    CGContextDrawRadialGradient(ctx, skinGrad, CGPointMake(cx - headR * 0.28, cy - headR * 0.22), headR * 0.1,
                                CGPointMake(cx, cy), headR * 1.05, kCGGradientDrawsAfterEndLocation);
    CGGradientRelease(skinGrad);
    CGContextRestoreGState(ctx);

    // Hair cap
    CGContextSetRGBFillColor(ctx, 27.0/255.0, 28.0/255.0, 34.0/255.0, 1.0);
    CGContextBeginPath(ctx);
    CGContextAddArc(ctx, cx, cy - headR * 0.18, headR * 1.02, (CGFloat)(M_PI * 1.02), (CGFloat)(M_PI * 1.98), 0);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);

    // Eyes + catchlights
    CGContextSetRGBFillColor(ctx, 29.0/255.0, 31.0/255.0, 38.0/255.0, 1.0);
    CGFloat eyeR = headR * 0.09;
    CGContextFillEllipseInRect(ctx, CGRectMake(cx - headR * 0.34 - eyeR, cy - headR * 0.04 - eyeR, eyeR * 2.0, eyeR * 2.0));
    CGContextFillEllipseInRect(ctx, CGRectMake(cx + headR * 0.34 - eyeR, cy - headR * 0.04 - eyeR, eyeR * 2.0, eyeR * 2.0));

    CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 1.0);
    CGFloat catchR = headR * 0.032;
    CGContextFillEllipseInRect(ctx, CGRectMake(cx - headR * 0.31 - catchR, cy - headR * 0.07 - catchR, catchR * 2.0, catchR * 2.0));
    CGContextFillEllipseInRect(ctx, CGRectMake(cx + headR * 0.37 - catchR, cy - headR * 0.07 - catchR, catchR * 2.0, catchR * 2.0));

    // 4. Siemens Star Focus Target (bottom-right)
    CGFloat starX = w * 0.83;
    CGFloat starY = h * 0.68;
    CGFloat starR = h * 0.14;
    CGContextSetRGBFillColor(ctx, 232.0/255.0, 236.0/255.0, 242.0/255.0, 1.0);
    CGContextFillEllipseInRect(ctx, CGRectMake(starX - starR, starY - starR, starR * 2.0, starR * 2.0));

    CGContextSetRGBFillColor(ctx, 20.0/255.0, 22.0/255.0, 27.0/255.0, 1.0);
    const int spokes = 16;
    for (int s = 0; s < spokes; s += 2) {
        CGFloat a1 = (CGFloat)(((double)s / spokes) * M_PI * 2.0 + timeSec * 0.25);
        CGFloat a2 = (CGFloat)(((double)(s + 1) / spokes) * M_PI * 2.0 + timeSec * 0.25);
        CGContextBeginPath(ctx);
        CGContextMoveToPoint(ctx, starX, starY);
        CGContextAddArc(ctx, starX, starY, starR * 0.92, a1, a2, 0);
        CGContextClosePath(ctx);
        CGContextFillPath(ctx);
    }

    // 5. 12-Patch Color Checker (bottom-left)
    static const uint8_t patches[12][3] = {
        {200, 75, 68}, {224, 139, 68}, {232, 201, 72}, {84, 168, 93}, {62, 142, 208}, {141, 95, 211},
        {230, 185, 156}, {255, 255, 255}, {184, 190, 199}, {123, 130, 140}, {69, 74, 84}, {20, 22, 27}
    };
    CGFloat pw = fmax(12.0, floor(w * 0.032));
    CGFloat ph = fmax(10.0, floor(h * 0.045));
    CGFloat startX = floor(w * 0.06);
    CGFloat startY = floor(h * 0.72);
    for (int p = 0; p < 12; p++) {
        int col = p % 6;
        int row = p / 6;
        CGContextSetRGBFillColor(ctx, patches[p][0] / 255.0, patches[p][1] / 255.0, patches[p][2] / 255.0, 1.0);
        CGContextFillRect(ctx, CGRectMake(startX + col * (pw + 2.0), startY + row * (ph + 2.0), pw, ph));
    }

    // Optional pre-degradation to test S-Log3 / FixSunny
    if (simFeed == ZVSimFeedSLog3Flat || simFeed == ZVSimFeedSunnyCast) {
        size_t pxCount = (size_t)width * (size_t)height;
        uint8_t *d = _simBuf;
        if (simFeed == ZVSimFeedSLog3Flat) {
            for (size_t i = 0; i < pxCount; i++) {
                uint8_t r = d[0], g = d[1], b = d[2];
                int l = (r * 77 + g * 150 + b * 29) >> 8;
                d[0] = ZVClampFloatByte(34.0f + (r * 0.42f + l * 0.58f) * 0.62f);
                d[1] = ZVClampFloatByte(34.0f + (g * 0.42f + l * 0.58f) * 0.62f);
                d[2] = ZVClampFloatByte(35.0f + (b * 0.42f + l * 0.58f) * 0.62f);
                d += 4;
            }
        } else {
            for (size_t i = 0; i < pxCount; i++) {
                d[0] = ZVClampFloatByte(((float)d[0] - 128.0f) * 1.24f + 122.0f);
                d[1] = ZVClampFloatByte(((float)d[1] - 128.0f) * 1.26f + 136.0f);
                d[2] = ZVClampFloatByte(((float)d[2] - 128.0f) * 1.24f + 134.0f);
                d += 4;
            }
        }
    }

    CGImageRef outImg = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    return outImg;
}

#pragma mark - Real-Time Color Grading & Video Assists

- (nullable UIImage *)processCGImage:(CGImageRef)sourceImage
                            settings:(ZVMonitorSettings *)settings
                         timestampMs:(uint64_t)timestampMs
                      outHistogram64:(int32_t *)outHistogram64 {
    if (!sourceImage) return nil;

    size_t srcW = CGImageGetWidth(sourceImage);
    size_t srcH = CGImageGetHeight(sourceImage);
    if (srcW == 0 || srcH == 0) return nil;

    NSInteger pw = settings.procWidth > 0 ? settings.procWidth : 640;
    NSInteger ph = (NSInteger)llround((double)pw * ((double)srcH / (double)srcW));
    if (ph < 90) ph = 90;

    size_t pxCount = (size_t)pw * (size_t)ph;
    size_t rgbaNeeded = pxCount * 4;
    if (rgbaNeeded > _rgbaBufCapacity) {
        uint8_t *nb = (uint8_t *)realloc(_rgbaBuf, rgbaNeeded);
        if (!nb) return nil;
        _rgbaBuf = nb;
        _rgbaBufCapacity = rgbaNeeded;
    }
    if (pxCount > _lumaBufCapacity) {
        uint8_t *lb = (uint8_t *)realloc(_lumaBuf, pxCount);
        if (!lb) return nil;
        _lumaBuf = lb;
        _lumaBufCapacity = pxCount;
    }

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(_rgbaBuf, (size_t)pw, (size_t)ph, 8, (size_t)pw * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    if (!ctx) {
        CGColorSpaceRelease(cs);
        return nil;
    }
    CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)pw, (CGFloat)ph), sourceImage);

    if (outHistogram64) {
        memset(outHistogram64, 0, 64 * sizeof(int32_t));
    }

    float satF = settings.saturation / 100.0f;
    BOOL useCube = (settings.cubeRgbData != nil && settings.cubeSize >= 2);
    const uint8_t *cubeBytes = useCube ? (const uint8_t *)settings.cubeRgbData.bytes : NULL;
    NSInteger cubeSz = settings.cubeSize;
    NSInteger cubeMax = cubeSz - 1;
    float mix = settings.lutMix / 100.0f;

    int zebraMin = settings.zebraLevel > 0 ? (int)lroundf(((float)settings.zebraLevel / 100.0f) * 255.0f) : 999;
    int zebraPhase = (int)((timestampMs / 70ULL) & 7ULL);
    BOOL falseColor = settings.falseColor;
    BOOL doPeak = (settings.peakingColor != ZVPeakingColorOff);

    uint8_t *d = _rgbaBuf;
    for (size_t p = 0; p < pxCount; p++) {
        uint8_t r = _lutR[d[0]];
        uint8_t g = _lutG[d[1]];
        uint8_t b = _lutB[d[2]];

        if (useCube && mix > 0.0f && cubeBytes) {
            NSInteger ri = ((NSInteger)r * cubeMax + 127) / 255;
            NSInteger gi = ((NSInteger)g * cubeMax + 127) / 255;
            NSInteger bi = ((NSInteger)b * cubeMax + 127) / 255;
            NSInteger cidx = ((bi * cubeSz + gi) * cubeSz + ri) * 3;
            uint8_t cr = cubeBytes[cidx];
            uint8_t cg = cubeBytes[cidx + 1];
            uint8_t cb = cubeBytes[cidx + 2];
            if (mix >= 0.99f) {
                r = cr; g = cg; b = cb;
            } else {
                r = ZVClampFloatByte(r + (cr - r) * mix);
                g = ZVClampFloatByte(g + (cg - g) * mix);
                b = ZVClampFloatByte(b + (cb - b) * mix);
            }
        }

        int luma = (r * 77 + g * 150 + b * 29) >> 8;
        if (satF != 1.0f) {
            r = ZVClampFloatByte((float)luma + ((float)r - (float)luma) * satF);
            g = ZVClampFloatByte((float)luma + ((float)g - (float)luma) * satF);
            b = ZVClampFloatByte((float)luma + ((float)b - (float)luma) * satF);
            luma = (r * 77 + g * 150 + b * 29) >> 8;
        }

        if (doPeak) {
            _lumaBuf[p] = (uint8_t)luma;
        }
        if (outHistogram64) {
            outHistogram64[luma >> 2]++;
        }

        if (falseColor) {
            float ire = ((float)luma * 100.0f) / 255.0f;
            if (ire >= 92.0f) {
                r = 255; g = 42; b = 42;
            } else if (ire >= 70.0f) {
                r = 255; g = 224; b = 51;
            } else if (ire >= 52.0f && ire <= 58.0f) {
                r = 255; g = 136; b = 184;
            } else if (ire >= 42.0f && ire <= 48.0f) {
                r = 138; g = 143; b = 152;
            } else if (ire <= 10.0f) {
                r = 45; g = 125; b = 255;
            } else {
                r = (uint8_t)luma; g = (uint8_t)luma; b = (uint8_t)luma;
            }
        } else if (luma >= zebraMin) {
            int x = (int)(p % (size_t)pw);
            int y = (int)(p / (size_t)pw);
            if (((x + y + zebraPhase) & 7) < 3) {
                r = 255; g = 60; b = 48;
            }
        }

        d[0] = r;
        d[1] = g;
        d[2] = b;
        d[3] = 255;
        d += 4;
    }

    if (doPeak) {
        int thr = (int)settings.peakThreshold * 2;
        uint8_t pkR = 255, pkG = 48, pkB = 48;
        if (settings.peakingColor == ZVPeakingColorGreen) { pkR = 52; pkG = 235; pkB = 95; }
        else if (settings.peakingColor == ZVPeakingColorYellow) { pkR = 255; pkG = 220; pkB = 45; }

        for (NSInteger py = 1; py < ph - 1; py++) {
            size_t rowOff = (size_t)py * (size_t)pw;
            for (NSInteger px = 1; px < pw - 1; px++) {
                size_t idx = rowOff + (size_t)px;
                int gx = (int)_lumaBuf[idx + 1] - (int)_lumaBuf[idx - 1];
                int gy = (int)_lumaBuf[idx + (size_t)pw] - (int)_lumaBuf[idx - (size_t)pw];
                int grad = (gx < 0 ? -gx : gx) + (gy < 0 ? -gy : gy);
                if (grad > thr) {
                    size_t di = idx * 4;
                    _rgbaBuf[di] = pkR;
                    _rgbaBuf[di + 1] = pkG;
                    _rgbaBuf[di + 2] = pkB;
                }
            }
        }
    }

    CGImageRef outCG = CGBitmapContextCreateImage(ctx);
    UIImage *result = outCG ? [UIImage imageWithCGImage:outCG] : nil;
    if (outCG) CGImageRelease(outCG);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    return result;
}

@end
