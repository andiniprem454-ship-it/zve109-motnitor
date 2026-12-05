#import <Foundation/Foundation.h>

@class ZVSonyClient;

@protocol ZVSonyClientDelegate <NSObject>
- (void)sonyClient:(ZVSonyClient * _Nonnull)client didReceiveJPEGData:(NSData * _Nonnull)jpegData;
- (void)sonyClient:(ZVSonyClient * _Nonnull)client didChangeConnected:(BOOL)connected cameraName:(NSString * _Nonnull)cameraName;
- (void)sonyClient:(ZVSonyClient * _Nonnull)client didAppendLog:(NSString * _Nonnull)logLine;
@end

@interface ZVSonyClient : NSObject

@property (nonatomic, weak, nullable) id<ZVSonyClientDelegate> delegate;
@property (nonatomic, readonly, assign) BOOL connected;
@property (nonatomic, readonly, assign) BOOL recording;
@property (nonatomic, readonly, copy, nonnull) NSString *cameraName;
@property (nonatomic, readonly, copy, nullable) NSString *cameraIP;

- (void)discoverCamerasWithCompletion:(void (^ _Nonnull)(NSArray<NSDictionary<NSString *, NSString *> *> * _Nonnull cameras))completion;
- (void)connectToCameraIP:(NSString * _Nonnull)ip;
- (void)connectToMJPEGURL:(NSString * _Nonnull)urlString;
- (void)disconnect;

- (void)triggerRecordWithCompletion:(void (^ _Nullable)(BOOL ok, BOOL recording))completion;
- (void)triggerShutterWithCompletion:(void (^ _Nullable)(BOOL ok))completion;

- (NSArray<NSString *> * _Nonnull)recentLogs;

@end
