#import "ZVMonitorViewController.h"
#import <QuartzCore/QuartzCore.h>
#import "ZVTypes.h"
#import "ZVSonyClient.h"
#import "ZVImageProcessor.h"
#import "ZVOverlayView.h"

@interface ZVMonitorViewController () <ZVSonyClientDelegate, UIDocumentPickerDelegate, UITextFieldDelegate>

@property (nonatomic, strong) ZVMonitorSettings *settings;
@property (nonatomic, strong) ZVImageProcessor *processor;
@property (nonatomic, strong) ZVSonyClient *sonyClient;

@property (nonatomic, strong) dispatch_queue_t frameQueue;
@property (nonatomic, assign) BOOL processingFrame;
@property (nonatomic, strong, nullable) CADisplayLink *displayLink;
@property (nonatomic, assign) CFTimeInterval simStartTime;

@property (nonatomic, strong, nullable) UIImage *lastDisplayedImage;
@property (nonatomic, assign) CGSize lastSourceSize;
@property (nonatomic, assign) NSInteger fpsCounter;
@property (nonatomic, assign) CFTimeInterval fpsLastStamp;

@property (nonatomic, assign) BOOL hudHidden;
@property (nonatomic, assign) BOOL recording;
@property (nonatomic, assign) NSTimeInterval recStartStamp;
@property (nonatomic, strong, nullable) NSTimer *recTimer;

@property (nonatomic, assign) CGPoint panOffset;
@property (nonatomic, assign) CGPoint panStartOffset;

// Viewport
@property (nonatomic, strong) UIView *videoContainerView;
@property (nonatomic, strong) UIImageView *videoImageView;
@property (nonatomic, strong) ZVOverlayView *overlayView;
@property (nonatomic, strong) UIView *waitingBanner;
@property (nonatomic, strong) UILabel *waitingTitleLabel;
@property (nonatomic, strong) UILabel *waitingSubLabel;

// Top HUD
@property (nonatomic, strong) UIView *topHudBar;
@property (nonatomic, strong) UIView *statusDotView;
@property (nonatomic, strong) UILabel *sourceStatusLabel;
@property (nonatomic, strong) UILabel *fpsLabel;
@property (nonatomic, strong) UILabel *resLabel;
@property (nonatomic, strong) UILabel *lutLabel;
@property (nonatomic, strong) UILabel *zoomBadgeLabel;
@property (nonatomic, strong) UILabel *freezeBadgeLabel;
@property (nonatomic, strong) UIView *recPillView;
@property (nonatomic, strong) UIView *recDotView;
@property (nonatomic, strong) UILabel *timecodeLabel;

// Bottom Dock
@property (nonatomic, strong) UIView *dockView;
@property (nonatomic, strong) UIButton *btnZoom;
@property (nonatomic, strong) UIButton *btnFreeze;
@property (nonatomic, strong) UIButton *btnRec;

// Drawer
@property (nonatomic, strong) UIView *drawerOverlay;
@property (nonatomic, strong) UIView *drawerPanel;
@property (nonatomic, strong) UILabel *drawerTitleLabel;
@property (nonatomic, strong) UIScrollView *drawerScroll;
@property (nonatomic, strong) UIView *panelColor;
@property (nonatomic, strong) UIView *panelTools;
@property (nonatomic, strong) UIView *panelGuides;
@property (nonatomic, strong) UIView *panelSource;

// Color controls
@property (nonatomic, strong) NSMutableArray<UIButton *> *presetButtons;
@property (nonatomic, strong) UILabel *cubeFileLabel;
@property (nonatomic, strong) UIButton *btnClearCube;
@property (nonatomic, strong) UISlider *sldLutMix;
@property (nonatomic, strong) UILabel *valLutMix;
@property (nonatomic, strong) UISlider *sldExp;
@property (nonatomic, strong) UILabel *valExp;
@property (nonatomic, strong) UISlider *sldCon;
@property (nonatomic, strong) UILabel *valCon;
@property (nonatomic, strong) UISlider *sldSat;
@property (nonatomic, strong) UILabel *valSat;
@property (nonatomic, strong) UISlider *sldTemp;
@property (nonatomic, strong) UILabel *valTemp;
@property (nonatomic, strong) UISlider *sldTint;
@property (nonatomic, strong) UILabel *valTint;

// Tools controls
@property (nonatomic, strong) NSMutableArray<UIButton *> *peakingButtons;
@property (nonatomic, strong) UISlider *sldPeakThresh;
@property (nonatomic, strong) UILabel *valPeakThresh;
@property (nonatomic, strong) NSMutableArray<UIButton *> *zebraButtons;
@property (nonatomic, strong) UIButton *btnFalseColor;
@property (nonatomic, strong) UIButton *btnHistogram;
@property (nonatomic, strong) NSMutableArray<UIButton *> *perfButtons;

// Guides controls
@property (nonatomic, strong) NSMutableArray<UIButton *> *aspectButtons;
@property (nonatomic, strong) UISlider *sldMaskAlpha;
@property (nonatomic, strong) UILabel *valMaskAlpha;
@property (nonatomic, strong) NSMutableArray<UIButton *> *gridButtons;
@property (nonatomic, strong) UIButton *btnMirrorH;
@property (nonatomic, strong) UIButton *btnFlipV;

// Source controls
@property (nonatomic, strong) NSMutableArray<UIButton *> *sourceModeButtons;
@property (nonatomic, strong) UIView *simSubBox;
@property (nonatomic, strong) NSMutableArray<UIButton *> *simFeedButtons;
@property (nonatomic, strong) UIView *wifiSubBox;
@property (nonatomic, strong) UITextField *txtCameraIP;
@property (nonatomic, strong) UIView *discoveredContainer;
@property (nonatomic, strong) UIView *mjpegSubBox;
@property (nonatomic, strong) UITextField *txtMjpegURL;
@property (nonatomic, strong) UITextView *txtLogs;

@end

@implementation ZVMonitorViewController

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskAll;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.03 green:0.035 blue:0.047 alpha:1.0];
    [UIApplication sharedApplication].idleTimerDisabled = YES;

    _settings = [[ZVMonitorSettings alloc] init];
    _processor = [[ZVImageProcessor alloc] init];
    [_processor rebuild1DLUTForSettings:_settings];

    _sonyClient = [[ZVSonyClient alloc] init];
    _sonyClient.delegate = self;

    _frameQueue = dispatch_queue_create("com.zvmonitor.frameproc", DISPATCH_QUEUE_SERIAL);
    _lastSourceSize = CGSizeMake(640, 360);
    _simStartTime = CACurrentMediaTime();
    _fpsLastStamp = CACurrentMediaTime();

    [self buildViewport];
    [self buildTopHud];
    [self buildBottomDock];
    [self buildDrawerUI];
    [self syncAllControlStates];
    [self startSimulatorLoop];
}

- (void)dealloc {
    [_displayLink invalidate];
    [_recTimer invalidate];
    [_sonyClient disconnect];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateVideoTransformAndOverlayRect];
}

#pragma mark - UI Helpers

- (UILabel *)makeBadgeLabel:(NSString *)text amber:(BOOL)amber {
    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = text;
    lbl.font = [UIFont monospacedDigitSystemFontOfSize:11.0 weight:UIFontWeightSemibold];
    lbl.textAlignment = NSTextAlignmentCenter;
    lbl.layer.cornerRadius = 5.0;
    lbl.layer.masksToBounds = YES;
    lbl.layer.borderWidth = 1.0;
    if (amber) {
        lbl.textColor = [UIColor colorWithRed:1.0 green:0.83 blue:0.40 alpha:1.0];
        lbl.backgroundColor = [UIColor colorWithRed:0.07 green:0.08 blue:0.11 alpha:0.82];
        lbl.layer.borderColor = [UIColor colorWithRed:0.96 green:0.65 blue:0.14 alpha:0.48].CGColor;
    } else {
        lbl.textColor = [UIColor colorWithRed:0.84 green:0.86 blue:0.90 alpha:1.0];
        lbl.backgroundColor = [UIColor colorWithRed:0.07 green:0.08 blue:0.11 alpha:0.82];
        lbl.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
    }
    lbl.translatesAutoresizingMaskIntoConstraints = NO;
    return lbl;
}

- (UIButton *)makeChipButton:(NSString *)title tag:(NSInteger)tag action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.tag = tag;
    [btn setTitle:title forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    btn.contentEdgeInsets = UIEdgeInsetsMake(7, 11, 7, 11);
    btn.layer.cornerRadius = 8.0;
    btn.layer.borderWidth = 1.0;
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    [self styleChipButton:btn active:NO];
    return btn;
}

- (void)styleChipButton:(UIButton *)btn active:(BOOL)active {
    if (active) {
        btn.backgroundColor = [UIColor colorWithRed:0.96 green:0.65 blue:0.14 alpha:0.25];
        btn.layer.borderColor = [UIColor colorWithRed:0.96 green:0.65 blue:0.14 alpha:1.0].CGColor;
        [btn setTitleColor:[UIColor colorWithRed:1.0 green:0.83 blue:0.49 alpha:1.0] forState:UIControlStateNormal];
    } else {
        btn.backgroundColor = [UIColor colorWithRed:0.11 green:0.13 blue:0.18 alpha:1.0];
        btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.15].CGColor;
        [btn setTitleColor:[UIColor colorWithRed:0.86 green:0.89 blue:0.93 alpha:1.0] forState:UIControlStateNormal];
    }
}

- (UILabel *)makeSectionLabel:(NSString *)title {
    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = [title uppercaseString];
    lbl.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];
    lbl.textColor = [UIColor colorWithRed:0.56 green:0.60 blue:0.66 alpha:1.0];
    lbl.translatesAutoresizingMaskIntoConstraints = NO;
    return lbl;
}

