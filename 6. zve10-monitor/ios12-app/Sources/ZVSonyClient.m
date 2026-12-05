#import "ZVSonyClient.h"
#import <objc/runtime.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <unistd.h>
#import <fcntl.h>
#import <errno.h>
#import <sys/select.h>

static const uint32_t kPtpInitCmdReq   = 0x00000001;
static const uint32_t kPtpInitCmdAck   = 0x00000002;
static const uint32_t kPtpInitEvtReq   = 0x00000003;
static const uint32_t kPtpInitFail     = 0x00000005;
static const uint32_t kPtpOpReq        = 0x00000006;
static const uint32_t kPtpOpResp       = 0x00000007;
static const uint32_t kPtpStartData    = 0x00000009;
static const uint32_t kPtpData         = 0x0000000A;
static const uint32_t kPtpEndData      = 0x0000000C;

static const uint16_t kOpOpenSession   = 0x1002;
static const uint16_t kOpGetObject     = 0x1009;
static const uint16_t kOpSdioConnect   = 0x9201;
static const uint16_t kOpSdioExtInfo   = 0x9202;
static const uint16_t kOpSdioControl   = 0x9207;

static const uint16_t kSonyPropShutter = 0xD2C2;
static const uint16_t kSonyPropRec     = 0xD2C8;

static void ZVWriteUInt32LE(uint8_t *dst, uint32_t val) {
    dst[0] = (uint8_t)(val & 0xFF);
    dst[1] = (uint8_t)((val >> 8) & 0xFF);
    dst[2] = (uint8_t)((val >> 16) & 0xFF);
    dst[3] = (uint8_t)((val >> 24) & 0xFF);
}

static void ZVWriteUInt16LE(uint8_t *dst, uint16_t val) {
    dst[0] = (uint8_t)(val & 0xFF);
    dst[1] = (uint8_t)((val >> 8) & 0xFF);
}

static uint32_t ZVReadUInt32LE(const uint8_t *src) {
    return ((uint32_t)src[0]) |
           ((uint32_t)src[1] << 8) |
           ((uint32_t)src[2] << 16) |
           ((uint32_t)src[3] << 24);
}

static uint16_t ZVReadUInt16LE(const uint8_t *src) {
    return (uint16_t)(((uint16_t)src[0]) | ((uint16_t)src[1] << 8));
}

@interface ZVSonyClient () <NSURLSessionDataDelegate>
@property (nonatomic, assign) BOOL connected;
@property (nonatomic, assign) BOOL recording;
@property (nonatomic, copy) NSString *cameraName;
@property (nonatomic, copy, nullable) NSString *cameraIP;
@property (nonatomic, copy, nullable) NSString *liveviewURL;
@property (nonatomic, copy, nullable) NSString *scalarActionURL;

@property (nonatomic, strong) dispatch_queue_t netQueue;
@property (nonatomic, strong) NSMutableArray<NSString *> *logs;
@property (nonatomic, strong) NSDateFormatter *timeFormatter;

@property (nonatomic, assign) int cmdSock;
@property (nonatomic, assign) int evtSock;
@property (nonatomic, assign) uint32_t txId;
@property (nonatomic, assign) BOOL disposed;
@property (nonatomic, assign) BOOL mjpegMode;

@property (nonatomic, strong, nullable) NSURLSession *streamSession;
@property (nonatomic, strong, nullable) NSURLSessionDataTask *streamTask;
@property (nonatomic, strong) NSMutableData *streamBuffer;
@property (nonatomic, strong, nullable) dispatch_source_t pollTimer;
@end

@implementation ZVSonyClient

- (instancetype)init {
    self = [super init];
    if (self) {
        _netQueue = dispatch_queue_create("com.zvmonitor.sony.net", DISPATCH_QUEUE_SERIAL);
        _logs = [[NSMutableArray alloc] init];
        _timeFormatter = [[NSDateFormatter alloc] init];
        [_timeFormatter setDateFormat:@"HH:mm:ss"];
        _cmdSock = -1;
        _evtSock = -1;
        _txId = 1;
        _cameraName = @"Sony ZV-E10";
        _streamBuffer = [[NSMutableData alloc] init];
        [self appendLog:@"[init] ZVSonyClient siap (iOS 12 Direct Wi-Fi + MJPEG)."];
    }
    return self;
}

- (void)dealloc {
    [self disconnect];
}

- (void)appendLog:(NSString *)msg {
    NSString *ts = [self.timeFormatter stringFromDate:[NSDate date]];
    NSString *line = [NSString stringWithFormat:@"[%@] %@", ts, msg];
    @synchronized (self.logs) {
        [self.logs addObject:line];
        if (self.logs.count > 80) {
            [self.logs removeObjectAtIndex:0];
        }
    }
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf && [strongSelf.delegate respondsToSelector:@selector(sonyClient:didAppendLog:)]) {
            [strongSelf.delegate sonyClient:strongSelf didAppendLog:line];
        }
    });
}

- (NSArray<NSString *> *)recentLogs {
    @synchronized (self.logs) {
        return [self.logs copy];
    }
}

