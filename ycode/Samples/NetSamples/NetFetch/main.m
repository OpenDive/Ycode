// NetFetch: the Network inspector's sample app (docs/beta7/b7-netinspect.md).
// Original Ycode code.
//
// Every few seconds it fetches from a test server, through the kinds of
// traffic the inspector records:
//   GET  <base>/todos.json      the shared session (JSON)
//   POST <base>/echo            an ephemeral session with a JSON body
//   GET  <base>/logo.png        a default-configuration session (an image)
//   GET  <tls>/secure.json      HTTPS to a self-signed server; this app trusts
//                               it only when its certificate's SHA-256 is
//                               NETFETCH_PIN (nothing else on the device does)
//   GET  <base>/raw             a plain BSD socket (connection-level metadata)
// NETFETCH_BASE (default http://127.0.0.1:47941), NETFETCH_TLS (default
// https://127.0.0.1:47942), NETFETCH_INTERVAL seconds (default 5).
// Each result is one line on standard error and on the screen.
#import <CommonCrypto/CommonDigest.h>
#import <UIKit/UIKit.h>
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>

static NSString *env(const char *name, NSString *fallback) {
    const char *v = getenv(name);
    return v && *v ? [NSString stringWithUTF8String:v] : fallback;
}

@interface PinningDelegate : NSObject <NSURLSessionDelegate>
@end
@implementation PinningDelegate
- (void)URLSession:(NSURLSession *)session didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))completionHandler {
    SecTrustRef trust = challenge.protectionSpace.serverTrust;
    NSString *pin = env("NETFETCH_PIN", @"").lowercaseString;
    if (![challenge.protectionSpace.authenticationMethod isEqualToString:NSURLAuthenticationMethodServerTrust] || !trust || !pin.length) {
        completionHandler(NSURLSessionAuthChallengePerformDefaultHandling, nil);
        return;
    }
    CFArrayRef chain = SecTrustCopyCertificateChain(trust);
    SecCertificateRef leaf = chain && CFArrayGetCount(chain) > 0 ? (SecCertificateRef)CFArrayGetValueAtIndex(chain, 0) : NULL;
    NSData *der = leaf ? CFBridgingRelease(SecCertificateCopyData(leaf)) : nil;
    if (chain) CFRelease(chain);
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(der.bytes, (CC_LONG)der.length, digest);
    NSMutableString *hex = [NSMutableString string];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    if ([hex isEqualToString:pin]) completionHandler(NSURLSessionAuthChallengeUseCredential, [NSURLCredential credentialForTrust:trust]);
    else completionHandler(NSURLSessionAuthChallengeCancelAuthenticationChallenge, nil);
}
@end

@interface FetchController : UIViewController
@property(nonatomic, strong) UILabel *label;
@property(nonatomic, strong) UIImageView *image;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *lines;
@property(nonatomic) int round;
@end

@implementation FetchController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.lines = [NSMutableDictionary dictionary];
    UILabel *title = [UILabel new];
    title.text = @"NetFetch";
    title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleLargeTitle];
    self.label = [UILabel new];
    self.label.numberOfLines = 0;
    self.label.font = [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];
    self.image = [UIImageView new];
    self.image.contentMode = UIViewContentModeScaleAspectFit;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[title, self.image, self.label]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 16;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:20],
        [stack.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-20],
        [self.image.heightAnchor constraintEqualToConstant:96],
    ]];
    [self fetchAll];
    double interval = env("NETFETCH_INTERVAL", @"5").doubleValue;
    if (interval > 0) [NSTimer scheduledTimerWithTimeInterval:interval target:self selector:@selector(fetchAll) userInfo:nil repeats:YES];
}

- (void)show:(NSString *)key line:(NSString *)line {
    fprintf(stderr, "netfetch: round %d %s %s\n", self.round, key.UTF8String, line.UTF8String);
    // The same line in the app's Documents/netfetch.log, so a test on the
    // host can read what the app got (the device's data folder is the host's).
    static dispatch_once_t once;
    static FILE *results;
    dispatch_once(&once, ^{
        NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        if (docs) results = fopen([docs stringByAppendingPathComponent:@"netfetch.log"].fileSystemRepresentation, "a");
    });
    if (results) { fprintf(results, "round %d %s %s\n", self.round, key.UTF8String, line.UTF8String); fflush(results); }
    dispatch_async(dispatch_get_main_queue(), ^{
        self.lines[key] = line;
        NSMutableArray *all = [NSMutableArray array];
        for (NSString *k in [self.lines.allKeys sortedArrayUsingSelector:@selector(compare:)]) [all addObject:[NSString stringWithFormat:@"%@  %@", k, self.lines[k]]];
        self.label.text = [NSString stringWithFormat:@"round %d\n%@", self.round, [all componentsJoinedByString:@"\n"]];
    });
}

