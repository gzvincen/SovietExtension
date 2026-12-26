// 模拟爱心页与原图服务，测试顺序、重复回调、失败重试、取消、跨账号和不覆盖旧文件。
#import <AppKit/AppKit.h>
#import "RevokeForward.h"
#include <cassert>

static NSString *account = @"example";
NSString *YMVerifiedWeChatAccount(void) { return account; }
static NSURL *destination;
static unsigned alerts;

@interface TestFolder : NSObject
@property(copy) NSString *title, *prompt, *message;
@property(strong) NSURL *directoryURL;
@property BOOL canChooseFiles, canChooseDirectories, canCreateDirectories, allowsMultipleSelection;
@end
@implementation TestFolder
+ (instancetype)openPanel { return [self new]; }
- (NSURL *)URL { return destination; }
- (void)beginWithCompletionHandler:(void (^)(NSModalResponse))handler {
    assert(!self.canChooseFiles && self.canChooseDirectories && !self.allowsMultipleSelection);
    handler(NSModalResponseOK);
}
@end

@interface TestResult : NSObject
@property(copy) NSString *messageText, *informativeText;
@end
@implementation TestResult
- (void)addButtonWithTitle:(NSString *)title {}
- (void)runModal { alerts++; }
@end

#define NSAlert TestResult
#define NSOpenPanel TestFolder
#import "StickerFavorites.mm"
#undef NSOpenPanel
#undef NSAlert

namespace {
struct Context { uintptr_t *table; };
static uintptr_t table[14];
static Context context = {table};
static Object owner = std::make_shared<Context>(context);
struct Wrap { uintptr_t reserved[2]; Object item; };
static Object firstWrap, secondWrap;
static struct { Page header; Object *values[3]; } page;
static Callback load;
static unsigned requests, releases;
static List items;
static void start(void *, Callback &result) { load = std::move(result); }
struct Request { const void *reserved; decltype(&start) run; };

static void waitFor(bool (^condition)()) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3];
    while (!condition() && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
    assert(condition());
}

static void setup() {
    table[0x68 / 8] = table[0x30 / 8] = reinterpret_cast<uintptr_t>(+[](void *) -> Object { return owner; });
    api.loader = {
        []() -> void * { return &context; },
        [](void *services, const uintptr_t *) -> Object { assert(services == owner.get()); return owner; },
        1,
        [](void **out, void *, const Object &item) {
            ++requests;
            assert(item == items.front() || item == items.back());
            *out = new Request{nullptr, start};
        },
        start, [](void **ptr) { delete static_cast<Request *>(*ptr); }, {}
    };
    api.dataTables = {1234, 5678, 9012, 3456};
    items = {std::make_shared<uintptr_t>(1234), std::make_shared<uintptr_t>(5678)};
    firstWrap = std::make_shared<Wrap>(Wrap{{}, items.front()});
    secondWrap = std::make_shared<Wrap>(Wrap{{}, items.back()});
    page = {{1, 3, 1, 3}, {nullptr, &firstWrap, &secondWrap}};
    api.service = []() -> void * { return &context; };
    api.key = []() -> const void * { return "example"; };
    api.page = [](Page **out, void *service, const void *key) {
        assert(service == &context && !strcmp((const char *)key, "example"));
        *out = &page.header;
    };
    api.release = [](Page **p) { assert(*p == &page.header); releases++; };
}

static NSURL *newParent() {
    NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
    assert([NSFileManager.defaultManager createDirectoryAtURL:url withIntermediateDirectories:NO attributes:nil error:nil]);
    return url;
}
static NSArray *contents(NSURL *url) {
    return [NSFileManager.defaultManager contentsOfDirectoryAtURL:url includingPropertiesForKeys:nil options:0 error:nil];
}
}

int main() {
    @autoreleasepool {
        setup();
        List result;
        assert(snapshot(result) && result == items);
        page.header.end = 4;
        assert(!snapshot(result) && result == items);
        page.header.end = 3;
        api.dataTables[1]++;
        assert(!snapshot(result) && result == items);
        api.dataTables[1]--;
        page.header.begin = 3;
        assert(snapshot(result) && result.empty());
        page.header.begin = 1;
        assert(releases == 4);
        destination = newParent();
        [YMStickerFavorites exportOrCancel];
        waitFor(^{ return requests == 1; });
        assert(releases == 5 && contents(destination).count == 1);
        assert([[YMStickerFavorites menuTitle] containsString:@"0/2"]);
        NSURL *folder = contents(destination).firstObject;
        NSData *gif = [[NSData alloc] initWithBase64EncodedString:
            @"R0lGODlhDAAYAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACAAAACwA"
             "AAAADAAYAAAIHgABCBxIsKDBgwgTKlzIsKHDhxAjSpxIsaLFiwwDAgAh+QQBEQABACwAAAAA"
             "DAAYAIEAAP8AAAAAAAAAAAAIHgABCBxIsKDBgwgTKlzIsKHDhxAjSpxIsaLFiwwDAgA7" options:0];
        auto data = std::make_shared<std::string>(static_cast<const char *>(gif.bytes), gif.length);
        Callback first = load;
        first(data);
        first({});
        waitFor(^{ return requests == 2; });
        assert([[YMStickerFavorites menuTitle] containsString:@"1/2"]);
        load({});
        waitFor(^{ return requests == 3; });
        first(data);
        load({});
        waitFor(^{ return alerts == 1; });
        assert(!activeExport && contents(folder).count == 2);
        assert([[NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:@"0001.gif"]] isEqual:gif]);
        assert([[NSString stringWithContentsOfURL:[folder URLByAppendingPathComponent:@"未保存的序号.txt"]
                                      encoding:NSUTF8StringEncoding error:nil] isEqual:@"0002"]);
        NSError *error = nil;
        assert(!writeImage(folder, 1, gif, &error) && error);
        assert([NSFileManager.defaultManager removeItemAtURL:destination error:nil]);

        destination = newParent();
        [YMStickerFavorites exportOrCancel];
        waitFor(^{ return requests == 4; });
        account = @"changed";
        load(data);
        waitFor(^{ return alerts == 2; });
        assert(!activeExport && contents(contents(destination).firstObject).count == 0);
        assert([NSFileManager.defaultManager removeItemAtURL:destination error:nil]);

        destination = newParent();
        [YMStickerFavorites exportOrCancel];
        [YMStickerFavorites exportOrCancel];
        waitFor(^{ return alerts == 3; });
        assert(!activeExport && requests == 5 && releases == 7 && !contents(contents(destination).firstObject).count);
        assert([NSFileManager.defaultManager removeItemAtURL:destination error:nil]);

        // 真实超时定时器提前触发，原请求晚到的回调不能替代重试的结果。
        destination = newParent();
        [YMStickerFavorites exportOrCancel];
        waitFor(^{ return requests == 6; });
        Callback late = load;
        NSTimer *timer = [activeExport valueForKey:@"timeout"];
        assert(timer.valid);
        [timer fire];
        waitFor(^{ return requests == 7; });
        late({});
        load(data);
        waitFor(^{ return requests == 8; });
        load(data);
        waitFor(^{ return alerts == 4; });
        assert(!activeExport && releases == 8 && [[YMStickerFavorites menuTitle] isEqual:@"导出收藏表情…"]);
        folder = contents(destination).firstObject;
        assert(contents(folder).count == 2);
        for (NSString *name in @[@"0001.gif", @"0002.gif"])
            assert([[NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:name]] isEqual:gif]);
        assert([NSFileManager.defaultManager removeItemAtURL:destination error:nil]);
        puts("StickerFavoritesTests passed");
    }
}
