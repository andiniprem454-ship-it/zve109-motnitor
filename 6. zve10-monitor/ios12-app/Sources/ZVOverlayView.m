#import "ZVOverlayView.h"

@interface ZVOverlayView () {
    int32_t _bins[64];
}
@end

@implementation ZVOverlayView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.userInteractionEnabled = NO;
        self.contentMode = UIViewContentModeRedraw;
    }
    return self;
}

- (void)updateHistogramBins:(const int32_t *)bins64 {
    if (!bins64) return;
    memcpy(_bins, bins64, 64 * sizeof(int32_t));
    if (self.showHistogram || self.falseColor) {
        [self setNeedsDisplay];
    }
}

- (void)drawRect:(CGRect)rect {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;

    CGRect vr = CGRectIsEmpty(self.videoRect) ? self.bounds : self.videoRect;
    CGFloat dx = vr.origin.x;
    CGFloat dy = vr.origin.y;
    CGFloat dw = vr.size.width;
    CGFloat dh = vr.size.height;

    // 1. Grid Overlay
    if (self.gridMode != ZVGridModeOff && dw > 10 && dh > 10) {
        CGContextSaveGState(ctx);
        CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:1.0 alpha:0.34].CGColor);
        CGContextSetLineWidth(ctx, 1.0);
        if (self.gridMode == ZVGridMode3x3) {
            CGContextMoveToPoint(ctx, dx + dw / 3.0, dy);
            CGContextAddLineToPoint(ctx, dx + dw / 3.0, dy + dh);
            CGContextMoveToPoint(ctx, dx + (dw * 2.0) / 3.0, dy);
            CGContextAddLineToPoint(ctx, dx + (dw * 2.0) / 3.0, dy + dh);
            CGContextMoveToPoint(ctx, dx, dy + dh / 3.0);
            CGContextAddLineToPoint(ctx, dx + dw, dy + dh / 3.0);
            CGContextMoveToPoint(ctx, dx, dy + (dh * 2.0) / 3.0);
            CGContextAddLineToPoint(ctx, dx + dw, dy + (dh * 2.0) / 3.0);
        } else if (self.gridMode == ZVGridModeCross) {
            CGFloat cx = dx + dw * 0.5;
            CGFloat cy = dy + dh * 0.5;
            CGContextMoveToPoint(ctx, cx - 22.0, cy);
            CGContextAddLineToPoint(ctx, cx + 22.0, cy);
            CGContextMoveToPoint(ctx, cx, cy - 22.0);
            CGContextAddLineToPoint(ctx, cx, cy + 22.0);
        } else if (self.gridMode == ZVGridModeDiagonal) {
            CGContextMoveToPoint(ctx, dx, dy);
            CGContextAddLineToPoint(ctx, dx + dw, dy + dh);
            CGContextMoveToPoint(ctx, dx + dw, dy);
            CGContextAddLineToPoint(ctx, dx, dy + dh);
        }
        CGContextStrokePath(ctx);
        CGContextRestoreGState(ctx);
    }

    // 2. Aspect Ratio Frame Guide
    if (self.aspectRatio != ZVAspectRatioOff && dw > 10 && dh > 10) {
        CGFloat ratio = 16.0 / 9.0;
        NSString *label = @"16:9";
        if (self.aspectRatio == ZVAspectRatio9x16) { ratio = 9.0 / 16.0; label = @"9:16"; }
        else if (self.aspectRatio == ZVAspectRatio4x5) { ratio = 4.0 / 5.0; label = @"4:5"; }
        else if (self.aspectRatio == ZVAspectRatio239) { ratio = 2.39; label = @"2.39:1"; }

        CGFloat fw = dw;
        CGFloat fh = fw / ratio;
        if (fh > dh) {
            fh = dh;
            fw = fh * ratio;
        }
        CGFloat fx = dx + (dw - fw) * 0.5;
        CGFloat fy = dy + (dh - fh) * 0.5;

        CGContextSaveGState(ctx);
        CGContextSetFillColorWithColor(ctx, [UIColor colorWithWhite:0.0 alpha:self.maskAlpha / 100.0f].CGColor);
        if (fy > dy) CGContextFillRect(ctx, CGRectMake(dx, dy, dw, fy - dy));
        if (fy + fh < dy + dh) CGContextFillRect(ctx, CGRectMake(dx, fy + fh, dw, (dy + dh) - (fy + fh)));
        if (fx > dx) CGContextFillRect(ctx, CGRectMake(dx, fy, fx - dx, fh));
        if (fx + fw < dx + dw) CGContextFillRect(ctx, CGRectMake(fx + fw, fy, (dx + dw) - (fx + fw), fh));

        UIColor *amber = [UIColor colorWithRed:0.96 green:0.65 blue:0.14 alpha:0.95];
        CGContextSetStrokeColorWithColor(ctx, amber.CGColor);
        CGContextSetLineWidth(ctx, 1.5);
        CGContextStrokeRect(ctx, CGRectMake(fx, fy, fw, fh));

        NSDictionary *attrs = @{
            NSFontAttributeName: [UIFont boldSystemFontOfSize:11.0],
            NSForegroundColorAttributeName: amber
        };
        [label drawAtPoint:CGPointMake(fx + 6.0, fy + 4.0) withAttributes:attrs];
        CGContextRestoreGState(ctx);
    }

    // 3. Luma Histogram (bottom-left above dock)
    if (self.showHistogram) {
        CGRect hBox = CGRectMake(14.0, self.bounds.size.height - 150.0, 168.0, 62.0);
        CGContextSaveGState(ctx);
        UIBezierPath *bgPath = [UIBezierPath bezierPathWithRoundedRect:hBox cornerRadius:6.0];
        [[UIColor colorWithRed:0.04 green:0.05 blue:0.07 alpha:0.75] setFill];
        [bgPath fill];
        [[UIColor colorWithWhite:1.0 alpha:0.18] setStroke];
        bgPath.lineWidth = 1.0;
        [bgPath stroke];

        int32_t maxVal = 1;
        for (int i = 1; i < 63; i++) {
            if (_bins[i] > maxVal) maxVal = _bins[i];
        }

        CGFloat innerX = hBox.origin.x + 4.0;
        CGFloat innerY = hBox.origin.y + 4.0;
        CGFloat innerW = hBox.size.width - 8.0;
        CGFloat innerH = hBox.size.height - 8.0;
        CGFloat barW = innerW / 64.0;

        for (int i = 0; i < 64; i++) {
            CGFloat bh = ((CGFloat)_bins[i] / (CGFloat)maxVal) * innerH;
            if (bh > innerH) bh = innerH;
            if (i >= 58) {
                [[UIColor colorWithRed:1.0 green:0.27 blue:0.23 alpha:0.95] setFill];
            } else if (i <= 4) {
                [[UIColor colorWithRed:0.25 green:0.61 blue:1.0 alpha:0.95] setFill];
            } else {
                [[UIColor colorWithWhite:0.94 alpha:0.85] setFill];
            }
            CGContextFillRect(ctx, CGRectMake(innerX + i * barW, innerY + innerH - bh, fmax(1.0, barW - 0.3), bh));
        }
        CGContextRestoreGState(ctx);
    }

    // 4. False Color IRE Legend (top-left)
    if (self.falseColor) {
        CGRect lBox = CGRectMake(14.0, 66.0, 68.0, 106.0);
        CGContextSaveGState(ctx);
        UIBezierPath *lPath = [UIBezierPath bezierPathWithRoundedRect:lBox cornerRadius:6.0];
        [[UIColor colorWithRed:0.04 green:0.05 blue:0.07 alpha:0.82] setFill];
        [lPath fill];
        [[UIColor colorWithWhite:1.0 alpha:0.18] setStroke];
        lPath.lineWidth = 1.0;
        [lPath stroke];

        NSDictionary *titleAttr = @{
            NSFontAttributeName: [UIFont boldSystemFontOfSize:10.0],
            NSForegroundColorAttributeName: [UIColor colorWithWhite:0.75 alpha:1.0]
        };
        [@"IRE" drawAtPoint:CGPointMake(lBox.origin.x + 8.0, lBox.origin.y + 5.0) withAttributes:titleAttr];

        NSArray<NSString *> *labels = @[@"92+", @"70-85", @"52-58", @"42-48", @"0-10"];
        NSArray<UIColor *> *colors = @[
            [UIColor colorWithRed:1.0 green:0.16 blue:0.16 alpha:1.0],
            [UIColor colorWithRed:1.0 green:0.88 blue:0.20 alpha:1.0],
            [UIColor colorWithRed:1.0 green:0.53 blue:0.72 alpha:1.0],
            [UIColor colorWithRed:0.54 green:0.56 blue:0.60 alpha:1.0],
            [UIColor colorWithRed:0.18 green:0.49 blue:1.00 alpha:1.0]
        ];
        NSDictionary *itemAttr = @{
            NSFontAttributeName: [UIFont systemFontOfSize:10.0],
            NSForegroundColorAttributeName: [UIColor whiteColor]
        };
        for (NSUInteger idx = 0; idx < labels.count; idx++) {
            CGFloat rowY = lBox.origin.y + 22.0 + idx * 16.0;
            [colors[idx] setFill];
            CGContextFillRect(ctx, CGRectMake(lBox.origin.x + 8.0, rowY + 2.0, 10.0, 10.0));
            [labels[idx] drawAtPoint:CGPointMake(lBox.origin.x + 23.0, rowY) withAttributes:itemAttr];
        }
        CGContextRestoreGState(ctx);
    }
}

@end
