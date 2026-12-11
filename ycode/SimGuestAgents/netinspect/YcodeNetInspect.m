// libYcodeNetInspect.dylib: the Network inspector's in-app agent for the
// Ycode simulator (docs/beta7/b7-netinspect.md; the host side and the file
// formats are YcodeSimFeatures/NetInspect*.swift). Original Ycode code, built
// with the iOS simulator SDK's public headers.
//
// ycode-simd launches an app with DYLD_INSERT_LIBRARIES naming this library
// and YCODE_NET_DIR naming a directory of the device (NetInspectStaging.swift).
// Inside the app it:
//   - registers a URLProtocol subclass through the public API
//     (+[NSURLProtocol registerClass:]) and puts it first in the
//     protocolClasses of the default and ephemeral session configurations,
//     so every HTTP(S) request of URLSession (and NSURLConnection) passes
//     through it at the app level: HTTPS is readable without a
//     man-in-the-middle certificate;
//   - answers a request from the first matching mock rule of
//     `<dir>/mocks.json` (status, headers, body, delay, or an error), or
//     passes it on with its own URLSession and records what happened;
//   - records connection-level metadata (remote address, local port, bytes,
//     times) of the app's TCP and UDP sockets through dyld's interposing
//     section (a public dyld feature), for traffic outside URLSession.
// Records are JSON lines appended to `<dir>/capture.jsonl`, one write(2)
// each (O_APPEND):
//   {"e":"start","id":…}   a request began (method, URL, request headers and body)
//   {"e":"end","id":…}     it ended (status, response headers and body, timing, error, mock)
//   {"e":"open","id":…}    a socket connected;  {"e":"conn","id":…} it closed (bytes)
// Bodies are base64 and cut at YCODE_NET_BODY_LIMIT bytes (default 262144).
// A file `<dir>/paused` stops recording (mocks still apply).
// YCODE_NET_CONNECTIONS=0 turns the socket records off.

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <os/lock.h>
#include <stdatomic.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/uio.h>
#include <unistd.h>

static NSString *gDir;
static int gFd = -1;
static NSUInteger gBodyLimit = 262144;
static NSString *gApp = @"";
static char gAppC[256] = "";
static char gPausedPath[1024] = "";
static int gPid;
static atomic_uint gSeq;
static os_unfair_lock gWriteLock = OS_UNFAIR_LOCK_INIT;
static NSString *const kHandled = @"dev.ycode.net-inspect.handled";

static double now(void) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (double)tv.tv_sec + (double)tv.tv_usec / 1e6;
}

static void say(NSString *s) {
    fprintf(stderr, "ycode-net: %s\n", s.UTF8String);
}

// MARK: - Writing records

static void writeLine(const char *bytes, size_t length) {
    if (gFd < 0) return;
    os_unfair_lock_lock(&gWriteLock);
    size_t off = 0;
    while (off < length) {
        ssize_t n = write(gFd, bytes + off, length - off);
        if (n <= 0) break;
        off += (size_t)n;
    }
    os_unfair_lock_unlock(&gWriteLock);
}

static BOOL paused(void) {
    struct stat st;
    return gPausedPath[0] && stat(gPausedPath, &st) == 0;
}

static void writeRecord(NSDictionary *record) {
    if (gFd < 0) return;
    NSData *json = [NSJSONSerialization dataWithJSONObject:record options:0 error:nil];
    if (!json) return;
    NSMutableData *line = [json mutableCopy];
    [line appendBytes:"\n" length:1];
    writeLine(line.bytes, line.length);
}

static NSDictionary *bodyFields(NSData *data, NSString *prefix, NSUInteger total) {
    if (!data) return @{};
    NSData *kept = data.length > gBodyLimit ? [data subdataWithRange:NSMakeRange(0, gBodyLimit)] : data;
    return @{[prefix stringByAppendingString:@"Body"]: [kept base64EncodedStringWithOptions:0],
             [prefix stringByAppendingString:@"BodySize"]: @(total),
             [prefix stringByAppendingString:@"BodyTruncated"]: @(total > kept.length)};
}

// MARK: - Glob patterns (the same rules as NetMockRule.matches in YcodeSimFeatures)

/// `*` any run of characters (slashes too), `?` one character, everything else itself.
static BOOL globMatch(const char *p, const char *s) {
    const char *star = NULL, *mark = NULL;
    while (*s) {
        if (*p == '?' || (*p && *p != '*' && *p == *s)) { p++; s++; continue; }
        if (*p == '*') { star = p++; mark = s; continue; }
        if (star) { p = star + 1; s = ++mark; continue; }
        return NO;
    }
    while (*p == '*') p++;
    return *p == 0;
}

// MARK: - Mock rules

