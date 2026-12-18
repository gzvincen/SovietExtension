// 独立运行，用本地响应和临时目录代替网络与系统面板。
#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>
#include <assert.h>

static NSURL *target;
static BOOL cancelSave;
static NSUInteger panels, alerts, requests;
static NSData *animation;

@interface TestPanel : NSObject
@property(copy) NSString *title, *nameFieldStringValue;
@property(copy) NSArray *allowedFileTypes;
@property BOOL canCreateDirectories, extensionHidden;
@property(readonly) NSURL *URL;
@end
@implementation TestPanel
+ (instancetype)savePanel { return [self new]; }
- (NSURL *)URL { return target; }
- (void)beginWithCompletionHandler:(void (^)(NSModalResponse))completion {
    assert(NSThread.isMainThread);
    assert([self.nameFieldStringValue.pathExtension isEqual:@"gif"]);
    assert([self.allowedFileTypes isEqual:@[@"gif"]]);
    panels++;
    completion(cancelSave ? NSModalResponseCancel : NSModalResponseOK);
}
@end

@interface TestAlert : NSObject
@property(copy) NSString *messageText, *informativeText;
@end
@implementation TestAlert
- (void)addButtonWithTitle:(NSString *)title {}
- (void)runModal { alerts++; }
@end

#define NSSavePanel TestPanel
#define NSAlert TestAlert
#import "StickerSave.m"
#undef NSAlert
#undef NSSavePanel

@interface LocalResponse : NSURLProtocol
@end
@implementation LocalResponse
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)stopLoading {}
- (void)startLoading {
    requests++;
    NSURL *url = self.request.URL;
    BOOL error = [url.path isEqual:@"/error"];
    NSData *body = [url.path isEqual:@"/invalid"] ? [@"<html/>" dataUsingEncoding:NSUTF8StringEncoding] : animation;
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:error ? 403 : 200
        HTTPVersion:@"HTTP/1.1" headerFields:nil];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:body];
    [self.client URLProtocolDidFinishLoading:self];
}
@end

static NSData *makeImage(CFStringRef type, size_t count) {
    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data, type, count, NULL);
    assert(dest);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, 2, 2, 8, 0, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    for (size_t i = 0; i < count; ++i) {
        CGContextSetRGBFillColor(ctx, i % 2, 0, 0, 1);
        CGContextFillRect(ctx, CGRectMake(0, 0, 2, 2));
        CGImageRef frame = CGBitmapContextCreateImage(ctx);
        CGImageDestinationAddImage(dest, frame, NULL);
        CGImageRelease(frame);
    }
    assert(CGImageDestinationFinalize(dest));
    CGContextRelease(ctx);
    CGColorSpaceRelease(space);
    CFRelease(dest);
    return data;
}

static void checkDownload(NSArray<NSString *> *paths) {
    NSUInteger before = panels + alerts;
    YMStickerSave *request = [YMStickerSave new];
    NSMutableArray *sources = [NSMutableArray array];
    for (NSString *path in paths) [sources addObject:YMStickerURL([@"https://cdn.qq.com/" stringByAppendingString:path])];
    request.sources = sources.objectEnumerator;
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.protocolClasses = @[LocalResponse.class];
    request.session = [NSURLSession sessionWithConfiguration:config delegate:request delegateQueue:NSOperationQueue.mainQueue];
    [request startNext];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
    while (panels + alerts == before && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    assert(panels + alerts == before + 1);
}

int main(void) {
    @autoreleasepool {
        assert([YMStickerURL(@"http://cdn.qq.com/p?a=1&b=2").absoluteString isEqual:@"https://cdn.qq.com/p?a=1&b=2"]);
        assert(YMStickerURL(@"https://a.qpic.cn/img"));
        for (NSString *bad in @[@"file:///tmp/x", @"http://127.0.0.1", @"https://badqq.com/x",
                 @"https://cdn.qq.com.example.com", @"https://a.qq.com:8080/", @"https://u:p@a.qq.com/",
                 @"https://a.qq.com@evil.example/", @"https://a.qq.com/#x", @"data:,x", @""]) {
            assert(!YMStickerURL(bad));
        }
        YMStickerSave *delegate = [YMStickerSave new];
        NSURLRequest *redirect = [NSURLRequest requestWithURL:[NSURL URLWithString:@"https://example.com/"]];
        NSURLSession *session = NSURLSession.sharedSession;
        NSURLSessionDataTask *task = [session dataTaskWithRequest:redirect];
        NSHTTPURLResponse *large = [[NSHTTPURLResponse alloc] initWithURL:redirect.URL statusCode:200
            HTTPVersion:@"HTTP/1.1" headerFields:@{@"Content-Length":@"33554433"}];
        [delegate URLSession:session task:task willPerformHTTPRedirection:large newRequest:redirect
            completionHandler:^(NSURLRequest *url) { assert(!url); }];
        [delegate URLSession:session dataTask:task didReceiveResponse:large
            completionHandler:^(NSURLSessionResponseDisposition result) { assert(result == NSURLSessionResponseCancel); }];
        delegate.data = [NSMutableData dataWithLength:YMStickerMaxBytes];
        [delegate URLSession:session dataTask:task didReceiveData:[NSData dataWithBytes:"x" length:1]];
        assert(delegate.data.length == YMStickerMaxBytes);
        delegate.data = nil;

        animation = makeImage(CFSTR("com.compuserve.gif"), 2);
        assert([YMStickerExtension(animation) isEqual:@"gif"]);
        assert([YMStickerExtension(makeImage(CFSTR("public.png"), 1)) isEqual:@"png"]);
        assert([YMStickerExtension(makeImage(CFSTR("public.jpeg"), 1)) isEqual:@"jpg"]);
        NSData *webp = [[NSData alloc] initWithBase64EncodedString:
            @"UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA" options:0];
        assert([YMStickerExtension(webp) isEqual:@"webp"]);
        assert(!YMStickerExtension([NSData data]));
        assert(!YMStickerExtension([animation subdataWithRange:NSMakeRange(0, 8)]));
        assert(!YMStickerExtension([NSMutableData dataWithLength:YMStickerMaxBytes + 1]));

        target = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
        checkDownload(@[@"error", @"invalid", @"animated"]);
        assert(panels == 1 && !alerts && requests == 3);
        NSData *saved = [NSData dataWithContentsOfURL:target];
        assert([saved isEqualToData:animation]);
        CGImageSourceRef image = CGImageSourceCreateWithData((__bridge CFDataRef)saved, NULL);
        assert(image && CGImageSourceGetCount(image) == 2);
        CFRelease(image);
        assert([NSFileManager.defaultManager removeItemAtURL:target error:nil]);
        cancelSave = YES;
        checkDownload(@[@"animated"]);
        assert(panels == 2 && !alerts && ![NSFileManager.defaultManager fileExistsAtPath:target.path]);
        checkDownload(@[@"invalid"]);
        assert(panels == 2 && alerts == 1);
        [YMStickerSave saveFromSources:@[@"file:///not-an-image"] cachedData:nil];
        assert(panels == 2 && alerts == 2 && requests == 5);
        [YMStickerSave saveFromSources:@[] cachedData:animation];
        assert(panels == 3 && alerts == 2 && requests == 5);
        puts("StickerSaveTests passed");
    }
    return 0;
}