- (void)notifyStatus:(BOOL)connected name:(NSString *)name {
    self.connected = connected;
    if (name.length > 0) {
        self.cameraName = name;
    }
    __weak typeof(self) weakSelf = self;
    NSString *safeName = self.cameraName;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf && [strongSelf.delegate respondsToSelector:@selector(sonyClient:didChangeConnected:cameraName:)]) {
            [strongSelf.delegate sonyClient:strongSelf didChangeConnected:connected cameraName:safeName];
        }
    });
}

#pragma mark - SSDP Discovery

- (void)discoverCamerasWithCompletion:(void (^)(NSArray<NSDictionary<NSString *, NSString *> *> *cameras))completion {
    [self appendLog:@"[ssdp] Memindai kamera Sony di Wi-Fi..."];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, NSString *> *> *found = [NSMutableDictionary dictionary];
            int sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
            if (sock >= 0) {
                int reuse = 1;
                setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
                int flags = fcntl(sock, F_GETFL, 0);
                if (flags >= 0) {
                    fcntl(sock, F_SETFL, flags | O_NONBLOCK);
                }

                struct sockaddr_in localAddr;
                memset(&localAddr, 0, sizeof(localAddr));
                localAddr.sin_family = AF_INET;
                localAddr.sin_addr.s_addr = htonl(INADDR_ANY);
                localAddr.sin_port = htons(0);
                bind(sock, (struct sockaddr *)&localAddr, sizeof(localAddr));

                struct sockaddr_in mcastAddr;
                memset(&mcastAddr, 0, sizeof(mcastAddr));
                mcastAddr.sin_family = AF_INET;
                mcastAddr.sin_port = htons(1900);
                inet_pton(AF_INET, "239.255.255.250", &mcastAddr.sin_addr);

                NSArray<NSString *> *targets = @[
                    @"urn:schemas-sony-com:service:DigitalImaging:1",
                    @"urn:schemas-sony-com:service:ScalarWebAPI:1",
                    @"upnp:rootdevice"
                ];

                for (NSString *st in targets) {
                    NSString *pkt = [NSString stringWithFormat:
                        @"M-SEARCH * HTTP/1.1\r\n"
                        @"HOST: 239.255.255.250:1900\r\n"
                        @"MAN: \"ssdp:discover\"\r\n"
                        @"MX: 2\r\n"
                        @"ST: %@\r\n\r\n", st];
                    NSData *d = [pkt dataUsingEncoding:NSASCIIStringEncoding];
                    sendto(sock, d.bytes, d.length, 0, (struct sockaddr *)&mcastAddr, sizeof(mcastAddr));
                }

                NSTimeInterval deadline = [NSDate timeIntervalSinceReferenceDate] + 2.2;
                uint8_t buf[2048];
                while ([NSDate timeIntervalSinceReferenceDate] < deadline) {
                    struct sockaddr_in srcAddr;
                    socklen_t srcLen = sizeof(srcAddr);
                    ssize_t n = recvfrom(sock, buf, sizeof(buf) - 1, 0, (struct sockaddr *)&srcAddr, &srcLen);
                    if (n > 0) {
                        buf[n] = 0;
                        char ipStr[INET_ADDRSTRLEN] = {0};
                        inet_ntop(AF_INET, &srcAddr.sin_addr, ipStr, sizeof(ipStr));
                        NSString *ip = [NSString stringWithUTF8String:ipStr];
                        NSString *resp = [NSString stringWithUTF8String:(const char *)buf];
                        NSString *loc = [self extractHeader:@"LOCATION" fromText:resp];
                        if (!loc) {
                            loc = [NSString stringWithFormat:@"http://%@:64321/dd.xml", ip];
                        }
                        if (!found[loc]) {
                            found[loc] = [@{
                                @"ip": ip ?: @"192.168.122.1",
                                @"location": loc,
                                @"name": [NSString stringWithFormat:@"Sony (%@)", ip]
                            } mutableCopy];
                        }
                    } else {
                        usleep(60000);
                    }
                }
                close(sock);
            }

            // Enrich friendlyName from dd.xml synchronously on background queue
            NSMutableArray<NSDictionary<NSString *, NSString *> *> *results = [NSMutableArray array];
            for (NSString *loc in found) {
                NSMutableDictionary<NSString *, NSString *> *item = found[loc];
                NSDictionary *info = [self fetchDeviceDescriptionSync:loc timeout:1.2];
                if (info) {
                    if (info[@"friendlyName"]) {
                        item[@"name"] = info[@"friendlyName"];
                    }
                    [results addObject:[item copy]];
                } else if ([loc rangeOfString:@"64321"].location != NSNotFound ||
                           [loc rangeOfString:@"61000"].location != NSNotFound ||
                           [loc rangeOfString:@"60152"].location != NSNotFound) {
                    [results addObject:[item copy]];
                }
            }

            [self appendLog:[NSString stringWithFormat:@"[ssdp] Ditemukan %lu perangkat.", (unsigned long)results.count]];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) {
                    completion([results copy]);
                }
            });
        }
    });
}