static NSArray<NSDictionary *> *gRules;
static struct timespec gRulesTime;
static off_t gRulesSize = -1;
static os_unfair_lock gRulesLock = OS_UNFAIR_LOCK_INIT;

/// The rules of `<dir>/mocks.json`, read again when the file changes.
static NSArray<NSDictionary *> *currentRules(void) {
    if (!gDir) return @[];
    NSString *path = [gDir stringByAppendingPathComponent:@"mocks.json"];
    struct stat st;
    os_unfair_lock_lock(&gRulesLock);
    if (stat(path.fileSystemRepresentation, &st) != 0) {
        gRules = @[];
        gRulesSize = -1;
    } else if (st.st_size != gRulesSize || st.st_mtimespec.tv_sec != gRulesTime.tv_sec || st.st_mtimespec.tv_nsec != gRulesTime.tv_nsec) {
        gRulesSize = st.st_size;
        gRulesTime = st.st_mtimespec;
        NSData *data = [NSData dataWithContentsOfFile:path];
        id root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        id rules = [root isKindOfClass:[NSDictionary class]] ? root[@"rules"] : nil;
        gRules = [rules isKindOfClass:[NSArray class]] ? rules : @[];
    }
    NSArray *out = gRules ?: @[];
    os_unfair_lock_unlock(&gRulesLock);
    return out;
}

static NSDictionary *matchingRule(NSURLRequest *request) {
    NSString *url = request.URL.absoluteString ?: @"";
    NSString *method = (request.HTTPMethod ?: @"GET").uppercaseString;
    for (NSDictionary *r in currentRules()) {
        if (![r isKindOfClass:[NSDictionary class]]) continue;
        if ([r[@"enabled"] respondsToSelector:@selector(boolValue)] && ![r[@"enabled"] boolValue]) continue;
        NSString *app = [r[@"app"] isKindOfClass:[NSString class]] ? r[@"app"] : nil;
        if (app.length && ![app isEqualToString:gApp]) continue;
        NSString *m = [r[@"method"] isKindOfClass:[NSString class]] ? [r[@"method"] uppercaseString] : @"*";
        if (m.length && ![m isEqualToString:@"*"] && ![m isEqualToString:method]) continue;
        NSString *pattern = [r[@"url"] isKindOfClass:[NSString class]] ? r[@"url"] : nil;
        if (!pattern.length || !globMatch(pattern.UTF8String, url.UTF8String)) continue;
        return r;
    }
    return nil;
}

static NSInteger errorCode(id name) {
    if ([name isKindOfClass:[NSNumber class]]) return [name integerValue];
    if ([name isKindOfClass:[NSString class]] && [name length] && ([name characterAtIndex:0] == '-' || isdigit([name characterAtIndex:0])))
        return [name integerValue];
    NSDictionary *codes = @{@"cancelled": @(NSURLErrorCancelled), @"timedOut": @(NSURLErrorTimedOut),
                            @"cannotFindHost": @(NSURLErrorCannotFindHost), @"cannotConnectToHost": @(NSURLErrorCannotConnectToHost),
                            @"networkConnectionLost": @(NSURLErrorNetworkConnectionLost),
                            @"notConnectedToInternet": @(NSURLErrorNotConnectedToInternet),
                            @"badServerResponse": @(NSURLErrorBadServerResponse),
                            @"secureConnectionFailed": @(NSURLErrorSecureConnectionFailed),
                            @"dnsLookupFailed": @(NSURLErrorDNSLookupFailed),
                            @"resourceUnavailable": @(NSURLErrorResourceUnavailable)};
    NSNumber *n = [name isKindOfClass:[NSString class]] ? codes[name] : nil;
    return n ? n.integerValue : NSURLErrorUnknown;
}

static NSString *contentTypeForFile(NSString *path) {
    NSDictionary *types = @{@"json": @"application/json", @"txt": @"text/plain; charset=utf-8", @"html": @"text/html; charset=utf-8",
                            @"xml": @"application/xml", @"png": @"image/png", @"jpg": @"image/jpeg", @"jpeg": @"image/jpeg",
                            @"gif": @"image/gif", @"webp": @"image/webp", @"svg": @"image/svg+xml"};
    return types[path.pathExtension.lowercaseString] ?: @"application/octet-stream";
}

// MARK: - The URL protocol

@class YcodeNetProtocol;

/// The pass-through session's delegate: hands each task's events to its protocol.
@interface YcodeNetSessionDelegate : NSObject <NSURLSessionDataDelegate>
@end

