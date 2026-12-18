// 模拟异步表情服务。这里验证生命周期、回调和回退，实机菜单仍需单独验收。
#import "StickerLoader.h"
#include <cassert>
#include <stdexcept>

using namespace StickerMenu270604;
static unsigned calls;
static NSData *saved;

@implementation YMStickerSave
+ (void)saveFromSources:(NSArray<NSString *> *)sources cachedData:(NSData *)data {
    assert(NSThread.isMainThread && [sources isEqual:@[@"test"]]);
    calls++;
    saved = data;
}
@end

namespace {
struct Context {
    uintptr_t *table;
};
static uintptr_t table[14];
static Context context = {table};
static Object owner = std::make_shared<Context>(context);
static Object info = std::make_shared<int>(1);
static Callback queued;
static unsigned releases;
static bool shouldThrow;
static void start(void *, Callback &callback) {
    assert(NSThread.isMainThread);
    if (shouldThrow) throw std::runtime_error("test");
    queued = std::move(callback);
}
struct Request {
    uintptr_t reserved;
    decltype(&start) run;
};
static const Loader loader = {
    []() -> void * { return &context; },
    [](void *services, const uintptr_t *id) -> Object {
        assert(services == owner.get() && *id == 123);
        return owner;
    },
    123,
    [](void **ptr, void *service, const Object &selected) {
        assert(service == owner.get() && selected == info);
        *ptr = new Request{0, start};
    },
    start,
    [](void **ptr) {
        delete static_cast<Request *>(*ptr);
        releases++;
    },
    {},
};

static void waitFor(unsigned expected) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3];
    while (calls < expected && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    assert(calls == expected);
}

static void testImageData() {
    // 两帧纯色 GIF，延时分别为 80 和 170 毫秒。
    static NSData *animation = [[NSData alloc] initWithBase64EncodedString:
        @"R0lGODlhDAAYAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACAAAACwA"
         "AAAADAAYAAAIHgABCBxIsKDBgwgTKlzIsKHDhxAjSpxIsaLFiwwDAgAh+QQBEQABACwAAAAA"
         "DAAYAIEAAP8AAAAAAAAAAAAIHgABCBxIsKDBgwgTKlzIsKHDhxAjSpxIsaLFiwwDAgA7"
        options:0];
    static int converted;
    static int frames = 2;
    WxgfCodec codec = {
        [](const void *, int length, WxgfInfo *info) {
            assert(length == 40);
            *info = {12, 24, frames, {}};
            return 0;
        },
        [](const void *, int, void *output, int *size, WxgfOptions options) {
            assert(static_cast<uint32_t>(options.format) == (frames > 1 ? 3U : 0U));
            for (uint32_t field : options.reserved) assert(field == 0);
            converted++;
            if (frames == 1) {
                memcpy(output, "JPEG", 4);
                *size = 4;
                return 0;
            }
            if (converted == 1) {
                assert(*size == 4096);
                *size = 5000;
                return -206;
            }
            if (converted == 2) assert(*size == 5000);
            memcpy(output, animation.bytes, animation.length);
            *size = static_cast<int>(animation.length);
            return 0;
        }
    };
    auto source = std::make_shared<std::string>("wxgf");
    assert(!imageData(codec, source));
    source->resize(40);
    assert(!imageData({}, source));
    NSData *data = imageData(codec, source);
    assert([data isEqual:animation] && converted == 2);
    auto original = std::make_shared<std::string>(static_cast<const char *>(animation.bytes), animation.length);
    assert([imageData(codec, original) isEqual:animation] && converted == 2);
    frames = 3;
    assert(!imageData(codec, source)); // 转换结果少了一帧。
    frames = 1;
    assert(imageData(codec, source).length == 4);
    codec.convert = [](const void *, int, void *, int *size, WxgfOptions) {
        *size = YMStickerMaxBytes + 1;
        return -206;
    };
    assert(!imageData(codec, source));
    codec.inspect = [](const void *, int, WxgfInfo *info) {
        *info = {INT_MAX, INT_MAX, INT_MAX, {}};
        return 0;
    };
    assert(!imageData(codec, source));
}
}

int main() {
    @autoreleasepool {
        testImageData();
        auto get = +[](void *) -> Object { return owner; };
        table[0x68 / 8] = table[0x30 / 8] = reinterpret_cast<uintptr_t>(get);
        save(loader, info, @[@"test"]);
        assert(releases == 1 && queued && calls == 0);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
            Bytes result = std::make_shared<const std::string>("GIF\0x", 5);
            queued(result);
            queued(nullptr);
        });
        waitFor(1);
        assert(saved.length == 5 && !memcmp(saved.bytes, "GIF\0x", 5));
        save({}, info, @[@"test"]);
        waitFor(2);
        assert(!saved && releases == 1);
        save(loader, {}, @[@"test"]);
        waitFor(3);
        assert(!saved && releases == 1);
        shouldThrow = true;
        save(loader, info, @[@"test"]);
        waitFor(4);
        assert(!saved && releases == 2);
        puts("StickerLoaderTests passed");
    }
    return 0;
}