- (NSString *)extractHeader:(NSString *)name fromText:(NSString *)text {
    if (!text) return nil;
    NSArray<NSString *> *lines = [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSString *prefix = [[name uppercaseString] stringByAppendingString:@":"];
    for (NSString *line in lines) {
        NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([[trimmed uppercaseString] hasPrefix:prefix]) {
            NSString *val = [[trimmed substringFromIndex:prefix.length] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            return val;
        }
    }
    return nil;
}

- (NSString *)extractXmlTag:(NSString *)tag fromXml:(NSString *)xml {
    if (!xml) return nil;
    NSString *pattern = [NSString stringWithFormat:@"<(?:[A-Za-z0-9_-]+:)?%@[^>]*>([^<]+)</(?:[A-Za-z0-9_-]+:)?%@>", tag, tag];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive error:nil];
    NSTextCheckingResult *match = [re firstMatchInString:xml options:0 range:NSMakeRange(0, xml.length)];
    if (match && match.numberOfRanges >= 2) {
        NSString *val = [xml substringWithRange:[match rangeAtIndex:1]];
        return [val stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }
    return nil;
}

- (NSDictionary<NSString *, NSString *> *)fetchDeviceDescriptionSync:(NSString *)urlStr timeout:(NSTimeInterval)timeout {
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) return nil;

    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block NSData *respData = nil;
    __block NSInteger statusCode = 0;

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = timeout;
    cfg.timeoutIntervalForResource = timeout;
    NSURLSession *sess = [NSURLSession sessionWithConfiguration:cfg];

    NSURLSessionDataTask *task = [sess dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (!error && [response isKindOfClass:[NSHTTPURLResponse class]]) {
            statusCode = ((NSHTTPURLResponse *)response).statusCode;
            respData = data;
        }
        dispatch_semaphore_signal(sem);
    }];
    [task resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)((timeout + 0.3) * NSEC_PER_SEC)));
    [sess invalidateAndCancel];

    if (!respData || statusCode >= 400) return nil;
    NSString *xml = [[NSString alloc] initWithData:respData encoding:NSUTF8StringEncoding];
    if (!xml) return nil;

    NSMutableDictionary<NSString *, NSString *> *out = [NSMutableDictionary dictionary];
    NSString *fname = [self extractXmlTag:@"friendlyName" fromXml:xml];
    if (fname) out[@"friendlyName"] = fname;

    NSRegularExpression *lvRe = [NSRegularExpression regularExpressionWithPattern:@"https?://[^<\\s\"']*liveview[^<\\s\"']*" options:NSRegularExpressionCaseInsensitive error:nil];
    NSTextCheckingResult *lvMatch = [lvRe firstMatchInString:xml options:0 range:NSMakeRange(0, xml.length)];
    if (lvMatch) {
        NSString *lv = [[xml substringWithRange:lvMatch.range] stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
        out[@"liveviewUrl"] = lv;
    }

    NSString *scalarBase = [self extractXmlTag:@"X_ScalarWebAPI_ActionList_URL" fromXml:xml];
    if (scalarBase) {
        if ([scalarBase hasSuffix:@"/"]) {
            scalarBase = [scalarBase substringToIndex:scalarBase.length - 1];
        }
        out[@"scalarActionUrl"] = [scalarBase stringByAppendingString:@"/camera"];
    }
    return out;
}

#pragma mark - Connect Sony Wi-Fi & MJPEG

- (void)connectToCameraIP:(NSString *)ip {
    NSString *targetIp = [ip stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (targetIp.length == 0) targetIp = @"192.168.122.1";

    [self disconnect];
    self.disposed = NO;
    self.mjpegMode = NO;
    self.cameraIP = targetIp;
    self.cameraName = @"Sony ZV-E10";
    self.liveviewURL = nil;
    self.scalarActionURL = nil;
    self.txId = 1;

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.netQueue, ^{
        __strong typeof(weakSelf) selfRef = weakSelf;
        if (!selfRef || selfRef.disposed) return;

        @autoreleasepool {
            [selfRef appendLog:[NSString stringWithFormat:@"Menghubungi ZV-E10 di %@...", targetIp]];

            NSArray<NSString *> *ddUrls = @[
                [NSString stringWithFormat:@"http://%@:64321/dd.xml", targetIp],
                [NSString stringWithFormat:@"http://%@:61000/dd.xml", targetIp],
                [NSString stringWithFormat:@"http://%@:60152/dd.xml", targetIp]
            ];

            for (NSString *u in ddUrls) {
                if (selfRef.disposed) return;
                NSDictionary *desc = [selfRef fetchDeviceDescriptionSync:u timeout:1.4];
                if (desc) {
                    if (desc[@"friendlyName"]) selfRef.cameraName = desc[@"friendlyName"];
                    if (desc[@"liveviewUrl"]) selfRef.liveviewURL = desc[@"liveviewUrl"];
                    if (desc[@"scalarActionUrl"]) selfRef.scalarActionURL = desc[@"scalarActionUrl"];
                    [selfRef appendLog:[NSString stringWithFormat:@"dd.xml ditemukan: %@", selfRef.cameraName]];
                    break;
                }
            }

            if (!selfRef.liveviewURL) {
                selfRef.liveviewURL = [NSString stringWithFormat:
                    @"http://%@:60152/liveviewstream?%%211234%%21http%%2dget%%3a%%2a%%3aimage%%2fjpeg%%3a%%2a%%21%%21%%21%%21%%21",
                    targetIp];
            }

            BOOL ptpReady = [selfRef openPtpIpHandshakeToIP:targetIp];
            if (ptpReady) {
                [selfRef appendLog:@"PTP/IP handshake berhasil (port 15740)."];
            } else {
                [selfRef appendLog:@"PTP/IP tidak merespons — lanjut coba HTTP LiveView..."];
            }

            if (selfRef.disposed) return;

            BOOL httpOk = [selfRef startStreamingURL:selfRef.liveviewURL mjpeg:NO];
            if (httpOk) {
                [selfRef notifyStatus:YES name:selfRef.cameraName];
                return;
            }

            if (selfRef.scalarActionURL) {
                NSString *scalarLV = [selfRef callScalarStartLiveview];
                if (scalarLV.length > 0) {
                    selfRef.liveviewURL = scalarLV;
                    if ([selfRef startStreamingURL:scalarLV mjpeg:NO]) {
                        [selfRef notifyStatus:YES name:selfRef.cameraName];
                        return;
                    }
                }
            }

            if (ptpReady) {
                [selfRef appendLog:@"Fallback ke PTP/IP GetObject(0xFFFFC002) polling."];
                [selfRef notifyStatus:YES name:selfRef.cameraName];
                [selfRef startPtpLiveviewPolling];
                return;
            }

            [selfRef appendLog:[NSString stringWithFormat:@"[error] Gagal konek ke %@. Pastikan iPad terhubung ke Wi-Fi ZV-E10.", targetIp]];
            [selfRef notifyStatus:NO name:@"Sony ZV-E10"];
        }
    });
}