@interface YcodeNetProtocol : NSURLProtocol <NSURLAuthenticationChallengeSender>
@property(nonatomic, strong) NSThread *clientThread;
@property(nonatomic, copy) NSArray<NSString *> *modes;
@property(nonatomic, copy) NSString *recordID;
@property(nonatomic) double started;
@property(nonatomic, strong) NSURLSessionDataTask *task;
@property(nonatomic, strong) NSMutableData *received;
@property(nonatomic) NSUInteger receivedTotal;
@property(nonatomic, strong) NSHTTPURLResponse *response;
@property(nonatomic, strong) NSDictionary *timing;
@property(nonatomic, strong) dispatch_block_t mockBlock;
@property(nonatomic, copy) void (^challengeHandler)(NSURLSessionAuthChallengeDisposition, NSURLCredential *);
@property(nonatomic) BOOL recording;
@property(nonatomic) BOOL redirected;
- (void)taskReceivedResponse:(NSURLResponse *)response;
- (void)taskReceivedData:(NSData *)data;
- (void)taskRedirectedTo:(NSURLRequest *)request response:(NSHTTPURLResponse *)response;
- (void)taskChallenged:(NSURLAuthenticationChallenge *)challenge handler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))handler;
- (void)taskMetrics:(NSURLSessionTaskMetrics *)metrics;
- (void)taskCompleted:(NSError *)error;
@end

static NSURLSession *gSession;
static NSMutableDictionary<NSNumber *, YcodeNetProtocol *> *gTasks;
static os_unfair_lock gTasksLock = OS_UNFAIR_LOCK_INIT;
static IMP gDefaultConfiguration, gEphemeralConfiguration;

static YcodeNetProtocol *protocolFor(NSURLSessionTask *task) {
    os_unfair_lock_lock(&gTasksLock);
    YcodeNetProtocol *p = gTasks[@(task.taskIdentifier)];
    os_unfair_lock_unlock(&gTasksLock);
    return p;
}