- (void)report:(NSString *)key data:(NSData *)data response:(NSURLResponse *)response error:(NSError *)error {
    NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 0;
    if (error) [self show:key line:[NSString stringWithFormat:@"error %@ %ld", error.domain, (long)error.code]];
    else [self show:key line:[NSString stringWithFormat:@"%ld, %lu bytes: %@", (long)status, (unsigned long)data.length,
                                                      [[[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0, MIN(data.length, 48u))]
                                                                             encoding:NSUTF8StringEncoding] ?: @"(binary)" stringByReplacingOccurrencesOfString:@"\n" withString:@" "]]];
}

- (void)fetchAll {
    self.round++;
    NSString *base = env("NETFETCH_BASE", @"http://127.0.0.1:47941"), *tls = env("NETFETCH_TLS", @"https://127.0.0.1:47942");
    [[NSURLSession.sharedSession dataTaskWithURL:[NSURL URLWithString:[base stringByAppendingString:@"/todos.json"]]
                               completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) { [self report:@"1 todos" data:d response:r error:e]; }] resume];

    static NSURLSession *ephemeral, *plain, *pinned;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        ephemeral = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
        plain = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.defaultSessionConfiguration];
        pinned = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration delegate:[PinningDelegate new] delegateQueue:nil];
    });
    NSMutableURLRequest *post = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[base stringByAppendingString:@"/echo"]]];
    post.HTTPMethod = @"POST";
    [post setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    post.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"round": @(self.round), @"device": UIDevice.currentDevice.name} options:0 error:nil];
    [[ephemeral dataTaskWithRequest:post completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) { [self report:@"2 echo" data:d response:r error:e]; }] resume];

    [[plain dataTaskWithURL:[NSURL URLWithString:[base stringByAppendingString:@"/logo.png"]]
          completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
              [self report:@"3 logo" data:d response:r error:e];
              UIImage *i = d ? [UIImage imageWithData:d] : nil;
              dispatch_async(dispatch_get_main_queue(), ^{ self.image.image = i; });
          }] resume];

    [[pinned dataTaskWithURL:[NSURL URLWithString:[tls stringByAppendingString:@"/secure.json"]]
           completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) { [self report:@"4 secure" data:d response:r error:e]; }] resume];

    NSURL *u = [NSURL URLWithString:base];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [self rawGet:u.host port:u.port.intValue]; });
}

/// A GET over a plain socket: traffic outside URLSession.
- (void)rawGet:(NSString *)host port:(int)port {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in a = {.sin_len = sizeof a, .sin_family = AF_INET, .sin_port = htons((uint16_t)port)};
    inet_pton(AF_INET, host.UTF8String, &a.sin_addr);
    if (fd < 0 || connect(fd, (struct sockaddr *)&a, sizeof a) != 0) { [self show:@"5 raw" line:@"connect failed"]; if (fd >= 0) close(fd); return; }
    const char *req = "GET /raw HTTP/1.0\r\nHost: netfetch\r\n\r\n";
    write(fd, req, strlen(req));
    char buf[4096];
    ssize_t n, total = 0;
    while ((n = read(fd, buf, sizeof buf)) > 0) total += n;
    close(fd);
    [self show:@"5 raw" line:[NSString stringWithFormat:@"%zd bytes over a socket", total]];
}
@end

// The UIScene life cycle (UIKit asks apps for it): the window comes with the scene.
@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(nonatomic, strong) UIWindow *window;
@end
@implementation SceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    if (![scene isKindOfClass:[UIWindowScene class]]) return;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [FetchController new];
    [self.window makeKeyAndVisible];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    return YES;
}
- (UISceneConfiguration *)application:(UIApplication *)application configurationForConnectingSceneSession:(UISceneSession *)session
                              options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *c = [[UISceneConfiguration alloc] initWithName:@"Default" sessionRole:session.role];
    c.delegateClass = [SceneDelegate class];
    return c;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