- (void)connectToMJPEGURL:(NSString *)urlString {
    NSString *trimmed = [urlString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return;

    [self disconnect];
    self.disposed = NO;
    self.mjpegMode = YES;
    self.cameraName = @"MJPEG Bridge";

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.netQueue, ^{
        __strong typeof(weakSelf) selfRef = weakSelf;
        if (!selfRef || selfRef.disposed) return;
        [selfRef appendLog:[NSString stringWithFormat:@"Membuka MJPEG stream: %@", trimmed]];
        [selfRef startStreamingURL:trimmed mjpeg:YES];
        [selfRef notifyStatus:YES name:@"MJPEG Bridge"];
    });
}

- (void)disconnect {
    self.disposed = YES;
    self.connected = NO;
    self.recording = NO;

    if (self.pollTimer) {
        dispatch_source_cancel(self.pollTimer);
        self.pollTimer = nil;
    }
    if (self.streamTask) {
        [self.streamTask cancel];
        self.streamTask = nil;
    }
    if (self.streamSession) {
        [self.streamSession invalidateAndCancel];
        self.streamSession = nil;
    }
    @synchronized (self.streamBuffer) {
        [self.streamBuffer setLength:0];
    }
    if (self.cmdSock >= 0) {
        close(self.cmdSock);
        self.cmdSock = -1;
    }
    if (self.evtSock >= 0) {
        close(self.evtSock);
        self.evtSock = -1;
    }

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf && [strongSelf.delegate respondsToSelector:@selector(sonyClient:didChangeConnected:cameraName:)]) {
            [strongSelf.delegate sonyClient:strongSelf didChangeConnected:NO cameraName:strongSelf.cameraName];
        }
    });
}

#pragma mark - POSIX TCP PTP/IP

- (int)connectTcpSocket:(NSString *)ip port:(uint16_t)port timeoutSec:(double)timeoutSec {
    int sock = socket(AF_INET, SOCK_STREAM, 0);
    if (sock < 0) return -1;

    int flags = fcntl(sock, F_GETFL, 0);
    if (flags >= 0) {
        fcntl(sock, F_SETFL, flags | O_NONBLOCK);
    }

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    if (inet_pton(AF_INET, [ip UTF8String], &addr.sin_addr) <= 0) {
        close(sock);
        return -1;
    }

    int res = connect(sock, (struct sockaddr *)&addr, sizeof(addr));
    if (res < 0) {
        if (errno != EINPROGRESS) {
            close(sock);
            return -1;
        }
        fd_set wfds;
        FD_ZERO(&wfds);
        FD_SET(sock, &wfds);
        struct timeval tv;
        tv.tv_sec = (long)timeoutSec;
        tv.tv_usec = (suseconds_t)((timeoutSec - (long)timeoutSec) * 1000000.0);
        int sel = select(sock + 1, NULL, &wfds, NULL, &tv);
        if (sel <= 0) {
            close(sock);
            return -1;
        }
        int soErr = 0;
        socklen_t len = sizeof(soErr);
        getsockopt(sock, SOL_SOCKET, SO_ERROR, &soErr, &len);
        if (soErr != 0) {
            close(sock);
            return -1;
        }
    }

    // Restore blocking mode with read/write timeouts
    if (flags >= 0) {
        fcntl(sock, F_SETFL, flags & ~O_NONBLOCK);
    }
    struct timeval rwTimeout;
    rwTimeout.tv_sec = 2;
    rwTimeout.tv_usec = 500000;
    setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &rwTimeout, sizeof(rwTimeout));
    setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &rwTimeout, sizeof(rwTimeout));
    return sock;
}