- (UIView *)makeWrapRowWithButtons:(NSArray<UIButton *> *)buttons {
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:buttons];
    stack.axis = UILayoutConstraintAxisHorizontal;
    stack.spacing = 7.0;
    stack.distribution = UIStackViewDistributionFillProportionally;
    stack.translatesAutoresizingMaskIntoConstraints = NO;

    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.showsHorizontalScrollIndicator = NO;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:scroll.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.bottomAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],
        [stack.heightAnchor constraintEqualToAnchor:scroll.heightAnchor],
        [scroll.heightAnchor constraintEqualToConstant:36.0]
    ]];
    return scroll;
}

- (UIView *)makeSliderRow:(NSString *)title
                      min:(float)min
                      max:(float)max
                    value:(float)val
                   slider:(UISlider **)outSlider
                 valLabel:(UILabel **)outValLabel
                   action:(SEL)action {
    UIView *row = [[UIView alloc] init];
    row.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = title;
    lbl.font = [UIFont systemFontOfSize:12.0];
    lbl.textColor = [UIColor colorWithRed:0.81 green:0.84 blue:0.89 alpha:1.0];
    lbl.translatesAutoresizingMaskIntoConstraints = NO;

    UISlider *sld = [[UISlider alloc] init];
    sld.minimumValue = min;
    sld.maximumValue = max;
    sld.value = val;
    sld.minimumTrackTintColor = [UIColor colorWithRed:0.96 green:0.65 blue:0.14 alpha:1.0];
    sld.maximumTrackTintColor = [UIColor colorWithRed:0.16 green:0.18 blue:0.24 alpha:1.0];
    [sld addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    sld.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *vLbl = [[UILabel alloc] init];
    vLbl.font = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightMedium];
    vLbl.textColor = [UIColor colorWithRed:1.0 green:0.83 blue:0.49 alpha:1.0];
    vLbl.textAlignment = NSTextAlignmentRight;
    vLbl.translatesAutoresizingMaskIntoConstraints = NO;

    [row addSubview:lbl];
    [row addSubview:sld];
    [row addSubview:vLbl];

    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintEqualToConstant:34.0],
        [lbl.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
        [lbl.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [lbl.widthAnchor constraintEqualToConstant:92.0],
        [vLbl.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
        [vLbl.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [vLbl.widthAnchor constraintEqualToConstant:48.0],
        [sld.leadingAnchor constraintEqualToAnchor:lbl.trailingAnchor constant:8.0],
        [sld.trailingAnchor constraintEqualToAnchor:vLbl.leadingAnchor constant:-8.0],
        [sld.centerYAnchor constraintEqualToAnchor:row.centerYAnchor]
    ]];

    if (outSlider) *outSlider = sld;
    if (outValLabel) *outValLabel = vLbl;
    return row;
}

#pragma mark - Build Main Views

- (void)buildViewport {
    _videoContainerView = [[UIView alloc] init];
    _videoContainerView.backgroundColor = [UIColor colorWithRed:0.02 green:0.024 blue:0.032 alpha:1.0];
    _videoContainerView.clipsToBounds = YES;
    _videoContainerView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_videoContainerView];

    _videoImageView = [[UIImageView alloc] init];
    _videoImageView.contentMode = UIViewContentModeScaleAspectFit;
    _videoImageView.backgroundColor = [UIColor clearColor];
    _videoImageView.translatesAutoresizingMaskIntoConstraints = NO;
    [_videoContainerView addSubview:_videoImageView];

    _overlayView = [[ZVOverlayView alloc] initWithFrame:CGRectZero];
    _overlayView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_overlayView];

    [NSLayoutConstraint activateConstraints:@[
        [_videoContainerView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_videoContainerView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_videoContainerView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_videoContainerView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],

        [_videoImageView.topAnchor constraintEqualToAnchor:_videoContainerView.topAnchor],
        [_videoImageView.bottomAnchor constraintEqualToAnchor:_videoContainerView.bottomAnchor],
        [_videoImageView.leadingAnchor constraintEqualToAnchor:_videoContainerView.leadingAnchor],
        [_videoImageView.trailingAnchor constraintEqualToAnchor:_videoContainerView.trailingAnchor],

        [_overlayView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_overlayView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_overlayView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_overlayView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]
    ]];

    // Waiting banner
    _waitingBanner = [[UIView alloc] init];
    _waitingBanner.backgroundColor = [UIColor colorWithRed:0.055 green:0.063 blue:0.086 alpha:0.90];
    _waitingBanner.layer.cornerRadius = 10.0;
    _waitingBanner.layer.borderWidth = 1.0;
    _waitingBanner.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.2].CGColor;
    _waitingBanner.hidden = YES;
    _waitingBanner.userInteractionEnabled = NO;
    _waitingBanner.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_waitingBanner];

    _waitingTitleLabel = [[UILabel alloc] init];
    _waitingTitleLabel.font = [UIFont boldSystemFontOfSize:14.0];
    _waitingTitleLabel.textColor = [UIColor whiteColor];
    _waitingTitleLabel.textAlignment = NSTextAlignmentCenter;
    _waitingTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;

    _waitingSubLabel = [[UILabel alloc] init];
    _waitingSubLabel.font = [UIFont systemFontOfSize:12.0];
    _waitingSubLabel.textColor = [UIColor colorWithRed:0.71 green:0.74 blue:0.78 alpha:1.0];
    _waitingSubLabel.textAlignment = NSTextAlignmentCenter;
    _waitingSubLabel.numberOfLines = 0;
    _waitingSubLabel.translatesAutoresizingMaskIntoConstraints = NO;

    [_waitingBanner addSubview:_waitingTitleLabel];
    [_waitingBanner addSubview:_waitingSubLabel];

    [NSLayoutConstraint activateConstraints:@[
        [_waitingBanner.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_waitingBanner.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [_waitingBanner.widthAnchor constraintLessThanOrEqualToConstant:360.0],
        [_waitingTitleLabel.topAnchor constraintEqualToAnchor:_waitingBanner.topAnchor constant:14.0],
        [_waitingTitleLabel.leadingAnchor constraintEqualToAnchor:_waitingBanner.leadingAnchor constant:16.0],
        [_waitingTitleLabel.trailingAnchor constraintEqualToAnchor:_waitingBanner.trailingAnchor constant:-16.0],
        [_waitingSubLabel.topAnchor constraintEqualToAnchor:_waitingTitleLabel.bottomAnchor constant:6.0],
        [_waitingSubLabel.leadingAnchor constraintEqualToAnchor:_waitingBanner.leadingAnchor constant:16.0],
        [_waitingSubLabel.trailingAnchor constraintEqualToAnchor:_waitingBanner.trailingAnchor constant:-16.0],
        [_waitingSubLabel.bottomAnchor constraintEqualToAnchor:_waitingBanner.bottomAnchor constant:-14.0]
    ]];

    // Gestures on viewport
    UITapGestureRecognizer *singleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleSingleTap)];
    UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleDoubleTap)];
    doubleTap.numberOfTapsRequired = 2;
    [singleTap requireGestureRecognizerToFail:doubleTap];
    [_videoContainerView addGestureRecognizer:singleTap];
    [_videoContainerView addGestureRecognizer:doubleTap];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [_videoContainerView addGestureRecognizer:pan];
}