@implementation YcodeNetSessionDelegate
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask didReceiveResponse:(NSURLResponse *)response
    completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    [protocolFor(dataTask) taskReceivedResponse:response];
    completionHandler(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask didReceiveData:(NSData *)data {
    [protocolFor(dataTask) taskReceivedData:data];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler {
    YcodeNetProtocol *p = protocolFor(task);
    if (!p) { completionHandler(request); return; }
    [p taskRedirectedTo:request response:response];
    completionHandler(nil);
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))completionHandler {
    YcodeNetProtocol *p = protocolFor(task);
    if (!p) { completionHandler(NSURLSessionAuthChallengePerformDefaultHandling, nil); return; }
    [p taskChallenged:challenge handler:completionHandler];
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask willCacheResponse:(NSCachedURLResponse *)proposedResponse
    completionHandler:(void (^)(NSCachedURLResponse *))completionHandler {
    completionHandler(nil);   // the app's own session decides about caching
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didFinishCollectingMetrics:(NSURLSessionTaskMetrics *)metrics {
    [protocolFor(task) taskMetrics:metrics];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    YcodeNetProtocol *p = protocolFor(task);
    os_unfair_lock_lock(&gTasksLock);
    [gTasks removeObjectForKey:@(task.taskIdentifier)];
    os_unfair_lock_unlock(&gTasksLock);
    [p taskCompleted:error];
}
@end

/// A block run on the protocol's client thread (URLProtocol's rule).
@interface YcodeNetBlock : NSObject
@property(nonatomic, copy) dispatch_block_t block;
- (void)run;
@end
@implementation YcodeNetBlock
- (void)run { self.block(); }
@end

static NSURLSession *passThroughSession(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // The configuration from the original getter: the pass-through session must not list this protocol.
        NSURLSessionConfiguration *c = ((NSURLSessionConfiguration * (*)(id, SEL))gDefaultConfiguration)(
            [NSURLSessionConfiguration class], @selector(defaultSessionConfiguration));
        c.protocolClasses = @[];
        c.URLCache = nil;
        c.HTTPCookieStorage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
        NSOperationQueue *q = [[NSOperationQueue alloc] init];
        q.maxConcurrentOperationCount = 1;
        q.name = @"dev.ycode.net-inspect";
        gTasks = [NSMutableDictionary dictionary];
        gSession = [NSURLSession sessionWithConfiguration:c delegate:[YcodeNetSessionDelegate new] delegateQueue:q];
    });
    return gSession;
}

static NSData *requestBody(NSURLRequest *request) {
    if (request.HTTPBody) return request.HTTPBody;
    NSInputStream *stream = request.HTTPBodyStream;
    if (!stream) return nil;
    NSMutableData *data = [NSMutableData data];
    uint8_t buffer[16384];
    [stream open];
    while (data.length < (64u << 20)) {
        NSInteger n = [stream read:buffer maxLength:sizeof buffer];
        if (n <= 0) break;
        [data appendBytes:buffer length:(NSUInteger)n];
    }
    [stream close];
    return data;
}

static NSDictionary *headers(NSDictionary *h) { return [h isKindOfClass:[NSDictionary class]] ? h : @{}; }

@implementation YcodeNetProtocol

+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    NSString *scheme = request.URL.scheme.lowercaseString;
    if (!([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"])) return NO;
    return [NSURLProtocol propertyForKey:kHandled inRequest:request] == nil;
}

+ (BOOL)canInitWithTask:(NSURLSessionTask *)task {
    if ([task isKindOfClass:[NSURLSessionStreamTask class]] || [task isKindOfClass:[NSURLSessionWebSocketTask class]]) return NO;
    NSURLRequest *r = task.currentRequest ?: task.originalRequest;
    return r && [self canInitWithRequest:r];
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }

- (void)onClient:(dispatch_block_t)block {
    YcodeNetBlock *b = [YcodeNetBlock new];
    b.block = block;
    NSThread *t = self.clientThread;
    if (!t || t == [NSThread currentThread]) { block(); return; }
    [b performSelector:@selector(run) onThread:t withObject:nil waitUntilDone:NO modes:self.modes];
}

- (void)startLoading {
    self.clientThread = [NSThread currentThread];
    NSMutableArray *modes = [NSMutableArray arrayWithObject:NSDefaultRunLoopMode];
    NSString *mode = [[NSRunLoop currentRunLoop] currentMode];
    if (mode && ![mode isEqualToString:NSDefaultRunLoopMode]) [modes addObject:mode];
    self.modes = modes;
    self.started = now();
    self.recording = gFd >= 0 && !paused();
    self.recordID = [NSString stringWithFormat:@"%d-%u", gPid, atomic_fetch_add(&gSeq, 1) + 1];
    NSURLRequest *request = self.request;
    NSData *body = requestBody(request);
    if (self.recording) {
        NSMutableDictionary *r = [@{@"e": @"start", @"id": self.recordID, @"kind": @"http", @"app": gApp, @"pid": @(gPid),
                                   @"t": @(self.started), @"method": request.HTTPMethod ?: @"GET",
                                   @"url": request.URL.absoluteString ?: @"", @"reqHeaders": headers(request.allHTTPHeaderFields)} mutableCopy];
        [r addEntriesFromDictionary:bodyFields(body, @"req", body.length)];
        writeRecord(r);
    }
    NSDictionary *rule = matchingRule(request);
    if (rule) { [self answerWithRule:rule]; return; }

    NSMutableURLRequest *forward = [request mutableCopy];
    [NSURLProtocol setProperty:@YES forKey:kHandled inRequest:forward];
    if (body && !request.HTTPBody) { forward.HTTPBodyStream = nil; forward.HTTPBody = body; }
    self.received = [NSMutableData data];
    NSURLSession *session = passThroughSession();
    NSURLSessionDataTask *task = [session dataTaskWithRequest:forward];
    os_unfair_lock_lock(&gTasksLock);
    gTasks[@(task.taskIdentifier)] = self;
    os_unfair_lock_unlock(&gTasksLock);
    self.task = task;
    [task resume];
}

- (void)stopLoading {
    if (self.mockBlock) { dispatch_block_cancel(self.mockBlock); self.mockBlock = nil; }
    NSURLSessionDataTask *t = self.task;
    if (t && t.state == NSURLSessionTaskStateRunning) [t cancel];
}

// MARK: Mocks

- (void)answerWithRule:(NSDictionary *)rule {
    NSString *ruleID = [rule[@"id"] isKindOfClass:[NSString class]] ? rule[@"id"] : @"";
    double delay = [rule[@"delay"] respondsToSelector:@selector(doubleValue)] ? [rule[@"delay"] doubleValue] / 1000.0 : 0;
    NSURLRequest *request = self.request;
    __weak YcodeNetProtocol *weakSelf = self;
    dispatch_block_t answer = dispatch_block_create(0, ^{
        YcodeNetProtocol *me = weakSelf;
        if (!me) return;
        me.mockBlock = nil;
        if ([rule[@"fail"] isKindOfClass:[NSString class]] || [rule[@"fail"] isKindOfClass:[NSNumber class]]) {
            NSError *e = [NSError errorWithDomain:NSURLErrorDomain code:errorCode(rule[@"fail"])
                                         userInfo:@{NSURLErrorFailingURLErrorKey: request.URL ?: [NSURL URLWithString:@"about:blank"],
                                                    NSLocalizedDescriptionKey: @"Mocked by Ycode's Network inspector"}];
            [me finishRecordWithStatus:0 headers:nil body:nil total:0 error:e mock:ruleID];
            [me onClient:^{ [me.client URLProtocol:me didFailWithError:e]; }];
            return;
        }
        NSInteger status = [rule[@"status"] respondsToSelector:@selector(integerValue)] ? [rule[@"status"] integerValue] : 200;
        NSMutableDictionary *h = [headers(rule[@"headers"]) mutableCopy];
        NSData *body = nil;
        NSString *file = [rule[@"bodyFile"] isKindOfClass:[NSString class]] ? rule[@"bodyFile"] : nil;
        if (file.length) {
            NSString *path = [file hasPrefix:@"/"] ? file : [gDir stringByAppendingPathComponent:file];
            body = [NSData dataWithContentsOfFile:path];
            if (!h[@"Content-Type"]) h[@"Content-Type"] = contentTypeForFile(file);
        } else if ([rule[@"body"] isKindOfClass:[NSString class]]) {
            body = [rule[@"body"] dataUsingEncoding:NSUTF8StringEncoding];
            if (!h[@"Content-Type"]) h[@"Content-Type"] = @"text/plain; charset=utf-8";
        }
        if (!body) body = [NSData data];
        h[@"Content-Length"] = [NSString stringWithFormat:@"%lu", (unsigned long)body.length];
        NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:request.URL statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:h];
        [me finishRecordWithStatus:status headers:h body:body total:body.length error:nil mock:ruleID];
        [me onClient:^{
            [me.client URLProtocol:me didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
            if (body.length) [me.client URLProtocol:me didLoadData:body];
            [me.client URLProtocolDidFinishLoading:me];
        }];
    });
    self.mockBlock = answer;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), answer);
}

// MARK: Pass-through

- (void)taskReceivedResponse:(NSURLResponse *)response {
    if ([response isKindOfClass:[NSHTTPURLResponse class]]) self.response = (NSHTTPURLResponse *)response;
    if (self.redirected) return;
    [self onClient:^{ [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed]; }];
}

- (void)taskReceivedData:(NSData *)data {
    self.receivedTotal += data.length;
    if (self.recording && self.received.length < gBodyLimit) {
        NSUInteger room = gBodyLimit - self.received.length;
        [self.received appendData:data.length > room ? [data subdataWithRange:NSMakeRange(0, room)] : data];
    }
    if (self.redirected) return;
    [self onClient:^{ [self.client URLProtocol:self didLoadData:data]; }];
}

- (void)taskRedirectedTo:(NSURLRequest *)request response:(NSHTTPURLResponse *)response {
    // The redirect is the app's: its session follows it (or not) with a new protocol instance.
    NSMutableURLRequest *next = [request mutableCopy];
    [NSURLProtocol removePropertyForKey:kHandled inRequest:next];
    self.response = response;
    self.redirected = YES;
    [self onClient:^{ [self.client URLProtocol:self wasRedirectedToRequest:next redirectResponse:response]; }];
}

- (void)taskChallenged:(NSURLAuthenticationChallenge *)challenge handler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))handler {
    self.challengeHandler = handler;
    NSURLAuthenticationChallenge *c = [[NSURLAuthenticationChallenge alloc] initWithAuthenticationChallenge:challenge sender:self];
    [self onClient:^{ [self.client URLProtocol:self didReceiveAuthenticationChallenge:c]; }];
}