- (BOOL)writeAllSocket:(int)sock data:(NSData *)data {
    if (sock < 0 || !data) return NO;
    const uint8_t *bytes = (const uint8_t *)data.bytes;
    NSUInteger total = data.length;
    NSUInteger sent = 0;
    while (sent < total) {
        ssize_t n = send(sock, bytes + sent, total - sent, 0);
        if (n <= 0) return NO;
        sent += (NSUInteger)n;
    }
    return YES;
}

- (BOOL)readExactSocket:(int)sock length:(NSUInteger)length outBuffer:(uint8_t *)outBuf {
    if (sock < 0) return NO;
    NSUInteger got = 0;
    while (got < length) {
        ssize_t n = recv(sock, outBuf + got, length - got, 0);
        if (n <= 0) return NO;
        got += (NSUInteger)n;
    }
    return YES;
}

- (BOOL)readPtpPacketFromSocket:(int)sock outType:(uint32_t *)outType outPayload:(NSData **)outPayload {
    uint8_t hdr[8];
    if (![self readExactSocket:sock length:8 outBuffer:hdr]) return NO;
    uint32_t totalLen = ZVReadUInt32LE(hdr);
    uint32_t pktType = ZVReadUInt32LE(hdr + 4);
    if (totalLen < 8 || totalLen > 8 * 1024 * 1024) return NO;

    NSUInteger payloadLen = (NSUInteger)(totalLen - 8);
    NSMutableData *payload = [NSMutableData dataWithLength:payloadLen];
    if (payloadLen > 0) {
        if (![self readExactSocket:sock length:payloadLen outBuffer:(uint8_t *)payload.mutableBytes]) {
            return NO;
        }
    }
    if (outType) *outType = pktType;
    if (outPayload) *outPayload = payload;
    return YES;
}

- (NSData *)buildPacketType:(uint32_t)pktType payload:(NSData *)payload {
    uint32_t totalLen = (uint32_t)(8 + payload.length);
    NSMutableData *buf = [NSMutableData dataWithLength:totalLen];
    uint8_t *p = (uint8_t *)buf.mutableBytes;
    ZVWriteUInt32LE(p, totalLen);
    ZVWriteUInt32LE(p + 4, pktType);
    if (payload.length > 0) {
        memcpy(p + 8, payload.bytes, payload.length);
    }
    return buf;
}

- (NSData *)buildOperationPacket:(uint16_t)opCode txId:(uint32_t)txId params:(NSArray<NSNumber *> *)params dataPhase:(uint32_t)dataPhase {
    NSUInteger count = params ? params.count : 0;
    NSMutableData *payload = [NSMutableData dataWithLength:10 + count * 4];
    uint8_t *p = (uint8_t *)payload.mutableBytes;
    ZVWriteUInt32LE(p, dataPhase);
    ZVWriteUInt16LE(p + 4, opCode);
    ZVWriteUInt32LE(p + 6, txId);
    for (NSUInteger i = 0; i < count; i++) {
        ZVWriteUInt32LE(p + 10 + i * 4, [params[i] unsignedIntValue]);
    }
    return [self buildPacketType:kPtpOpReq payload:payload];
}

- (BOOL)sendOperation:(uint16_t)opCode params:(NSArray<NSNumber *> *)params outData:(NSData **)outData {
    if (self.cmdSock < 0) return NO;
    uint32_t tx = self.txId++;
    NSData *req = [self buildOperationPacket:opCode txId:tx params:params dataPhase:1];
    if (![self writeAllSocket:self.cmdSock data:req]) return NO;

    NSMutableData *collected = [NSMutableData data];
    for (int i = 0; i < 64; i++) {
        uint32_t pType = 0;
        NSData *pBody = nil;
        if (![self readPtpPacketFromSocket:self.cmdSock outType:&pType outPayload:&pBody]) {
            return NO;
        }
        if (pType == kPtpStartData) {
            [collected setLength:0];
        } else if ((pType == kPtpData || pType == kPtpEndData) && pBody.length > 4) {
            [collected appendBytes:((const uint8_t *)pBody.bytes) + 4 length:pBody.length - 4];
        } else if (pType == kPtpOpResp && pBody.length >= 6) {
            if (outData) *outData = collected;
            uint16_t respCode = ZVReadUInt16LE((const uint8_t *)pBody.bytes);
            return (respCode == 0x2001);
        }
    }
    return NO;
}