- (void)buildTopHud {
    _topHudBar = [[UIView alloc] init];
    _topHudBar.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
    _topHudBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_topHudBar];

    UILabel *brand = [self makeBadgeLabel:@" ZV MONITOR+ " amber:NO];
    brand.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];

    UIView *sourcePill = [[UIView alloc] init];
    sourcePill.backgroundColor = [UIColor colorWithRed:0.07 green:0.08 blue:0.11 alpha:0.85];
    sourcePill.layer.cornerRadius = 5.0;
    sourcePill.layer.borderWidth = 1.0;
    sourcePill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    sourcePill.translatesAutoresizingMaskIntoConstraints = NO;

    _statusDotView = [[UIView alloc] init];
    _statusDotView.backgroundColor = [UIColor colorWithRed:0.20 green:0.78 blue:0.35 alpha:1.0];
    _statusDotView.layer.cornerRadius = 4.0;
    _statusDotView.translatesAutoresizingMaskIntoConstraints = NO;

    _sourceStatusLabel = [[UILabel alloc] init];
    _sourceStatusLabel.text = @"SIMULATOR";
    _sourceStatusLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    _sourceStatusLabel.textColor = [UIColor whiteColor];
    _sourceStatusLabel.translatesAutoresizingMaskIntoConstraints = NO;

    [sourcePill addSubview:_statusDotView];
    [sourcePill addSubview:_sourceStatusLabel];
    [NSLayoutConstraint activateConstraints:@[
        [_statusDotView.leadingAnchor constraintEqualToAnchor:sourcePill.leadingAnchor constant:7.0],
        [_statusDotView.centerYAnchor constraintEqualToAnchor:sourcePill.centerYAnchor],
        [_statusDotView.widthAnchor constraintEqualToConstant:8.0],
        [_statusDotView.heightAnchor constraintEqualToConstant:8.0],
        [_sourceStatusLabel.leadingAnchor constraintEqualToAnchor:_statusDotView.trailingAnchor constant:6.0],
        [_sourceStatusLabel.trailingAnchor constraintEqualToAnchor:sourcePill.trailingAnchor constant:-8.0],
        [_sourceStatusLabel.centerYAnchor constraintEqualToAnchor:sourcePill.centerYAnchor]
    ]];

    _fpsLabel = [self makeBadgeLabel:@" 30 FPS " amber:NO];
    _resLabel = [self makeBadgeLabel:@" 640x360 " amber:NO];
    _lutLabel = [self makeBadgeLabel:@" Natural " amber:YES];

    _zoomBadgeLabel = [self makeBadgeLabel:@" ZOOM 2x " amber:YES];
    _zoomBadgeLabel.hidden = YES;

    _freezeBadgeLabel = [self makeBadgeLabel:@" FREEZE " amber:NO];
    _freezeBadgeLabel.backgroundColor = [UIColor colorWithRed:1.0 green:0.23 blue:0.19 alpha:0.85];
    _freezeBadgeLabel.textColor = [UIColor whiteColor];
    _freezeBadgeLabel.hidden = YES;

    _recPillView = [[UIView alloc] init];
    _recPillView.backgroundColor = [UIColor colorWithRed:0.07 green:0.08 blue:0.11 alpha:0.85];
    _recPillView.layer.cornerRadius = 5.0;
    _recPillView.layer.borderWidth = 1.0;
    _recPillView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    _recPillView.translatesAutoresizingMaskIntoConstraints = NO;

    _recDotView = [[UIView alloc] init];
    _recDotView.backgroundColor = [UIColor colorWithWhite:0.45 alpha:1.0];
    _recDotView.layer.cornerRadius = 4.0;
    _recDotView.translatesAutoresizingMaskIntoConstraints = NO;

    _timecodeLabel = [[UILabel alloc] init];
    _timecodeLabel.text = @"00:00:00";
    _timecodeLabel.font = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightBold];
    _timecodeLabel.textColor = [UIColor whiteColor];
    _timecodeLabel.translatesAutoresizingMaskIntoConstraints = NO;

    [_recPillView addSubview:_recDotView];
    [_recPillView addSubview:_timecodeLabel];
    [NSLayoutConstraint activateConstraints:@[
        [_recDotView.leadingAnchor constraintEqualToAnchor:_recPillView.leadingAnchor constant:7.0],
        [_recDotView.centerYAnchor constraintEqualToAnchor:_recPillView.centerYAnchor],
        [_recDotView.widthAnchor constraintEqualToConstant:8.0],
        [_recDotView.heightAnchor constraintEqualToConstant:8.0],
        [_timecodeLabel.leadingAnchor constraintEqualToAnchor:_recDotView.trailingAnchor constant:6.0],
        [_timecodeLabel.trailingAnchor constraintEqualToAnchor:_recPillView.trailingAnchor constant:-8.0],
        [_timecodeLabel.centerYAnchor constraintEqualToAnchor:_recPillView.centerYAnchor]
    ]];

    UIStackView *leftStack = [[UIStackView alloc] initWithArrangedSubviews:@[brand, sourcePill, _fpsLabel, _resLabel, _lutLabel]];
    leftStack.axis = UILayoutConstraintAxisHorizontal;
    leftStack.spacing = 6.0;
    leftStack.translatesAutoresizingMaskIntoConstraints = NO;

    UIStackView *rightStack = [[UIStackView alloc] initWithArrangedSubviews:@[_zoomBadgeLabel, _freezeBadgeLabel, _recPillView]];
    rightStack.axis = UILayoutConstraintAxisHorizontal;
    rightStack.spacing = 6.0;
    rightStack.translatesAutoresizingMaskIntoConstraints = NO;

    [_topHudBar addSubview:leftStack];
    [_topHudBar addSubview:rightStack];

    [NSLayoutConstraint activateConstraints:@[
        [_topHudBar.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_topHudBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_topHudBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_topHudBar.heightAnchor constraintEqualToConstant:44.0],

        [leftStack.leadingAnchor constraintEqualToAnchor:_topHudBar.leadingAnchor constant:12.0],
        [leftStack.centerYAnchor constraintEqualToAnchor:_topHudBar.centerYAnchor],
        [leftStack.heightAnchor constraintEqualToConstant:26.0],

        [rightStack.trailingAnchor constraintEqualToAnchor:_topHudBar.trailingAnchor constant:-12.0],
        [rightStack.centerYAnchor constraintEqualToAnchor:_topHudBar.centerYAnchor],
        [rightStack.heightAnchor constraintEqualToConstant:26.0]
    ]];
}

- (UIButton *)makeDockButton:(NSString *)iconTitle sub:(NSString *)subTitle action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.07];
    btn.layer.cornerRadius = 10.0;
    btn.layer.borderWidth = 1.0;
    btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
    btn.titleLabel.numberOfLines = 2;
    btn.titleLabel.textAlignment = NSTextAlignmentCenter;
    NSString *combined = [NSString stringWithFormat:@"%@\n%@", iconTitle, subTitle];
    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] initWithString:combined];
    [attr addAttribute:NSFontAttributeName value:[UIFont boldSystemFontOfSize:12.0] range:NSMakeRange(0, iconTitle.length)];
    [attr addAttribute:NSForegroundColorAttributeName value:[UIColor whiteColor] range:NSMakeRange(0, iconTitle.length)];
    [attr addAttribute:NSFontAttributeName value:[UIFont systemFontOfSize:10.0 weight:UIFontWeightSemibold] range:NSMakeRange(iconTitle.length + 1, subTitle.length)];
    [attr addAttribute:NSForegroundColorAttributeName value:[UIColor colorWithRed:0.72 green:0.75 blue:0.81 alpha:1.0] range:NSMakeRange(iconTitle.length + 1, subTitle.length)];
    [btn setAttributedTitle:attr forState:UIControlStateNormal];
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [btn.widthAnchor constraintEqualToConstant:58.0],
        [btn.heightAnchor constraintEqualToConstant:48.0]
    ]];
    return btn;
}

- (void)buildBottomDock {
    _dockView = [[UIView alloc] init];
    _dockView.backgroundColor = [UIColor colorWithRed:0.063 green:0.071 blue:0.094 alpha:0.90];
    _dockView.layer.cornerRadius = 14.0;
    _dockView.layer.borderWidth = 1.0;
    _dockView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    _dockView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_dockView];

    UIButton *btnColor = [self makeDockButton:@"LUT" sub:@"Color" action:@selector(openColorDrawer)];
    UIButton *btnTools = [self makeDockButton:@"FX" sub:@"Tools" action:@selector(openToolsDrawer)];
    UIButton *btnGuides = [self makeDockButton:@"#" sub:@"Guides" action:@selector(openGuidesDrawer)];
    UIButton *btnSource = [self makeDockButton:@"SRC" sub:@"Source" action:@selector(openSourceDrawer)];
    _btnZoom = [self makeDockButton:@"2x" sub:@"Zoom" action:@selector(toggleZoom)];
    _btnFreeze = [self makeDockButton:@"CAM" sub:@"Freeze" action:@selector(toggleFreeze)];

    _btnRec = [UIButton buttonWithType:UIButtonTypeCustom];
    _btnRec.backgroundColor = [UIColor colorWithRed:1.0 green:0.23 blue:0.19 alpha:0.24];
    _btnRec.layer.cornerRadius = 10.0;
    _btnRec.layer.borderWidth = 1.2;
    _btnRec.layer.borderColor = [UIColor colorWithRed:1.0 green:0.23 blue:0.19 alpha:0.7].CGColor;
    [_btnRec setTitle:@"● REC" forState:UIControlStateNormal];
    [_btnRec setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _btnRec.titleLabel.font = [UIFont boldSystemFontOfSize:12.0];
    [_btnRec addTarget:self action:@selector(toggleRecord) forControlEvents:UIControlEventTouchUpInside];
    _btnRec.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [_btnRec.widthAnchor constraintEqualToConstant:66.0],
        [_btnRec.heightAnchor constraintEqualToConstant:48.0]
    ]];

    UIStackView *dockStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        btnColor, btnTools, btnGuides, btnSource, _btnZoom, _btnFreeze, _btnRec
    ]];
    dockStack.axis = UILayoutConstraintAxisHorizontal;
    dockStack.spacing = 6.0;
    dockStack.translatesAutoresizingMaskIntoConstraints = NO;
    [_dockView addSubview:dockStack];

    [NSLayoutConstraint activateConstraints:@[
        [_dockView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_dockView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-14.0],
        [dockStack.topAnchor constraintEqualToAnchor:_dockView.topAnchor constant:6.0],
        [dockStack.bottomAnchor constraintEqualToAnchor:_dockView.bottomAnchor constant:-6.0],
        [dockStack.leadingAnchor constraintEqualToAnchor:_dockView.leadingAnchor constant:8.0],
        [dockStack.trailingAnchor constraintEqualToAnchor:_dockView.trailingAnchor constant:-8.0]
    ]];
}

#pragma mark - Build Drawer & Sub-panels