- (void)answerChallenge:(NSURLSessionAuthChallengeDisposition)d credential:(NSURLCredential *)credential {
    void (^h)(NSURLSessionAuthChallengeDisposition, NSURLCredential *) = self.challengeHandler;
    self.challengeHandler = nil;
    if (h) h(d, credential);
}
- (void)useCredential:(NSURLCredential *)credential forAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge {
    [self answerChallenge:NSURLSessionAuthChallengeUseCredential credential:credential];
}
- (void)continueWithoutCredentialForAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge {
    [self answerChallenge:NSURLSessionAuthChallengeUseCredential credential:nil];
}
- (void)cancelAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge {
    [self answerChallenge:NSURLSessionAuthChallengeCancelAuthenticationChallenge credential:nil];
}
- (void)performDefaultHandlingForAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge {
    [self answerChallenge:NSURLSessionAuthChallengePerformDefaultHandling credential:nil];
}
- (void)rejectProtectionSpaceAndContinueWithChallenge:(NSURLAuthenticationChallenge *)challenge {
    [self answerChallenge:NSURLSessionAuthChallengeRejectProtectionSpace credential:nil];
}

static double ms(NSDate *a, NSDate *b) { return a && b ? MAX(0, [b timeIntervalSinceDate:a] * 1000.0) : -1; }