- (BOOL)openPtpIpHandshakeToIP:(NSString *)ip {
    int sock = [self connectTcpSocket:ip port:15740 timeoutSec:2.2];
    if (sock < 0) return NO;
    self.cmdSock = sock;

    // Build InitCommandRequest: 16-byte GUID + UTF-16LE null-terminated name + protocol version 0x00010000
    static const uint8_t guid[16] = {
        0x5A, 0x56, 0x45, 0x31, 0x30, 0x2D, 0x49, 0x50,
        0x41, 0x44, 0x4D, 0x49, 0x4E, 0x49, 0x32, 0x01
    };
    NSData *nameUtf16 = [@"ZVMonitorPlus" dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
    NSMutableData *initPayload = [NSMutableData dataWithLength:16 + nameUtf16.length + 2 + 4];
    uint8_t *ipPtr = (uint8_t *)initPayload.mutableBytes;
    memcpy(ipPtr, guid, 16);
    memcpy(ipPtr + 16, nameUtf16.bytes, nameUtf16.length);
    ipPtr[16 + nameUtf16.length] = 0;
    ipPtr[16 + nameUtf16.length + 1] = 0;
    ZVWriteUInt32LE(ipPtr + 16 + nameUtf16.length + 2, 0x00010000);

    if (![self writeAllSocket:self.cmdSock data:[self buildPacketType:kPtpInitCmdReq payload:initPayload]]) {
        return NO;
    }

    uint32_t ackType = 0;
    NSData *ackBody = nil;
    if (![self readPtpPacketFromSocket:self.cmdSock outType:&ackType outPayload:&ackBody]) {
        return NO;
    }
    if (ackType == kPtpInitFail || ackType != kPtpInitCmdAck || ackBody.length < 4) {
        return NO;
    }
    uint32_t connNum = ZVReadUInt32LE((const uint8_t *)ackBody.bytes);

    int esock = [self connectTcpSocket:ip port:15740 timeoutSec:1.2];
    if (esock >= 0) {
        self.evtSock = esock;
        uint8_t evtBuf[4];
        ZVWriteUInt32LE(evtBuf, connNum);
        [self writeAllSocket:esock data:[self buildPacketType:kPtpInitEvtReq payload:[NSData dataWithBytes:evtBuf length:4]]];
        usleep(80000);
    }

    [self sendOperation:kOpOpenSession params:@[@1] outData:nil];
    [self sendOperation:kOpSdioConnect params:@[@1, @0, @0] outData:nil];
    [self sendOperation:kOpSdioConnect params:@[@2, @0, @0] outData:nil];
    [self sendOperation:kOpSdioExtInfo params:@[@300] outData:nil];
    [self sendOperation:kOpSdioConnect params:@[@3, @0, @0] outData:nil];
    return YES;
}

- (void)startPtpLiveviewPolling {
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.netQueue);
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, (uint64_t)(55 * NSEC_PER_MSEC), (uint64_t)(10 * NSEC_PER_MSEC));
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) selfRef = weakSelf;
        if (!selfRef || selfRef.disposed || selfRef.cmdSock < 0) return;
        @autoreleasepool {
            NSData *objData = nil;
            if ([selfRef sendOperation:kOpGetObject params:@[@(0xFFFFC002U)] outData:&objData] && objData.length > 100) {
                const uint8_t *bytes = (const uint8_t *)objData.bytes;
                for (NSUInteger i = 0; i + 1 < objData.length; i++) {
                    if (bytes[i] == 0xFF && bytes[i + 1] == 0xD8) {
                        NSData *jpeg = [NSData dataWithBytes:bytes + i length:objData.length - i];
                        [selfRef emitFrame:jpeg];
                        break;
                    }
                }
            }
        }
    });
    self.pollTimer = timer;
    dispatch_resume(timer);
}

#pragma mark - HTTP LiveView & MJPEG Stream

- (BOOL)startStreamingURL:(NSString *)urlStr mjpeg:(BOOL)mjpeg {
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) return NO;

    self.mjpegMode = mjpeg;
    @synchronized (self.streamBuffer) {
        [self.streamBuffer setLength:0];
    }

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 10.0;
    cfg.timeoutIntervalForResource = 0;
    cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;

    self.streamSession = [NSURLSession sessionWithConfiguration:cfg delegate:self delegateQueue:nil];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;

    dispatch_semaphore_t hdrSem = dispatch_semaphore_create(0);
    __block BOOL opened = NO;

    // Wait briefly for initial HTTP response headers via delegate callback
    self.streamTask = [self.streamSession dataTaskWithRequest:req];
    objc_setAssociatedObject(self.streamTask, "hdrSem", hdrSem, OBJC_ASSOCIATION_RETAIN);
    objc_setAssociatedObject(self.streamTask, "openedPtr", [NSValue valueWithPointer:&opened], OBJC_ASSOCIATION_RETAIN);
    [self.streamTask resume];

    if (mjpeg) {
        return YES;
    }

    dispatch_semaphore_wait(hdrSem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.8 * NSEC_PER_SEC)));
    return opened;
}

- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)dataTask
didReceiveResponse:(NSURLResponse *)response
 completionHandler:(void (^)(NSURLSessionResponseDisposition disposition))completionHandler {
    BOOL ok = YES;
    if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
        NSInteger code = ((NSHTTPURLResponse *)response).statusCode;
        ok = (code >= 200 && code < 400);
        [self appendLog:[NSString stringWithFormat:@"HTTP Stream status: %ld", (long)code]];
    }

    dispatch_semaphore_t sem = objc_getAssociatedObject(dataTask, "hdrSem");
    NSValue *ptrVal = objc_getAssociatedObject(dataTask, "openedPtr");
    if (ptrVal) {
        BOOL *pOpened = (BOOL *)ptrVal.pointerValue;
        if (pOpened) *pOpened = ok;
    }
    if (sem) dispatch_semaphore_signal(sem);

    completionHandler(ok ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask didReceiveData:(NSData *)data {
    if (self.disposed || data.length == 0) return;
    @autoreleasepool {
        if (self.mjpegMode) {
            [self parseMjpegChunk:data];
        } else {
            [self parseSonyLiveviewChunk:data];
        }
    }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    dispatch_semaphore_t sem = objc_getAssociatedObject(task, "hdrSem");
    if (sem) dispatch_semaphore_signal(sem);
    if (!self.disposed && error && error.code != NSURLErrorCancelled) {
        [self appendLog:[NSString stringWithFormat:@"Stream terputus: %@", error.localizedDescription]];
    }
}

- (void)parseSonyLiveviewChunk:(NSData *)chunk {
    @synchronized (self.streamBuffer) {
        [self.streamBuffer appendData:chunk];
        if (self.streamBuffer.length > 4 * 1024 * 1024) {
            NSUInteger keep = 512 * 1024;
            NSData *tail = [self.streamBuffer subdataWithRange:NSMakeRange(self.streamBuffer.length - keep, keep)];
            [self.streamBuffer setData:tail];
        }

        while (self.streamBuffer.length >= 136) {
            const uint8_t *buf = (const uint8_t *)self.streamBuffer.bytes;
            NSUInteger len = self.streamBuffer.length;
            NSInteger syncIdx = -1;

            for (NSUInteger i = 0; i + 12 <= len; i++) {
                if (buf[i] == 0xFF &&
                    (buf[i + 1] == 0x01 || buf[i + 1] == 0x02 || buf[i + 1] == 0x11 || buf[i + 1] == 0x12) &&
                    buf[i + 8] == 0x24 &&
                    buf[i + 9] == 0x35 &&
                    buf[i + 10] == 0x68 &&
                    buf[i + 11] == 0x79) {
                    syncIdx = (NSInteger)i;
                    break;
                }
            }

            if (syncIdx < 0) {
                if (len > 12) {
                    [self.streamBuffer replaceBytesInRange:NSMakeRange(0, len - 12) withBytes:NULL length:0];
                }
                return;
            }

            if (syncIdx > 0) {
                [self.streamBuffer replaceBytesInRange:NSMakeRange(0, (NSUInteger)syncIdx) withBytes:NULL length:0];
                buf = (const uint8_t *)self.streamBuffer.bytes;
                len = self.streamBuffer.length;
            }

            if (len < 136) return;

            uint8_t payloadType = buf[1];
            uint32_t jpegSize = ((uint32_t)buf[12] << 16) | ((uint32_t)buf[13] << 8) | (uint32_t)buf[14];
            uint32_t paddingSize = buf[15];
            NSUInteger totalSize = 136 + (NSUInteger)jpegSize + (NSUInteger)paddingSize;

            if (jpegSize == 0 || jpegSize > 2 * 1024 * 1024) {
                [self.streamBuffer replaceBytesInRange:NSMakeRange(0, 1) withBytes:NULL length:0];
                continue;
            }

            if (len < totalSize) return;

            if (payloadType == 0x01 && jpegSize >= 4 && buf[136] == 0xFF && buf[137] == 0xD8) {
                NSData *jpeg = [NSData dataWithBytes:buf + 136 length:jpegSize];
                [self emitFrame:jpeg];
            }

            [self.streamBuffer replaceBytesInRange:NSMakeRange(0, totalSize) withBytes:NULL length:0];
        }
    }
}

- (void)parseMjpegChunk:(NSData *)chunk {
    @synchronized (self.streamBuffer) {
        [self.streamBuffer appendData:chunk];
        if (self.streamBuffer.length > 4 * 1024 * 1024) {
            [self.streamBuffer setLength:0];
            return;
        }

        while (self.streamBuffer.length >= 4) {
            const uint8_t *buf = (const uint8_t *)self.streamBuffer.bytes;
            NSUInteger len = self.streamBuffer.length;

            NSInteger soi = -1;
            for (NSUInteger i = 0; i + 1 < len; i++) {
                if (buf[i] == 0xFF && buf[i + 1] == 0xD8) {
                    soi = (NSInteger)i;
                    break;
                }
            }
            if (soi < 0) {
                if (len > 1) {
                    [self.streamBuffer replaceBytesInRange:NSMakeRange(0, len - 1) withBytes:NULL length:0];
                }
                return;
            }

            if (soi > 0) {
                [self.streamBuffer replaceBytesInRange:NSMakeRange(0, (NSUInteger)soi) withBytes:NULL length:0];
                buf = (const uint8_t *)self.streamBuffer.bytes;
                len = self.streamBuffer.length;
            }

            NSInteger eoi = -1;
            for (NSUInteger j = 2; j + 1 < len; j++) {
                if (buf[j] == 0xFF && buf[j + 1] == 0xD9) {
                    eoi = (NSInteger)(j + 2);
                    break;
                }
            }
            if (eoi < 0) return;

            NSData *jpeg = [NSData dataWithBytes:buf length:(NSUInteger)eoi];
            [self emitFrame:jpeg];
            [self.streamBuffer replaceBytesInRange:NSMakeRange(0, (NSUInteger)eoi) withBytes:NULL length:0];
        }
    }
}

- (void)emitFrame:(NSData *)jpegData {
    if (!jpegData || jpegData.length < 4) return;
    id<ZVSonyClientDelegate> del = self.delegate;
    if (del && [del respondsToSelector:@selector(sonyClient:didReceiveJPEGData:)]) {
        [del sonyClient:self didReceiveJPEGData:jpegData];
    }
}

#pragma mark - ScalarWebAPI & Remote Controls

- (NSString *)callScalarStartLiveview {
    return [self callScalarMethod:@"startLiveview" params:@[]];
}

- (NSString *)callScalarMethod:(NSString *)method params:(NSArray *)params {
    if (!self.scalarActionURL) return nil;
    NSURL *url = [NSURL URLWithString:self.scalarActionURL];
    if (!url) return nil;

    NSDictionary *bodyObj = @{
        @"method": method,
        @"params": params ?: @[],
        @"id": @1,
        @"version": @"1.0"
    };
    NSData *bodyData = [NSJSONSerialization dataWithJSONObject:bodyObj options:0 error:nil];

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    req.HTTPBody = bodyData;
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];

    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block NSString *resultStr = nil;
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 2.0;
    NSURLSession *sess = [NSURLSession sessionWithConfiguration:cfg];

    [[sess dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (!err && data) {
            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            id res = json[@"result"];
            if ([res isKindOfClass:[NSArray class]] && ((NSArray *)res).count > 0 && [res[0] isKindOfClass:[NSString class]]) {
                resultStr = res[0];
            }
        }
        dispatch_semaphore_signal(sem);
    }] resume];

    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)));
    [sess invalidateAndCancel];
    return resultStr;
}