- (void)buildDrawerUI {
    _drawerOverlay = [[UIView alloc] init];
    _drawerOverlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
    _drawerOverlay.hidden = YES;
    _drawerOverlay.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_drawerOverlay];

    UIView *tapDismissView = [[UIView alloc] init];
    tapDismissView.translatesAutoresizingMaskIntoConstraints = NO;
    [_drawerOverlay addSubview:tapDismissView];
    [tapDismissView addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(closeDrawer)]];

    _drawerPanel = [[UIView alloc] init];
    _drawerPanel.backgroundColor = [UIColor colorWithRed:0.075 green:0.086 blue:0.118 alpha:1.0];
    _drawerPanel.layer.cornerRadius = 14.0;
    _drawerPanel.layer.borderWidth = 1.0;
    _drawerPanel.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.2].CGColor;
    _drawerPanel.clipsToBounds = YES;
    _drawerPanel.translatesAutoresizingMaskIntoConstraints = NO;
    [_drawerOverlay addSubview:_drawerPanel];

    UIView *header = [[UIView alloc] init];
    header.backgroundColor = [UIColor colorWithRed:0.094 green:0.110 blue:0.149 alpha:1.0];
    header.translatesAutoresizingMaskIntoConstraints = NO;
    [_drawerPanel addSubview:header];

    _drawerTitleLabel = [[UILabel alloc] init];
    _drawerTitleLabel.font = [UIFont boldSystemFontOfSize:14.0];
    _drawerTitleLabel.textColor = [UIColor whiteColor];
    _drawerTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;

    UIButton *btnClose = [UIButton buttonWithType:UIButtonTypeSystem];
    [btnClose setTitle:@"Tutup" forState:UIControlStateNormal];
    [btnClose setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btnClose.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
    btnClose.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    btnClose.layer.cornerRadius = 7.0;
    btnClose.contentEdgeInsets = UIEdgeInsetsMake(5, 12, 5, 12);
    [btnClose addTarget:self action:@selector(closeDrawer) forControlEvents:UIControlEventTouchUpInside];
    btnClose.translatesAutoresizingMaskIntoConstraints = NO;

    [header addSubview:_drawerTitleLabel];
    [header addSubview:btnClose];

    _drawerScroll = [[UIScrollView alloc] init];
    _drawerScroll.translatesAutoresizingMaskIntoConstraints = NO;
    [_drawerPanel addSubview:_drawerScroll];

    [NSLayoutConstraint activateConstraints:@[
        [_drawerOverlay.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_drawerOverlay.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_drawerOverlay.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_drawerOverlay.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],

        [tapDismissView.topAnchor constraintEqualToAnchor:_drawerOverlay.topAnchor],
        [tapDismissView.bottomAnchor constraintEqualToAnchor:_drawerPanel.topAnchor],
        [tapDismissView.leadingAnchor constraintEqualToAnchor:_drawerOverlay.leadingAnchor],
        [tapDismissView.trailingAnchor constraintEqualToAnchor:_drawerOverlay.trailingAnchor],

        [_drawerPanel.centerXAnchor constraintEqualToAnchor:_drawerOverlay.centerXAnchor],
        [_drawerPanel.bottomAnchor constraintEqualToAnchor:_drawerOverlay.bottomAnchor],
        [_drawerPanel.widthAnchor constraintLessThanOrEqualToConstant:680.0],
        [_drawerPanel.widthAnchor constraintEqualToAnchor:_drawerOverlay.widthAnchor multiplier:0.96],
        [_drawerPanel.heightAnchor constraintEqualToAnchor:_drawerOverlay.heightAnchor multiplier:0.72],

        [header.topAnchor constraintEqualToAnchor:_drawerPanel.topAnchor],
        [header.leadingAnchor constraintEqualToAnchor:_drawerPanel.leadingAnchor],
        [header.trailingAnchor constraintEqualToAnchor:_drawerPanel.trailingAnchor],
        [header.heightAnchor constraintEqualToConstant:44.0],

        [_drawerTitleLabel.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:14.0],
        [_drawerTitleLabel.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
        [btnClose.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-14.0],
        [btnClose.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],

        [_drawerScroll.topAnchor constraintEqualToAnchor:header.bottomAnchor],
        [_drawerScroll.bottomAnchor constraintEqualToAnchor:_drawerPanel.bottomAnchor],
        [_drawerScroll.leadingAnchor constraintEqualToAnchor:_drawerPanel.leadingAnchor],
        [_drawerScroll.trailingAnchor constraintEqualToAnchor:_drawerPanel.trailingAnchor]
    ]];

    _panelColor = [self buildColorPanel];
    _panelTools = [self buildToolsPanel];
    _panelGuides = [self buildGuidesPanel];
    _panelSource = [self buildSourcePanel];

    NSArray<UIView *> *panels = @[_panelColor, _panelTools, _panelGuides, _panelSource];
    for (UIView *p in panels) {
        p.hidden = YES;
        p.translatesAutoresizingMaskIntoConstraints = NO;
        [_drawerScroll addSubview:p];
        [NSLayoutConstraint activateConstraints:@[
            [p.topAnchor constraintEqualToAnchor:_drawerScroll.topAnchor constant:12.0],
            [p.bottomAnchor constraintEqualToAnchor:_drawerScroll.bottomAnchor constant:-16.0],
            [p.leadingAnchor constraintEqualToAnchor:_drawerScroll.leadingAnchor constant:14.0],
            [p.trailingAnchor constraintEqualToAnchor:_drawerScroll.trailingAnchor constant:-14.0],
            [p.widthAnchor constraintEqualToAnchor:_drawerScroll.widthAnchor constant:-28.0]
        ]];
    }
}

- (UIView *)buildColorPanel {
    _presetButtons = [NSMutableArray array];
    NSArray<NSString *> *names = @[@"Off / Raw", @"Natural", @"S-Log2 → 709", @"S-Log3 → 709", @"HLG → 709", @"Fix Sunny", @"Cinema Warm"];
    for (NSInteger i = 0; i < (NSInteger)names.count; i++) {
        [_presetButtons addObject:[self makeChipButton:names[i] tag:i action:@selector(onPresetTapped:)]];
    }

    UIButton *btnCube = [UIButton buttonWithType:UIButtonTypeSystem];
    [btnCube setTitle:@"Import .cube LUT" forState:UIControlStateNormal];
    [btnCube setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btnCube.backgroundColor = [UIColor colorWithRed:0.17 green:0.36 blue:0.91 alpha:1.0];
    btnCube.titleLabel.font = [UIFont boldSystemFontOfSize:12.0];
    btnCube.layer.cornerRadius = 7.0;
    btnCube.contentEdgeInsets = UIEdgeInsetsMake(7, 12, 7, 12);
    [btnCube addTarget:self action:@selector(onImportCubeTapped) forControlEvents:UIControlEventTouchUpInside];

    _cubeFileLabel = [[UILabel alloc] init];
    _cubeFileLabel.text = @"Belum ada file .cube";
    _cubeFileLabel.font = [UIFont systemFontOfSize:12.0];
    _cubeFileLabel.textColor = [UIColor colorWithRed:0.72 green:0.75 blue:0.81 alpha:1.0];

    _btnClearCube = [UIButton buttonWithType:UIButtonTypeSystem];
    [_btnClearCube setTitle:@"Hapus" forState:UIControlStateNormal];
    [_btnClearCube setTitleColor:[UIColor colorWithRed:1.0 green:0.65 blue:0.62 alpha:1.0] forState:UIControlStateNormal];
    _btnClearCube.backgroundColor = [UIColor colorWithRed:1.0 green:0.23 blue:0.19 alpha:0.25];
    _btnClearCube.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];
    _btnClearCube.layer.cornerRadius = 6.0;
    _btnClearCube.contentEdgeInsets = UIEdgeInsetsMake(5, 9, 5, 9);
    _btnClearCube.hidden = YES;
    [_btnClearCube addTarget:self action:@selector(onClearCubeTapped) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *cubeRow = [[UIStackView alloc] initWithArrangedSubviews:@[btnCube, _cubeFileLabel, _btnClearCube]];
    cubeRow.axis = UILayoutConstraintAxisHorizontal;
    cubeRow.spacing = 10.0;
    cubeRow.alignment = UIStackViewAlignmentCenter;

    UISlider *sMix, *sExp, *sCon, *sSat, *sTmp, *sTnt;
    UILabel *vMix, *vExp, *vCon, *vSat, *vTmp, *vTnt;
    UIView *rMix = [self makeSliderRow:@"LUT Mix" min:0 max:100 value:100 slider:&sMix valLabel:&vMix action:@selector(onColorSliderChanged)];
    UIView *rExp = [self makeSliderRow:@"Exposure" min:-100 max:100 value:0 slider:&sExp valLabel:&vExp action:@selector(onColorSliderChanged)];
    UIView *rCon = [self makeSliderRow:@"Contrast" min:-50 max:80 value:6 slider:&sCon valLabel:&vCon action:@selector(onColorSliderChanged)];
    UIView *rSat = [self makeSliderRow:@"Saturation" min:0 max:200 value:108 slider:&sSat valLabel:&vSat action:@selector(onColorSliderChanged)];
    UIView *rTmp = [self makeSliderRow:@"Temp (WB)" min:-50 max:50 value:0 slider:&sTmp valLabel:&vTmp action:@selector(onColorSliderChanged)];
    UIView *rTnt = [self makeSliderRow:@"Tint (G/M)" min:-50 max:50 value:0 slider:&sTnt valLabel:&vTnt action:@selector(onColorSliderChanged)];

    _sldLutMix = sMix; _valLutMix = vMix;
    _sldExp = sExp; _valExp = vExp;
    _sldCon = sCon; _valCon = vCon;
    _sldSat = sSat; _valSat = vSat;
    _sldTemp = sTmp; _valTemp = vTmp;
    _sldTint = sTnt; _valTint = vTnt;

    UIButton *btnReset = [self makeChipButton:@"Reset Warna" tag:0 action:@selector(onResetColorTapped)];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self makeSectionLabel:@"Preset Warna & LUT"],
        [self makeWrapRowWithButtons:_presetButtons],
        cubeRow,
        rMix, rExp, rCon, rSat, rTmp, rTnt,
        btnReset
    ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 9.0;
    return stack;
}

- (UIView *)buildToolsPanel {
    _peakingButtons = [NSMutableArray array];
    NSArray<NSString *> *pkNames = @[@"Off", @"Red", @"Green", @"Yellow"];
    for (NSInteger i = 0; i < (NSInteger)pkNames.count; i++) {
        [_peakingButtons addObject:[self makeChipButton:pkNames[i] tag:i action:@selector(onPeakingTapped:)]];
    }

    UISlider *sPk;
    UILabel *vPk;
    UIView *rPk = [self makeSliderRow:@"Peaking Sens" min:15 max:90 value:38 slider:&sPk valLabel:&vPk action:@selector(onToolsSliderChanged)];
    _sldPeakThresh = sPk; _valPeakThresh = vPk;

    _zebraButtons = [NSMutableArray array];
    NSArray<NSNumber *> *zbVals = @[@0, @85, @95];
    NSArray<NSString *> *zbTitles = @[@"Zebra Off", @"Zebra 85%", @"Zebra 95%"];
    for (NSUInteger i = 0; i < zbVals.count; i++) {
        [_zebraButtons addObject:[self makeChipButton:zbTitles[i] tag:zbVals[i].integerValue action:@selector(onZebraTapped:)]];
    }

    _btnFalseColor = [self makeChipButton:@"False Color: OFF" tag:0 action:@selector(onToggleFalseColor)];
    _btnHistogram = [self makeChipButton:@"Histogram: ON" tag:0 action:@selector(onToggleHistogram)];

    _perfButtons = [NSMutableArray array];
    NSArray<NSNumber *> *pfVals = @[@480, @640, @854];
    NSArray<NSString *> *pfTitles = @[@"Eco (480p)", @"Balanced (640p)", @"Crisp (854p)"];
    for (NSUInteger i = 0; i < pfVals.count; i++) {
        [_perfButtons addObject:[self makeChipButton:pfTitles[i] tag:pfVals[i].integerValue action:@selector(onPerfTapped:)]];
    }

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self makeSectionLabel:@"Focus Peaking"],
        [self makeWrapRowWithButtons:_peakingButtons],
        rPk,
        [self makeSectionLabel:@"Exposure Assist"],
        [self makeWrapRowWithButtons:_zebraButtons],
        [self makeWrapRowWithButtons:@[_btnFalseColor, _btnHistogram]],
        [self makeSectionLabel:@"Performa iPad Mini 2 (A7 1GB RAM)"],
        [self makeWrapRowWithButtons:_perfButtons]
    ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 9.0;
    return stack;
}

