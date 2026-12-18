#import "StickerSave.h"
#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>

// 消息中的资源地址来自对方。只允许微信使用的 CDN，重定向也执行相同检查。
static NSURL *YMStickerURL(NSString *source) {
    if (!source.length || source.length > 4096) return nil;
    NSURLComponents *parts = [NSURLComponents componentsWithString:source];
    NSString *host = parts.host.lowercaseString;
    if (!host.length || parts.port || parts.user || parts.password || parts.fragment ||
        !([parts.scheme.lowercaseString isEqual:@"https"] || [parts.scheme.lowercaseString isEqual:@"http"])) return nil;
    for (NSString *domain in @[@"qq.com", @"qpic.cn", @"qlogo.cn", @"gtimg.com", @"wechat.com", @"weixin.com"]) {
        if ([host isEqual:domain] || [host hasSuffix:[@"." stringByAppendingString:domain]]) {
            parts.scheme = @"https";
            NSURL *url = parts.URL;
            return [url.host.lowercaseString isEqual:host] ? url : nil;
        }
    }
    return nil;
}

// 只检查文件，不重编码。这样 GIF、APNG 和 WebP 都不会丢帧。
static NSString *YMStickerExtension(NSData *data) {
    if (!data.length || data.length > YMStickerMaxBytes) return nil;
    CGImageSourceRef image = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!image) return nil;
    NSString *type = (__bridge NSString *)CGImageSourceGetType(image);
    NSString *ext = nil;
    if (type && CGImageSourceGetStatus(image) == kCGImageStatusComplete && CGImageSourceGetCount(image)) {
        ext = @{@"com.compuserve.gif":@"gif", @"public.png":@"png", @"public.jpeg":@"jpg",
                @"org.webmproject.webp":@"webp", @"public.heic":@"heic", @"public.avif":@"avif",
                @"public.heif":@"heif", @"public.tiff":@"tiff", @"com.microsoft.bmp":@"bmp"}[type];
    }
    CFRelease(image);
    return ext;
}

static void YMStickerError(NSString *message) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"无法保存表情";
    alert.informativeText = message;
    [alert addButtonWithTitle:@"好"];
    [alert runModal];
}

static void YMStickerPresentPanel(NSData *data, NSString *ext) {
    NSSavePanel *panel = NSSavePanel.savePanel;
    panel.title = @"保存表情到本地";
    panel.canCreateDirectories = YES;
    panel.allowedFileTypes = @[ext];
    panel.extensionHidden = NO;
    NSDateFormatter *date = [NSDateFormatter new];
    date.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    date.dateFormat = @"yyyyMMdd-HHmmss";
    panel.nameFieldStringValue = [NSString stringWithFormat:@"表情-%@.%@", [date stringFromDate:NSDate.date], ext];
    [panel beginWithCompletionHandler:^(NSModalResponse result) {
        if (result != NSModalResponseOK || !panel.URL.isFileURL) return;
        NSError *error = nil;
        if (![data writeToURL:panel.URL options:NSDataWritingAtomic error:&error]) {
            YMStickerError(error.localizedDescription ?: @"请检查保存位置是否可写。");
        } else {
            NSLog(@"[StickerSave] saved");
        }
    }];
}

@interface YMStickerSave () <NSURLSessionDataDelegate>
@property(nonatomic, strong) NSURLSession *session;
@property(nonatomic, strong) NSEnumerator<NSURL *> *sources;
@property(nonatomic, strong) NSMutableData *data;
@end

@implementation YMStickerSave

+ (void)saveFromSources:(NSArray<NSString *> *)sources cachedData:(NSData *)data {
    NSString *ext = YMStickerExtension(data);
    if (ext) {
        NSLog(@"[StickerSave] cached format=%@", ext);
        YMStickerPresentPanel(data, ext);
        return;
    }
    if (data.length) NSLog(@"[StickerSave] unsupported cache format");
    NSMutableOrderedSet<NSURL *> *urls = [NSMutableOrderedSet orderedSet];
    for (NSString *source in sources) {
        NSURL *url = YMStickerURL(source);
        if (url) [urls addObject:url];
    }
    if (!urls.count) {
        NSLog(@"[StickerSave] no usable source");
        YMStickerError(@"这条表情没有可用的原图。请在聊天中等表情加载完成后再试。");
        return;
    }
    YMStickerSave *request = [YMStickerSave new];
    request.sources = urls.array.objectEnumerator;
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.HTTPShouldSetCookies = NO;
    config.HTTPCookieStorage = nil;
    config.URLCredentialStorage = nil;
    config.URLCache = nil;
    config.timeoutIntervalForRequest = 12;
    config.timeoutIntervalForResource = 25;
    request.session = [NSURLSession sessionWithConfiguration:config delegate:request
                                              delegateQueue:NSOperationQueue.mainQueue];
    [request startNext];
}

- (void)startNext {
    NSURL *next = self.sources.nextObject;
    if (!next) {
        [self.session finishTasksAndInvalidate];
        YMStickerError(@"微信尚未缓存可用的原图，备用下载也未成功。请等表情加载完成后再试。");
        return;
    }
    self.data = [NSMutableData data];
    [[self.session dataTaskWithURL:next] resume];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
        willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
        completionHandler:(void (^)(NSURLRequest *))completion {
    NSURL *url = YMStickerURL(request.URL.absoluteString);
    completion(url ? [NSURLRequest requestWithURL:url] : nil);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
        didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
    BOOL ok = [response isKindOfClass:NSHTTPURLResponse.class] && ((NSHTTPURLResponse *)response).statusCode == 200 &&
              response.expectedContentLength <= (int64_t)YMStickerMaxBytes;
    completion(ok ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)chunk {
    if (chunk.length > YMStickerMaxBytes - self.data.length) {
        [task cancel];
        return;
    }
    [self.data appendData:chunk];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    NSString *ext = error ? nil : YMStickerExtension(self.data);
    if (!ext) {
        NSLog(@"[StickerSave] download failed, status=%ld code=%ld",
              (long)[(NSHTTPURLResponse *)task.response statusCode], (long)error.code);
        [self startNext];
        return;
    }
    [session finishTasksAndInvalidate];
    NSLog(@"[StickerSave] received format=%@", ext);
    YMStickerPresentPanel(self.data, ext);
}
@end