- (BOOL)sendSonyControlProp:(uint16_t)propCode {
    if (self.cmdSock < 0) return NO;
    uint32_t txDown = self.txId++;
    NSData *opDown = [self buildOperationPacket:kOpSdioControl txId:txDown params:@[@(propCode)] dataPhase:2];

    uint8_t startBytes[12];
    ZVWriteUInt32LE(startBytes, txDown);
    ZVWriteUInt32LE(startBytes + 4, 2);
    ZVWriteUInt32LE(startBytes + 8, 0);
    NSData *startPkt = [self buildPacketType:kPtpStartData payload:[NSData dataWithBytes:startBytes length:12]];

    uint8_t endBytes[6];
    ZVWriteUInt32LE(endBytes, txDown);
    ZVWriteUInt16LE(endBytes + 4, 2);
    NSData *endPkt = [self buildPacketType:kPtpEndData payload:[NSData dataWithBytes:endBytes length:6]];

    NSMutableData *downBundle = [NSMutableData dataWithData:opDown];
    [downBundle appendData:startPkt];
    [downBundle appendData:endPkt];
    if (![self writeAllSocket:self.cmdSock data:downBundle]) return NO;

    uint32_t pType = 0;
    NSData *pBody = nil;
    [self readPtpPacketFromSocket:self.cmdSock outType:&pType outPayload:&pBody];

    uint32_t txUp = self.txId++;
    NSData *opUp = [self buildOperationPacket:kOpSdioControl txId:txUp params:@[@(propCode)] dataPhase:2];
    ZVWriteUInt32LE(startBytes, txUp);
    NSData *startUp = [self buildPacketType:kPtpStartData payload:[NSData dataWithBytes:startBytes length:12]];
    ZVWriteUInt32LE(endBytes, txUp);
    ZVWriteUInt16LE(endBytes + 4, 1);
    NSData *endUp = [self buildPacketType:kPtpEndData payload:[NSData dataWithBytes:endBytes length:6]];

    NSMutableData *upBundle = [NSMutableData dataWithData:opUp];
    [upBundle appendData:startUp];
    [upBundle appendData:endUp];
    [self writeAllSocket:self.cmdSock data:upBundle];
    [self readPtpPacketFromSocket:self.cmdSock outType:&pType outPayload:&pBody];
    return YES;
}

- (void)triggerRecordWithCompletion:(void (^)(BOOL ok, BOOL recording))completion {
    self.recording = !self.recording;
    BOOL targetRec = self.recording;
    [self appendLog:[NSString stringWithFormat:@"[rec] Toggle -> %@", targetRec ? @"START" : @"STOP"]];

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.netQueue, ^{
        __strong typeof(weakSelf) selfRef = weakSelf;
        BOOL ok = NO;
        if (selfRef && selfRef.connected && !selfRef.mjpegMode) {
            ok = [selfRef sendSonyControlProp:kSonyPropRec];
            if (!ok && selfRef.scalarActionURL) {
                [selfRef callScalarMethod:(targetRec ? @"startMovieRec" : @"stopMovieRec") params:@[]];
                ok = YES;
            }
        } else {
            ok = YES;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(ok, targetRec);
        });
    });
}

- (void)triggerShutterWithCompletion:(void (^)(BOOL ok))completion {
    [self appendLog:@"[shutter] Trigger"];
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.netQueue, ^{
        __strong typeof(weakSelf) selfRef = weakSelf;
        BOOL ok = NO;
        if (selfRef && selfRef.connected && !selfRef.mjpegMode) {
            ok = [selfRef sendSonyControlProp:kSonyPropShutter];
            if (!ok && selfRef.scalarActionURL) {
                [selfRef callScalarMethod:@"actTakePicture" params:@[]];
                ok = YES;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(ok);
        });
    });
}

@end