- (UIView *)buildGuidesPanel {
    _aspectButtons = [NSMutableArray array];
    NSArray<NSString *> *aspNames = @[@"Off", @"16:9", @"9:16 Reels", @"4:5 IG", @"2.39:1"];
    for (NSInteger i = 0; i < (NSInteger)aspNames.count; i++) {
        [_aspectButtons addObject:[self makeChipButton:aspNames[i] tag:i action:@selector(onAspectTapped:)]];
    }

    UISlider *sMask;
    UILabel *vMask;
    UIView *rMask = [self makeSliderRow:@"Mask Opacity" min:0 max:90 value:60 slider:&sMask valLabel:&vMask action:@selector(onGuidesSliderChanged)];
    _sldMaskAlpha = sMask; _valMaskAlpha = vMask;

    _gridButtons = [NSMutableArray array];
    NSArray<NSString *> *grNames = @[@"Off", @"3x3 Thirds", @"Center Cross", @"Diagonal"];
    for (NSInteger i = 0; i < (NSInteger)grNames.count; i++) {
        [_gridButtons addObject:[self makeChipButton:grNames[i] tag:i action:@selector(onGridTapped:)]];
    }

    _btnMirrorH = [self makeChipButton:@"Mirror H (Selfie): OFF" tag:0 action:@selector(onToggleMirrorH)];
    _btnFlipV = [self makeChipButton:@"Flip V: OFF" tag:0 action:@selector(onToggleFlipV)];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self makeSectionLabel:@"Frame Guide (Aspect Ratio)"],
        [self makeWrapRowWithButtons:_aspectButtons],
        rMask,
        [self makeSectionLabel:@"Grid Overlay"],
        [self makeWrapRowWithButtons:_gridButtons],
        [self makeSectionLabel:@"Orientasi Monitor"],
        [self makeWrapRowWithButtons:@[_btnMirrorH, _btnFlipV]]
    ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 9.0;
    return stack;
}

- (UIView *)buildSourcePanel {
    _sourceModeButtons = [NSMutableArray array];
    NSArray<NSString *> *srcNames = @[@"Cinema Simulator", @"Sony ZV-E10 Wi-Fi", @"Custom MJPEG URL"];
    for (NSInteger i = 0; i < (NSInteger)srcNames.count; i++) {
        [_sourceModeButtons addObject:[self makeChipButton:srcNames[i] tag:i action:@selector(onSourceModeTapped:)]];
    }

    // Simulator sub-box
    _simFeedButtons = [NSMutableArray array];
    NSArray<NSString *> *sfNames = @[@"Standard Studio", @"Simulasi S-Log3 Flat", @"Simulasi Sunny"];
    for (NSInteger i = 0; i < (NSInteger)sfNames.count; i++) {
        [_simFeedButtons addObject:[self makeChipButton:sfNames[i] tag:i action:@selector(onSimFeedTapped:)]];
    }
    UILabel *simHint = [[UILabel alloc] init];
    simHint.text = @"Tes langsung S-Log3 Flat atau Sunny di sini lalu aktifkan preset/LUT di tab Color.";
    simHint.font = [UIFont systemFontOfSize:11.5];
    simHint.textColor = [UIColor colorWithRed:0.68 green:0.71 blue:0.77 alpha:1.0];
    simHint.numberOfLines = 0;

    UIStackView *simStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self makeSectionLabel:@"Mode Tes Simulator"],
        [self makeWrapRowWithButtons:_simFeedButtons],
        simHint
    ]];
    simStack.axis = UILayoutConstraintAxisVertical;
    simStack.spacing = 6.0;
    _simSubBox = simStack;

    // Sony Wi-Fi sub-box
    _txtCameraIP = [[UITextField alloc] init];
    _txtCameraIP.text = @"192.168.122.1";
    _txtCameraIP.placeholder = @"IP ZV-E10 (default 192.168.122.1)";
    _txtCameraIP.backgroundColor = [UIColor colorWithRed:0.05 green:0.06 blue:0.08 alpha:1.0];
    _txtCameraIP.textColor = [UIColor whiteColor];
    _txtCameraIP.font = [UIFont monospacedDigitSystemFontOfSize:13.0 weight:UIFontWeightRegular];
    _txtCameraIP.layer.cornerRadius = 7.0;
    _txtCameraIP.layer.borderWidth = 1.0;
    _txtCameraIP.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.2].CGColor;
    _txtCameraIP.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 8, 34)];
    _txtCameraIP.leftViewMode = UITextFieldViewModeAlways;
    _txtCameraIP.delegate = self;
    _txtCameraIP.returnKeyType = UIReturnKeyDone;
    [_txtCameraIP.heightAnchor constraintEqualToConstant:34.0].active = YES;

    UIButton *btnScan = [self makeChipButton:@"Scan SSDP" tag:0 action:@selector(onScanWifiTapped)];
    UIButton *btnConn = [self makeChipButton:@"Connect" tag:0 action:@selector(onConnectWifiTapped)];
    btnConn.backgroundColor = [UIColor colorWithRed:0.17 green:0.36 blue:0.91 alpha:1.0];
    UIButton *btnDisc = [self makeChipButton:@"Putus" tag:0 action:@selector(onDisconnectTapped)];
    btnDisc.backgroundColor = [UIColor colorWithRed:0.85 green:0.21 blue:0.17 alpha:0.6];

    _discoveredContainer = [[UIView alloc] init];
    _discoveredContainer.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *wifiHint = [[UILabel alloc] init];
    wifiHint.text = @"Di ZV-E10: Menu → Network → Ctrl w/ Smartphone → On. Sambungkan Wi-Fi iPad ke SSID kamera lalu ketuk Connect.";
    wifiHint.font = [UIFont systemFontOfSize:11.5];
    wifiHint.textColor = [UIColor colorWithRed:0.68 green:0.71 blue:0.77 alpha:1.0];
    wifiHint.numberOfLines = 0;

    UIStackView *wifiStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        _txtCameraIP,
        [self makeWrapRowWithButtons:@[btnScan, btnConn, btnDisc]],
        _discoveredContainer,
        wifiHint
    ]];
    wifiStack.axis = UILayoutConstraintAxisVertical;
    wifiStack.spacing = 7.0;
    _wifiSubBox = wifiStack;

    // Custom MJPEG URL sub-box
    _txtMjpegURL = [[UITextField alloc] init];
    _txtMjpegURL.text = @"http://192.168.1.10:3000/stream";
    _txtMjpegURL.placeholder = @"http://<IP-PC>:3000/stream";
    _txtMjpegURL.backgroundColor = [UIColor colorWithRed:0.05 green:0.06 blue:0.08 alpha:1.0];
    _txtMjpegURL.textColor = [UIColor whiteColor];
    _txtMjpegURL.font = [UIFont monospacedDigitSystemFontOfSize:12.5 weight:UIFontWeightRegular];
    _txtMjpegURL.layer.cornerRadius = 7.0;
    _txtMjpegURL.layer.borderWidth = 1.0;
    _txtMjpegURL.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.2].CGColor;
    _txtMjpegURL.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 8, 34)];
    _txtMjpegURL.leftViewMode = UITextFieldViewModeAlways;
    _txtMjpegURL.delegate = self;
    _txtMjpegURL.returnKeyType = UIReturnKeyDone;
    [_txtMjpegURL.heightAnchor constraintEqualToConstant:34.0].active = YES;

    UIButton *btnMjpegConn = [self makeChipButton:@"Buka MJPEG Stream" tag:0 action:@selector(onConnectMjpegTapped)];
    btnMjpegConn.backgroundColor = [UIColor colorWithRed:0.17 green:0.36 blue:0.91 alpha:1.0];

    UIStackView *mjpegStack = [[UIStackView alloc] initWithArrangedSubviews:@[_txtMjpegURL, btnMjpegConn]];
    mjpegStack.axis = UILayoutConstraintAxisVertical;
    mjpegStack.spacing = 7.0;
    _mjpegSubBox = mjpegStack;

    // Diagnostic Logs
    _txtLogs = [[UITextView alloc] init];
    _txtLogs.editable = NO;
    _txtLogs.backgroundColor = [UIColor colorWithRed:0.035 green:0.043 blue:0.059 alpha:1.0];
    _txtLogs.textColor = [UIColor colorWithRed:0.62 green:0.70 blue:0.80 alpha:1.0];
    _txtLogs.font = [UIFont fontWithName:@"Menlo" size:10.5] ?: [UIFont systemFontOfSize:10.5];
    _txtLogs.layer.cornerRadius = 7.0;
    _txtLogs.layer.borderWidth = 1.0;
    _txtLogs.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.12].CGColor;
    [_txtLogs.heightAnchor constraintEqualToConstant:110.0].active = YES;
    _txtLogs.text = [[self.sonyClient recentLogs] componentsJoinedByString:@"\n"];

    UIStackView *rootStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self makeSectionLabel:@"Pilih Sumber Video"],
        [self makeWrapRowWithButtons:_sourceModeButtons],
        _simSubBox,
        _wifiSubBox,
        _mjpegSubBox,
        [self makeSectionLabel:@"Diagnostic Log"],
        _txtLogs
    ]];
    rootStack.axis = UILayoutConstraintAxisVertical;
    rootStack.spacing = 9.0;
    return rootStack;
}