- (void)taskMetrics:(NSURLSessionTaskMetrics *)metrics {
    NSURLSessionTaskTransactionMetrics *m = metrics.transactionMetrics.lastObject;
    if (!m) return;
    NSMutableDictionary *t = [@{@"blocked": @(ms(metrics.taskInterval.startDate, m.fetchStartDate)),
                                @"dns": @(ms(m.domainLookupStartDate, m.domainLookupEndDate)),
                                @"connect": @(ms(m.connectStartDate, m.connectEndDate)),
                                @"ssl": @(ms(m.secureConnectionStartDate, m.secureConnectionEndDate)),
                                @"send": @(ms(m.requestStartDate, m.requestEndDate)),
                                @"wait": @(ms(m.requestEndDate, m.responseStartDate)),
                                @"receive": @(ms(m.responseStartDate, m.responseEndDate)),
                                @"total": @(metrics.taskInterval.duration * 1000.0),
                                @"reused": @(m.reusedConnection),
                                @"sent": @(m.countOfRequestHeaderBytesSent + m.countOfRequestBodyBytesSent),
                                @"received": @(m.countOfResponseHeaderBytesReceived + m.countOfResponseBodyBytesReceived)} mutableCopy];
    if (m.networkProtocolName) t[@"protocol"] = m.networkProtocolName;
    if (m.remoteAddress) t[@"remote"] = [NSString stringWithFormat:@"%@:%@", m.remoteAddress, m.remotePort ?: @0];
    if (m.localPort) t[@"localPort"] = m.localPort;
    if (m.request.allHTTPHeaderFields) t[@"reqHeaders"] = m.request.allHTTPHeaderFields;
    self.timing = t;
}

- (void)taskCompleted:(NSError *)error {
    NSHTTPURLResponse *r = self.response;
    // A redirect ends here with the 3xx response (the client stops this
    // instance; the next request, if the app follows it, has its own record).
    BOOL redirected = self.redirected;
    [self finishRecordWithStatus:r.statusCode headers:r.allHeaderFields body:self.received total:self.receivedTotal
                           error:redirected ? nil : error mock:nil];
    if (redirected) return;
    [self onClient:^{
        if (error) [self.client URLProtocol:self didFailWithError:error];
        else [self.client URLProtocolDidFinishLoading:self];
    }];
}

- (void)finishRecordWithStatus:(NSInteger)status headers:(NSDictionary *)h body:(NSData *)body total:(NSUInteger)total
                         error:(NSError *)error mock:(NSString *)ruleID {
    if (!self.recording) return;
    double end = now();
    NSMutableDictionary *r = [@{@"e": @"end", @"id": self.recordID, @"t": @(end), @"status": @(status)} mutableCopy];
    r[@"resHeaders"] = headers(h);
    [r addEntriesFromDictionary:bodyFields(body, @"res", total)];
    NSMutableDictionary *timing = [(self.timing ?: @{}) mutableCopy];
    NSDictionary *sentHeaders = timing[@"reqHeaders"];
    [timing removeObjectForKey:@"reqHeaders"];
    if (sentHeaders) r[@"reqHeaders"] = sentHeaders;
    if (!timing[@"total"]) timing[@"total"] = @((end - self.started) * 1000.0);
    r[@"timing"] = timing;
    NSString *type = self.response.MIMEType ?: ([h[@"Content-Type"] isKindOfClass:[NSString class]] ? h[@"Content-Type"] : nil);
    if (type) r[@"mime"] = type;
    if (error) r[@"error"] = @{@"domain": error.domain ?: @"", @"code": @(error.code), @"message": error.localizedDescription ?: @""};
    if (ruleID) r[@"mock"] = ruleID;
    writeRecord(r);
}

@end

// MARK: - Session configurations

static NSURLSessionConfiguration *withProtocol(NSURLSessionConfiguration *c) {
    NSMutableArray *classes = [NSMutableArray arrayWithObject:[YcodeNetProtocol class]];
    for (Class k in c.protocolClasses ?: @[]) if (k != [YcodeNetProtocol class]) [classes addObject:k];
    c.protocolClasses = classes;
    return c;
}

static NSURLSessionConfiguration *ycodeDefaultConfiguration(id self, SEL _cmd) {
    return withProtocol(((NSURLSessionConfiguration * (*)(id, SEL))gDefaultConfiguration)(self, _cmd));
}

static NSURLSessionConfiguration *ycodeEphemeralConfiguration(id self, SEL _cmd) {
    return withProtocol(((NSURLSessionConfiguration * (*)(id, SEL))gEphemeralConfiguration)(self, _cmd));
}

// MARK: - Sockets (connection-level metadata)

#define NET_SLOTS 4096
typedef struct {
    _Atomic int live;
    double start;
    _Atomic unsigned long long sent, received;
    unsigned int seq;
    int localPort;
    char remote[64];
} Slot;
static Slot gSlots[NET_SLOTS];
static BOOL gConnections;