#pragma mark - Simulator & Frame Rendering

- (void)startSimulatorLoop {
    [self stopSimulatorLoop];
    _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(onDisplayLinkTick:)];
    _displayLink.preferredFramesPerSecond = 30;
    [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)stopSimulatorLoop {
    if (_displayLink) {
        [_displayLink invalidate];
        _displayLink = nil;
    }
}

- (void)onDisplayLinkTick:(CADisplayLink *)link {
    if (self.settings.sourceMode != ZVSourceModeSimulator || self.settings.frozen) return;
    if (self.processingFrame) return;
    self.processingFrame = YES;

    ZVMonitorSettings *cfg = self.settings;
    NSInteger pw = cfg.procWidth > 0 ? cfg.procWidth : 640;
    NSInteger ph = (pw * 9) / 16;
    double elapsedSec = link.timestamp - self.simStartTime;
    uint64_t tsMs = (uint64_t)(link.timestamp * 1000.0);

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.frameQueue, ^{
        __strong typeof(weakSelf) selfRef = weakSelf;
        if (!selfRef) return;
        @autoreleasepool {
            CGImageRef simCG = [selfRef.processor createSimulatorCGImageWithWidth:pw height:ph simFeed:cfg.simFeed timeSec:elapsedSec];
            if (simCG) {
                int32_t hist[64];
                UIImage *outImg = [selfRef.processor processCGImage:simCG settings:cfg timestampMs:tsMs outHistogram64:hist];
                CGImageRelease(simCG);
                if (outImg) {
                    NSData *histData = [NSData dataWithBytes:hist length:sizeof(hist)];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [selfRef presentProcessedImage:outImg srcSize:CGSizeMake(pw, ph) histData:histData];
                        selfRef.processingFrame = NO;
                    });
                    return;
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                selfRef.processingFrame = NO;
            });
        }
    });
}

- (void)sonyClient:(ZVSonyClient *)client didReceiveJPEGData:(NSData *)jpegData {
    if (self.settings.sourceMode == ZVSourceModeSimulator || self.settings.frozen) return;
    if (self.processingFrame) return; // Drop stale frame on Apple A7 to prevent latency buildup
    self.processingFrame = YES;

    ZVMonitorSettings *cfg = self.settings;
    uint64_t tsMs = (uint64_t)([[NSDate date] timeIntervalSince1970] * 1000.0);

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.frameQueue, ^{
        __strong typeof(weakSelf) selfRef = weakSelf;
        if (!selfRef) return;
        @autoreleasepool {
            UIImage *raw = [UIImage imageWithData:jpegData];
            CGImageRef cg = raw.CGImage;
            if (cg) {
                CGSize srcSize = CGSizeMake(CGImageGetWidth(cg), CGImageGetHeight(cg));
                int32_t hist[64];
                UIImage *outImg = [selfRef.processor processCGImage:cg settings:cfg timestampMs:tsMs outHistogram64:hist];
                if (outImg) {
                    NSData *histData = [NSData dataWithBytes:hist length:sizeof(hist)];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        selfRef.waitingBanner.hidden = YES;
                        [selfRef presentProcessedImage:outImg srcSize:srcSize histData:histData];
                        selfRef.processingFrame = NO;
                    });
                    return;
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                selfRef.processingFrame = NO;
            });
        }
    });
}

- (void)presentProcessedImage:(UIImage *)img srcSize:(CGSize)srcSize histData:(NSData *)histData {
    self.lastDisplayedImage = img;
    self.videoImageView.image = img;

    if (!CGSizeEqualToSize(self.lastSourceSize, srcSize)) {
        self.lastSourceSize = srcSize;
        self.resLabel.text = [NSString stringWithFormat:@" %dx%d ", (int)img.size.width, (int)img.size.height];
        [self updateVideoTransformAndOverlayRect];
    }

    if (histData.length == 64 * sizeof(int32_t)) {
        [self.overlayView updateHistogramBins:(const int32_t *)histData.bytes];
    }

    self.fpsCounter++;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - self.fpsLastStamp >= 1.0) {
        self.fpsLabel.text = [NSString stringWithFormat:@" %ld FPS ", (long)self.fpsCounter];
        self.fpsCounter = 0;
        self.fpsLastStamp = now;
    }
}

- (void)sonyClient:(ZVSonyClient *)client didChangeConnected:(BOOL)connected cameraName:(NSString *)cameraName {
    [self syncSourceStatusPill];
    if (self.settings.sourceMode != ZVSourceModeSimulator && !connected) {
        self.waitingBanner.hidden = NO;
    }
}

- (void)sonyClient:(ZVSonyClient *)client didAppendLog:(NSString *)logLine {
    NSArray<NSString *> *logs = [self.sonyClient recentLogs];
    self.txtLogs.text = [logs componentsJoinedByString:@"\n"];
    if (self.txtLogs.text.length > 0) {
        NSRange bottom = NSMakeRange(self.txtLogs.text.length - 1, 1);
        [self.txtLogs scrollRangeToVisible:bottom];
    }
}

#pragma mark - Transform, Gestures & Overlay Sync

- (void)updateVideoTransformAndOverlayRect {
    CGRect bounds = self.videoContainerView.bounds;
    if (CGRectIsEmpty(bounds)) return;

    CGFloat srcW = self.lastSourceSize.width > 0 ? self.lastSourceSize.width : 16.0;
    CGFloat srcH = self.lastSourceSize.height > 0 ? self.lastSourceSize.height : 9.0;
    CGFloat scale = MIN(bounds.size.width / srcW, bounds.size.height / srcH);
    CGFloat dw = srcW * scale;
    CGFloat dh = srcH * scale;
    CGRect fitted = CGRectMake((bounds.size.width - dw) * 0.5, (bounds.size.height - dh) * 0.5, dw, dh);
    self.overlayView.videoRect = fitted;
    [self.overlayView setNeedsDisplay];

    CGAffineTransform t = CGAffineTransformIdentity;
    if (self.settings.zoom2x) {
        t = CGAffineTransformTranslate(t, self.panOffset.x, self.panOffset.y);
        t = CGAffineTransformScale(t, 2.0, 2.0);
    }
    if (self.settings.mirrorH || self.settings.flipV) {
        t = CGAffineTransformScale(t, self.settings.mirrorH ? -1.0 : 1.0, self.settings.flipV ? -1.0 : 1.0);
    }
    self.videoImageView.transform = t;
}

- (void)handleSingleTap {
    self.hudHidden = !self.hudHidden;
    [UIView animateWithDuration:0.2 animations:^{
        CGFloat a = self.hudHidden ? 0.0 : 1.0;
        self.topHudBar.alpha = a;
        self.dockView.alpha = a;
    }];
}

- (void)handleDoubleTap {
    [self toggleZoom];
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    if (!self.settings.zoom2x) return;
    if (pan.state == UIGestureRecognizerStateBegan) {
        self.panStartOffset = self.panOffset;
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGPoint delta = [pan translationInView:self.videoContainerView];
        CGFloat maxX = self.videoContainerView.bounds.size.width * 0.4;
        CGFloat maxY = self.videoContainerView.bounds.size.height * 0.4;
        CGFloat nx = MAX(-maxX, MIN(maxX, self.panStartOffset.x + delta.x));
        CGFloat ny = MAX(-maxY, MIN(maxY, self.panStartOffset.y + delta.y));
        self.panOffset = CGPointMake(nx, ny);
        [self updateVideoTransformAndOverlayRect];
    }
}

#pragma mark - Dock & Drawer Actions

- (void)openDrawer:(NSString *)title panel:(UIView *)panel {
    self.drawerTitleLabel.text = title;
    self.panelColor.hidden = (panel != self.panelColor);
    self.panelTools.hidden = (panel != self.panelTools);
    self.panelGuides.hidden = (panel != self.panelGuides);
    self.panelSource.hidden = (panel != self.panelSource);
    self.drawerOverlay.hidden = NO;
    [self.drawerScroll setContentOffset:CGPointZero animated:NO];
}

- (void)openColorDrawer  { [self openDrawer:@"Color Grading & LUT" panel:self.panelColor]; }
- (void)openToolsDrawer  { [self openDrawer:@"Focus, Exposure & Performa" panel:self.panelTools]; }
- (void)openGuidesDrawer { [self openDrawer:@"Frame Guides & Orientasi" panel:self.panelGuides]; }
- (void)openSourceDrawer { [self openDrawer:@"Sumber Video & ZV-E10" panel:self.panelSource]; }

- (void)closeDrawer {
    [self.view endEditing:YES];
    self.drawerOverlay.hidden = YES;
}

- (void)toggleZoom {
    self.settings.zoom2x = !self.settings.zoom2x;
    if (!self.settings.zoom2x) {
        self.panOffset = CGPointZero;
    }
    self.zoomBadgeLabel.hidden = !self.settings.zoom2x;
    self.btnZoom.layer.borderColor = self.settings.zoom2x
        ? [UIColor colorWithRed:0.96 green:0.65 blue:0.14 alpha:1.0].CGColor
        : [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
    [self updateVideoTransformAndOverlayRect];
}

- (void)toggleFreeze {
    self.settings.frozen = !self.settings.frozen;
    self.freezeBadgeLabel.hidden = !self.settings.frozen;
    self.btnFreeze.layer.borderColor = self.settings.frozen
        ? [UIColor colorWithRed:0.96 green:0.65 blue:0.14 alpha:1.0].CGColor
        : [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
}

- (void)toggleRecord {
    __weak typeof(self) weakSelf = self;
    [self.sonyClient triggerRecordWithCompletion:^(BOOL ok, BOOL rec) {
        __strong typeof(weakSelf) selfRef = weakSelf;
        if (!selfRef) return;
        selfRef.recording = rec;
        if (rec) {
            selfRef.recStartStamp = [NSDate timeIntervalSinceReferenceDate];
            [selfRef.recTimer invalidate];
            selfRef.recTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 target:selfRef selector:@selector(updateTimecodeTick) userInfo:nil repeats:YES];
            selfRef.recDotView.backgroundColor = [UIColor colorWithRed:1.0 green:0.23 blue:0.19 alpha:1.0];
            selfRef.recPillView.layer.borderColor = [UIColor colorWithRed:1.0 green:0.23 blue:0.19 alpha:1.0].CGColor;
            selfRef.btnRec.backgroundColor = [UIColor colorWithRed:1.0 green:0.23 blue:0.19 alpha:0.88];
            [selfRef.btnRec setTitle:@"■ STOP" forState:UIControlStateNormal];
        } else {
            [selfRef.recTimer invalidate];
            selfRef.recTimer = nil;
            selfRef.timecodeLabel.text = @"00:00:00";
            selfRef.recDotView.backgroundColor = [UIColor colorWithWhite:0.45 alpha:1.0];
            selfRef.recPillView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
            selfRef.btnRec.backgroundColor = [UIColor colorWithRed:1.0 green:0.23 blue:0.19 alpha:0.24];
            [selfRef.btnRec setTitle:@"● REC" forState:UIControlStateNormal];
        }
    }];
}

- (void)updateTimecodeTick {
    NSInteger elapsed = (NSInteger)([NSDate timeIntervalSinceReferenceDate] - self.recStartStamp);
    if (elapsed < 0) elapsed = 0;
    NSInteger hh = elapsed / 3600;
    NSInteger mm = (elapsed % 3600) / 60;
    NSInteger ss = elapsed % 60;
    self.timecodeLabel.text = [NSString stringWithFormat:@"%02ld:%02ld:%02ld", (long)hh, (long)mm, (long)ss];
}

#pragma mark - Color, Tools, Guides & Source Handlers

- (void)onPresetTapped:(UIButton *)sender {
    [self.settings applyPresetDefaults:(ZVLutPreset)sender.tag];
    [self.processor rebuild1DLUTForSettings:self.settings];
    [self syncAllControlStates];
}

- (void)onColorSliderChanged {
    self.settings.lutMix = roundf(self.sldLutMix.value);
    self.settings.exposure = roundf(self.sldExp.value);
    self.settings.contrast = roundf(self.sldCon.value);
    self.settings.saturation = roundf(self.sldSat.value);
    self.settings.temp = roundf(self.sldTemp.value);
    self.settings.tint = roundf(self.sldTint.value);
    [self.processor rebuild1DLUTForSettings:self.settings];
    [self syncColorValueLabels];
}

- (void)onResetColorTapped {
    self.settings.lutMix = 100.0f;
    [self.settings applyPresetDefaults:ZVLutPresetNatural];
    [self.processor rebuild1DLUTForSettings:self.settings];
    [self syncAllControlStates];
}

- (void)onImportCubeTapped {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initWithDocumentTypes:@[@"public.data", @"public.plain-text", @"public.text"]
                       inMode:UIDocumentPickerModeImport];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    BOOL sec = [url startAccessingSecurityScopedResource];
    NSData *data = [NSData dataWithContentsOfURL:url];
    if (sec) [url stopAccessingSecurityScopedResource];
    if (!data) return;

    NSError *err = nil;
    if ([ZVImageProcessor parseCubeData:data fileName:url.lastPathComponent intoSettings:self.settings error:&err]) {
        self.cubeFileLabel.text = url.lastPathComponent;
        self.btnClearCube.hidden = NO;
        [self syncAllControlStates];
    } else {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Import .cube Gagal"
                                                                       message:err.localizedDescription ?: @"File tidak valid"
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}

- (void)onClearCubeTapped {
    self.settings.cubeSize = 0;
    self.settings.cubeRgbData = nil;
    self.settings.cubeName = nil;
    self.cubeFileLabel.text = @"Belum ada file .cube";
    self.btnClearCube.hidden = YES;
    [self syncAllControlStates];
}

- (void)onPeakingTapped:(UIButton *)sender {
    self.settings.peakingColor = (ZVPeakingColor)sender.tag;
    [self syncAllControlStates];
}

- (void)onToolsSliderChanged {
    self.settings.peakThreshold = (NSInteger)roundf(self.sldPeakThresh.value);
    self.valPeakThresh.text = [NSString stringWithFormat:@"%ld", (long)self.settings.peakThreshold];
}

- (void)onZebraTapped:(UIButton *)sender {
    self.settings.zebraLevel = sender.tag;
    [self syncAllControlStates];
}

- (void)onToggleFalseColor {
    self.settings.falseColor = !self.settings.falseColor;
    self.overlayView.falseColor = self.settings.falseColor;
    [self.overlayView setNeedsDisplay];
    [self syncAllControlStates];
}

- (void)onToggleHistogram {
    self.settings.showHistogram = !self.settings.showHistogram;
    self.overlayView.showHistogram = self.settings.showHistogram;
    [self.overlayView setNeedsDisplay];
    [self syncAllControlStates];
}

- (void)onPerfTapped:(UIButton *)sender {
    self.settings.procWidth = sender.tag;
    [self syncAllControlStates];
}

- (void)onAspectTapped:(UIButton *)sender {
    self.settings.aspectRatio = (ZVAspectRatio)sender.tag;
    self.overlayView.aspectRatio = self.settings.aspectRatio;
    [self.overlayView setNeedsDisplay];
    [self syncAllControlStates];
}

- (void)onGuidesSliderChanged {
    self.settings.maskAlpha = roundf(self.sldMaskAlpha.value);
    self.overlayView.maskAlpha = self.settings.maskAlpha;
    [self.overlayView setNeedsDisplay];
    self.valMaskAlpha.text = [NSString stringWithFormat:@"%d%%", (int)self.settings.maskAlpha];
}

- (void)onGridTapped:(UIButton *)sender {
    self.settings.gridMode = (ZVGridMode)sender.tag;
    self.overlayView.gridMode = self.settings.gridMode;
    [self.overlayView setNeedsDisplay];
    [self syncAllControlStates];
}

- (void)onToggleMirrorH {
    self.settings.mirrorH = !self.settings.mirrorH;
    [self updateVideoTransformAndOverlayRect];
    [self syncAllControlStates];
}

- (void)onToggleFlipV {
    self.settings.flipV = !self.settings.flipV;
    [self updateVideoTransformAndOverlayRect];
    [self syncAllControlStates];
}

- (void)onSourceModeTapped:(UIButton *)sender {
    ZVSourceMode next = (ZVSourceMode)sender.tag;
    if (next != self.settings.sourceMode) {
        [self.sonyClient disconnect];
    }
    self.settings.sourceMode = next;
    if (next == ZVSourceModeSimulator) {
        self.waitingBanner.hidden = YES;
        [self startSimulatorLoop];
    } else {
        [self stopSimulatorLoop];
        self.waitingBanner.hidden = NO;
        if (next == ZVSourceModeSonyWiFi) {
            self.waitingTitleLabel.text = @"Siap Konek Sony ZV-E10 Wi-Fi";
            self.waitingSubLabel.text = @"Sambungkan Wi-Fi iPad ke ZV-E10 lalu tekan Connect.";
        } else {
            self.waitingTitleLabel.text = @"Siap Buka MJPEG Stream";
            self.waitingSubLabel.text = @"Isi URL stream (contoh http://<IP-PC>:3000/stream) lalu tekan Buka.";
        }
    }
    [self syncAllControlStates];
}

- (void)onSimFeedTapped:(UIButton *)sender {
    self.settings.simFeed = (ZVSimFeed)sender.tag;
    [self syncAllControlStates];
}

- (void)onScanWifiTapped {
    for (UIView *sub in self.discoveredContainer.subviews) [sub removeFromSuperview];
    UILabel *scanning = [[UILabel alloc] init];
    scanning.text = @"Memindai SSDP Wi-Fi...";
    scanning.font = [UIFont systemFontOfSize:11.5];
    scanning.textColor = [UIColor colorWithRed:1.0 green:0.83 blue:0.49 alpha:1.0];
    scanning.translatesAutoresizingMaskIntoConstraints = NO;
    [self.discoveredContainer addSubview:scanning];
    [NSLayoutConstraint activateConstraints:@[
        [scanning.topAnchor constraintEqualToAnchor:self.discoveredContainer.topAnchor],
        [scanning.bottomAnchor constraintEqualToAnchor:self.discoveredContainer.bottomAnchor],
        [scanning.leadingAnchor constraintEqualToAnchor:self.discoveredContainer.leadingAnchor]
    ]];

    __weak typeof(self) weakSelf = self;
    [self.sonyClient discoverCamerasWithCompletion:^(NSArray<NSDictionary<NSString *, NSString *> *> *cameras) {
        __strong typeof(weakSelf) selfRef = weakSelf;
        if (!selfRef) return;
        for (UIView *sub in selfRef.discoveredContainer.subviews) [sub removeFromSuperview];
        if (cameras.count == 0) {
            UILabel *none = [[UILabel alloc] init];
            none.text = @"Kamera tidak ditemukan. Pastikan Wi-Fi terhubung ke ZV-E10 atau pakai IP 192.168.122.1.";
            none.font = [UIFont systemFontOfSize:11.5];
            none.textColor = [UIColor colorWithRed:0.68 green:0.71 blue:0.77 alpha:1.0];
            none.numberOfLines = 0;
            none.translatesAutoresizingMaskIntoConstraints = NO;
            [selfRef.discoveredContainer addSubview:none];
            [NSLayoutConstraint activateConstraints:@[
                [none.topAnchor constraintEqualToAnchor:selfRef.discoveredContainer.topAnchor],
                [none.bottomAnchor constraintEqualToAnchor:selfRef.discoveredContainer.bottomAnchor],
                [none.leadingAnchor constraintEqualToAnchor:selfRef.discoveredContainer.leadingAnchor],
                [none.trailingAnchor constraintEqualToAnchor:selfRef.discoveredContainer.trailingAnchor]
            ]];
            return;
        }

        NSMutableArray<UIButton *> *btns = [NSMutableArray array];
        for (NSUInteger i = 0; i < cameras.count; i++) {
            NSDictionary *cam = cameras[i];
            NSString *title = [NSString stringWithFormat:@"%@ (%@)", cam[@"name"] ?: @"Sony", cam[@"ip"] ?: @""];
            UIButton *b = [selfRef makeChipButton:title tag:(NSInteger)i action:@selector(onDiscoveredCameraPicked:)];
            b.accessibilityValue = cam[@"ip"];
            [btns addObject:b];
        }
        UIView *row = [selfRef makeWrapRowWithButtons:btns];
        [selfRef.discoveredContainer addSubview:row];
        [NSLayoutConstraint activateConstraints:@[
            [row.topAnchor constraintEqualToAnchor:selfRef.discoveredContainer.topAnchor],
            [row.bottomAnchor constraintEqualToAnchor:selfRef.discoveredContainer.bottomAnchor],
            [row.leadingAnchor constraintEqualToAnchor:selfRef.discoveredContainer.leadingAnchor],
            [row.trailingAnchor constraintEqualToAnchor:selfRef.discoveredContainer.trailingAnchor]
        ]];
    }];
}

- (void)onDiscoveredCameraPicked:(UIButton *)sender {
    if (sender.accessibilityValue.length > 0) {
        self.txtCameraIP.text = sender.accessibilityValue;
    }
}

- (void)onConnectWifiTapped {
    [self.view endEditing:YES];
    self.settings.sourceMode = ZVSourceModeSonyWiFi;
    [self stopSimulatorLoop];
    [self.sonyClient connectToCameraIP:self.txtCameraIP.text ?: @"192.168.122.1"];
    [self syncAllControlStates];
}

- (void)onConnectMjpegTapped {
    [self.view endEditing:YES];
    self.settings.sourceMode = ZVSourceModeCustomMJPEG;
    [self stopSimulatorLoop];
    [self.sonyClient connectToMJPEGURL:self.txtMjpegURL.text ?: @""];
    [self syncAllControlStates];
}

- (void)onDisconnectTapped {
    [self.sonyClient disconnect];
    [self syncSourceStatusPill];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

#pragma mark - State Sync

- (void)syncColorValueLabels {
    self.sldLutMix.value = self.settings.lutMix;
    self.valLutMix.text = [NSString stringWithFormat:@"%d%%", (int)self.settings.lutMix];
    self.sldExp.value = self.settings.exposure;
    self.valExp.text = [NSString stringWithFormat:@"%@%d", self.settings.exposure > 0 ? @"+" : @"", (int)self.settings.exposure];
    self.sldCon.value = self.settings.contrast;
    self.valCon.text = [NSString stringWithFormat:@"%@%d", self.settings.contrast > 0 ? @"+" : @"", (int)self.settings.contrast];
    self.sldSat.value = self.settings.saturation;
    self.valSat.text = [NSString stringWithFormat:@"%d%%", (int)self.settings.saturation];
    self.sldTemp.value = self.settings.temp;
    self.valTemp.text = [NSString stringWithFormat:@"%@%d", self.settings.temp > 0 ? @"+" : @"", (int)self.settings.temp];
    self.sldTint.value = self.settings.tint;
    self.valTint.text = [NSString stringWithFormat:@"%@%d", self.settings.tint > 0 ? @"+" : @"", (int)self.settings.tint];
    self.lutLabel.text = [NSString stringWithFormat:@" %@ ", [self.settings activeLutBadgeTitle]];
}

- (void)syncSourceStatusPill {
    if (self.settings.sourceMode == ZVSourceModeSimulator) {
        self.sourceStatusLabel.text = @"SIMULATOR";
        self.statusDotView.backgroundColor = [UIColor colorWithRed:0.20 green:0.78 blue:0.35 alpha:1.0];
    } else if (self.settings.sourceMode == ZVSourceModeSonyWiFi) {
        self.sourceStatusLabel.text = self.sonyClient.connected ? self.sonyClient.cameraName : @"ZV-E10 (OFF)";
        self.statusDotView.backgroundColor = self.sonyClient.connected
            ? [UIColor colorWithRed:0.20 green:0.78 blue:0.35 alpha:1.0]
            : [UIColor colorWithRed:0.96 green:0.65 blue:0.14 alpha:1.0];
    } else {
        self.sourceStatusLabel.text = self.sonyClient.connected ? @"MJPEG LIVE" : @"MJPEG (OFF)";
        self.statusDotView.backgroundColor = self.sonyClient.connected
            ? [UIColor colorWithRed:0.20 green:0.78 blue:0.35 alpha:1.0]
            : [UIColor colorWithRed:0.96 green:0.65 blue:0.14 alpha:1.0];
    }
}

- (void)syncAllControlStates {
    for (UIButton *b in self.presetButtons) [self styleChipButton:b active:(b.tag == self.settings.preset)];
    [self syncColorValueLabels];

    for (UIButton *b in self.peakingButtons) [self styleChipButton:b active:(b.tag == self.settings.peakingColor)];
    self.sldPeakThresh.value = self.settings.peakThreshold;
    self.valPeakThresh.text = [NSString stringWithFormat:@"%ld", (long)self.settings.peakThreshold];

    for (UIButton *b in self.zebraButtons) [self styleChipButton:b active:(b.tag == self.settings.zebraLevel)];
    [self.btnFalseColor setTitle:(self.settings.falseColor ? @"False Color: ON" : @"False Color: OFF") forState:UIControlStateNormal];
    [self styleChipButton:self.btnFalseColor active:self.settings.falseColor];
    [self.btnHistogram setTitle:(self.settings.showHistogram ? @"Histogram: ON" : @"Histogram: OFF") forState:UIControlStateNormal];
    [self styleChipButton:self.btnHistogram active:self.settings.showHistogram];
    for (UIButton *b in self.perfButtons) [self styleChipButton:b active:(b.tag == self.settings.procWidth)];

    for (UIButton *b in self.aspectButtons) [self styleChipButton:b active:(b.tag == self.settings.aspectRatio)];
    self.sldMaskAlpha.value = self.settings.maskAlpha;
    self.valMaskAlpha.text = [NSString stringWithFormat:@"%d%%", (int)self.settings.maskAlpha];
    for (UIButton *b in self.gridButtons) [self styleChipButton:b active:(b.tag == self.settings.gridMode)];
    [self.btnMirrorH setTitle:(self.settings.mirrorH ? @"Mirror H (Selfie): ON" : @"Mirror H (Selfie): OFF") forState:UIControlStateNormal];
    [self styleChipButton:self.btnMirrorH active:self.settings.mirrorH];
    [self.btnFlipV setTitle:(self.settings.flipV ? @"Flip V: ON" : @"Flip V: OFF") forState:UIControlStateNormal];
    [self styleChipButton:self.btnFlipV active:self.settings.flipV];

    for (UIButton *b in self.sourceModeButtons) [self styleChipButton:b active:(b.tag == self.settings.sourceMode)];
    for (UIButton *b in self.simFeedButtons) [self styleChipButton:b active:(b.tag == self.settings.simFeed)];
    self.simSubBox.hidden = (self.settings.sourceMode != ZVSourceModeSimulator);
    self.wifiSubBox.hidden = (self.settings.sourceMode != ZVSourceModeSonyWiFi);
    self.mjpegSubBox.hidden = (self.settings.sourceMode != ZVSourceModeCustomMJPEG);

    self.overlayView.gridMode = self.settings.gridMode;
    self.overlayView.aspectRatio = self.settings.aspectRatio;
    self.overlayView.maskAlpha = self.settings.maskAlpha;
    self.overlayView.showHistogram = self.settings.showHistogram;
    self.overlayView.falseColor = self.settings.falseColor;
    [self.overlayView setNeedsDisplay];

    [self syncSourceStatusPill];
}

@end