static void formatAddress(const struct sockaddr *sa, char *out, size_t size) {
    char host[INET6_ADDRSTRLEN] = "";
    int port = 0;
    if (sa->sa_family == AF_INET) {
        const struct sockaddr_in *a = (const struct sockaddr_in *)sa;
        inet_ntop(AF_INET, &a->sin_addr, host, sizeof host);
        port = ntohs(a->sin_port);
        snprintf(out, size, "%s:%d", host, port);
    } else {
        const struct sockaddr_in6 *a = (const struct sockaddr_in6 *)sa;
        inet_ntop(AF_INET6, &a->sin6_addr, host, sizeof host);
        port = ntohs(a->sin6_port);
        snprintf(out, size, "[%s]:%d", host, port);
    }
}

static void appendEscaped(char *buf, size_t size, size_t *at, const char *s) {
    for (; *s && *at + 7 < size; s++) {
        unsigned char c = (unsigned char)*s;
        if (c == '"' || c == '\\') { buf[(*at)++] = '\\'; buf[(*at)++] = (char)c; }
        else if (c < 0x20) *at += (size_t)snprintf(buf + *at, size - *at, "\\u%04x", c);
        else buf[(*at)++] = (char)c;
    }
    buf[*at] = 0;
}

/// One socket record, written without Objective-C (it may run in any context).
static void socketRecord(int fd, const char *event) {
    Slot *s = &gSlots[fd];
    char line[640];
    size_t at = (size_t)snprintf(line, sizeof line, "{\"e\":\"%s\",\"id\":\"%d-s%u\",\"kind\":\"socket\",\"pid\":%d,\"app\":\"", event, gPid, s->seq, gPid);
    appendEscaped(line, sizeof line, &at, gAppC);
    at += (size_t)snprintf(line + at, sizeof line - at, "\",\"remote\":\"");
    appendEscaped(line, sizeof line, &at, s->remote);
    at += (size_t)snprintf(line + at, sizeof line - at, "\",\"localPort\":%d,\"start\":%.6f,\"t\":%.6f,\"sent\":%llu,\"received\":%llu}\n",
                           s->localPort, s->start, now(), atomic_load(&s->sent), atomic_load(&s->received));
    if (at < sizeof line) writeLine(line, at);
}

static void track(int fd, const struct sockaddr *to) {
    if (!gConnections || fd < 0 || fd >= NET_SLOTS || !to || (to->sa_family != AF_INET && to->sa_family != AF_INET6)) return;
    if (gFd < 0 || paused()) return;
    Slot *s = &gSlots[fd];
    s->start = now();
    atomic_store(&s->sent, 0);
    atomic_store(&s->received, 0);
    s->seq = atomic_fetch_add(&gSeq, 1) + 1;
    formatAddress(to, s->remote, sizeof s->remote);
    struct sockaddr_storage local;
    socklen_t len = sizeof local;
    s->localPort = 0;
    if (getsockname(fd, (struct sockaddr *)&local, &len) == 0)
        s->localPort = local.ss_family == AF_INET ? ntohs(((struct sockaddr_in *)&local)->sin_port) : ntohs(((struct sockaddr_in6 *)&local)->sin6_port);
    atomic_store(&s->live, 1);
    socketRecord(fd, "open");
}

static inline void count(int fd, ssize_t n, BOOL out) {
    if (n <= 0 || fd < 0 || fd >= NET_SLOTS || !atomic_load_explicit(&gSlots[fd].live, memory_order_relaxed)) return;
    atomic_fetch_add_explicit(out ? &gSlots[fd].sent : &gSlots[fd].received, (unsigned long long)n, memory_order_relaxed);
}

static int ycode_connect(int fd, const struct sockaddr *to, socklen_t len) {
    int r = connect(fd, to, len);
    if (r == 0 || errno == EINPROGRESS) { int saved = errno; track(fd, to); errno = saved; }
    return r;
}

static int ycode_connectx(int fd, const sa_endpoints_t *ep, sae_associd_t aid, unsigned int flags, const struct iovec *iov, unsigned int iovcnt,
                          size_t *len, sae_connid_t *cid) {
    int r = connectx(fd, ep, aid, flags, iov, iovcnt, len, cid);
    if (r == 0 || errno == EINPROGRESS) {
        int saved = errno;
        if (ep) track(fd, ep->sae_dstaddr);
        if (len && *len > 0) count(fd, (ssize_t)*len, YES);
        errno = saved;
    }
    return r;
}

static int ycode_close(int fd) {
    if (fd >= 0 && fd < NET_SLOTS && atomic_exchange(&gSlots[fd].live, 0)) {
        int saved = errno;
        socketRecord(fd, "conn");
        errno = saved;
    }
    return close(fd);
}

static ssize_t ycode_read(int fd, void *b, size_t n) { ssize_t r = read(fd, b, n); count(fd, r, NO); return r; }
static ssize_t ycode_write(int fd, const void *b, size_t n) { ssize_t r = write(fd, b, n); count(fd, r, YES); return r; }
static ssize_t ycode_readv(int fd, const struct iovec *v, int c) { ssize_t r = readv(fd, v, c); count(fd, r, NO); return r; }
static ssize_t ycode_writev(int fd, const struct iovec *v, int c) { ssize_t r = writev(fd, v, c); count(fd, r, YES); return r; }
static ssize_t ycode_send(int fd, const void *b, size_t n, int f) { ssize_t r = send(fd, b, n, f); count(fd, r, YES); return r; }
static ssize_t ycode_recv(int fd, void *b, size_t n, int f) { ssize_t r = recv(fd, b, n, f); count(fd, r, NO); return r; }
static ssize_t ycode_sendto(int fd, const void *b, size_t n, int f, const struct sockaddr *a, socklen_t l) {
    ssize_t r = sendto(fd, b, n, f, a, l); count(fd, r, YES); return r;
}
static ssize_t ycode_recvfrom(int fd, void *b, size_t n, int f, struct sockaddr *a, socklen_t *l) {
    ssize_t r = recvfrom(fd, b, n, f, a, l); count(fd, r, NO); return r;
}
static ssize_t ycode_sendmsg(int fd, const struct msghdr *m, int f) { ssize_t r = sendmsg(fd, m, f); count(fd, r, YES); return r; }
static ssize_t ycode_recvmsg(int fd, struct msghdr *m, int f) { ssize_t r = recvmsg(fd, m, f); count(fd, r, NO); return r; }

#define YCODE_INTERPOSE(replacement, original) \
    __attribute__((used)) static struct { const void *r; const void *o; } _interpose_##original \
    __attribute__((section("__DATA,__interpose"))) = {(const void *)(unsigned long)&replacement, (const void *)(unsigned long)&original};

YCODE_INTERPOSE(ycode_connect, connect)
YCODE_INTERPOSE(ycode_connectx, connectx)
YCODE_INTERPOSE(ycode_close, close)
YCODE_INTERPOSE(ycode_read, read)
YCODE_INTERPOSE(ycode_write, write)
YCODE_INTERPOSE(ycode_readv, readv)
YCODE_INTERPOSE(ycode_writev, writev)
YCODE_INTERPOSE(ycode_send, send)
YCODE_INTERPOSE(ycode_recv, recv)
YCODE_INTERPOSE(ycode_sendto, sendto)
YCODE_INTERPOSE(ycode_recvfrom, recvfrom)
YCODE_INTERPOSE(ycode_sendmsg, sendmsg)
YCODE_INTERPOSE(ycode_recvmsg, recvmsg)

// MARK: - Start

__attribute__((constructor)) static void netInspectStart(void) {
    @autoreleasepool {
        const char *dir = getenv("YCODE_NET_DIR");
        if (!dir || !*dir) return;
        gDir = [NSString stringWithUTF8String:dir];
        gPid = getpid();
        gApp = [[NSBundle mainBundle] bundleIdentifier] ?: [[NSProcessInfo processInfo] processName] ?: @"";
        strlcpy(gAppC, gApp.UTF8String ?: "", sizeof gAppC);
        snprintf(gPausedPath, sizeof gPausedPath, "%s/paused", dir);
        const char *limit = getenv("YCODE_NET_BODY_LIMIT");
        if (limit && atol(limit) >= 0) gBodyLimit = (NSUInteger)atol(limit);
        const char *connections = getenv("YCODE_NET_CONNECTIONS");
        gConnections = !(connections && strcmp(connections, "0") == 0);
        mkdir(dir, 0755);
        gFd = open([gDir stringByAppendingPathComponent:@"capture.jsonl"].fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
        if (gFd < 0) say([NSString stringWithFormat:@"cannot open the capture file in %s (errno %d); mocks still apply", dir, errno]);
        // The descriptor must not be counted as a socket, and must survive the app's own close-all loops poorly: keep it high.
        if (gFd >= 0 && gFd < 1000) {
            int high = fcntl(gFd, F_DUPFD_CLOEXEC, 1000);
            if (high >= 0) { close(gFd); gFd = high; }
        }
        Class meta = object_getClass([NSURLSessionConfiguration class]);
        Method d = class_getClassMethod([NSURLSessionConfiguration class], @selector(defaultSessionConfiguration));
        Method e = class_getClassMethod([NSURLSessionConfiguration class], @selector(ephemeralSessionConfiguration));
        if (meta && d && e) {
            gDefaultConfiguration = method_setImplementation(d, (IMP)ycodeDefaultConfiguration);
            gEphemeralConfiguration = method_setImplementation(e, (IMP)ycodeEphemeralConfiguration);
        }
        [NSURLProtocol registerClass:[YcodeNetProtocol class]];
        say([NSString stringWithFormat:@"inspecting %@ (pid %d) into %s", gApp, gPid, dir]);
    }
}
