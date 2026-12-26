#pragma once
#import "StickerSave.h"
#import "WeChatIntel.h"
#import <ImageIO/ImageIO.h>
#include <functional>
#include <algorithm>
#include <cstring>
#include <memory>
#include <string>

// 仅用于已核对过的 Intel 切片。和聊天视图一样向表情服务提交异步加载请求。
// 同步的文件接口会等待协程，不能在 GCD 队列或主线程直接调用。
namespace StickerMenu {
using Object = std::shared_ptr<void>;
using Bytes = std::shared_ptr<const std::string>;
using Callback = std::function<void(const Bytes &)>;
using Finish = void (^)(NSData *);
static_assert(sizeof(Object) == 16 && sizeof(std::string) == 24 && sizeof(Callback) == 48);

// 微信会把部分表情缓存为 WXGF。MultiMediaDyn v5 默认只导出首帧 JPEG。
struct WxgfInfo {
    int32_t width, height, frames, reserved[8];
};
enum class WxgfFormat : uint32_t { JPEG = 0, GIF = 3 };
struct WxgfOptions { WxgfFormat format; uint32_t reserved[7]; };
struct WxgfCodec {
    int (*inspect)(const void *, int, WxgfInfo *);
    int (*convert)(const void *, int, void *, int *, WxgfOptions);
};
static_assert(sizeof(WxgfInfo) == 44 && sizeof(WxgfOptions) == 32);

static inline NSData *imageData(WxgfCodec codec, const Bytes &bytes) {
    if (!bytes || bytes->empty() || bytes->size() > YMStickerMaxBytes) return nil;
    const void *input = bytes->data();
    const int length = static_cast<int>(bytes->size());
    if (length < 4 || std::memcmp(input, "wxgf", 4) != 0)
        return [NSData dataWithBytes:input length:length];
    if (length < 40 || !codec.inspect || !codec.convert) return nil;
    WxgfInfo info = {};
    if (codec.inspect(input, length, &info) || info.width <= 0 || info.height <= 0 ||
        info.width > 8192 || info.height > 8192 || info.frames <= 0 || info.frames > 1024) return nil;
    const int64_t pixels = int64_t(info.width) * info.height * info.frames;
    if (pixels > 128 * 1024 * 1024) return nil;
    const WxgfOptions options = {info.frames > 1 ? WxgfFormat::GIF : WxgfFormat::JPEG, {}};
    int capacity = static_cast<int>(std::clamp<int64_t>(pixels * 3, 4096, YMStickerMaxBytes));
    for (int attempt = 0; attempt < 2; ++attempt) {
        NSMutableData *output = [NSMutableData dataWithLength:capacity];
        int used = capacity;
        int status = codec.convert(input, length, output.mutableBytes, &used, options);
        if (used <= 0 || used > static_cast<int>(YMStickerMaxBytes)) return nil;
        if (status == 0 && used <= capacity) {
            output.length = used;
            if (info.frames > 1) {
                // 转换器也可能在只输出首帧时返回成功。先核对格式和帧数再交给保存面板。
                CGImageSourceRef gif = CGImageSourceCreateWithData((__bridge CFDataRef)output, NULL);
                if (!gif) return nil;
                const bool valid = CGImageSourceGetType(gif) &&
                    CFEqual(CGImageSourceGetType(gif), CFSTR("com.compuserve.gif")) &&
                    CGImageSourceGetCount(gif) == static_cast<size_t>(info.frames) &&
                    CGImageSourceGetStatus(gif) == kCGImageStatusComplete;
                CFRelease(gif);
                if (!valid) return nil;
            }
            NSLog(@"[StickerSave] converted WXGF frames=%d", info.frames);
            return output;
        }
        // -206 时解码器返回所需容量，最多按该长度重试一次。
        if (status != -206 || used <= capacity) return nil;
        capacity = used;
    }
    return nil;
}

struct Loader {
    void *(*root)();
    Object (*service)(void *, const uintptr_t *);
    uintptr_t descriptor;
    void (*create)(void **, void *, const Object &);
    void (*start)(void *, Callback &);
    void (*release)(void **);
    WxgfCodec codec;
};

static inline Loader loaderForImage(uintptr_t base, const WeChatIntel::Layout &layout) {
    if (!WeChatIntel::matches(base, {layout.account, layout.service, layout.stickerCreate,
                                    layout.stickerStart, layout.stickerCallback, layout.stickerRelease})) return {};
    WxgfCodec codec = {};
    if (WeChatIntel::matches(base, {layout.wxgf, layout.wxgfStubs})) {
        // 两版在这段连续的 x86_64 导入桩中使用相同的第 4 和第 9 个入口。
        const auto stubs = base + layout.wxgfStubs.va;
        codec.inspect = reinterpret_cast<decltype(codec.inspect)>(stubs + 0x12);
        codec.convert = reinterpret_cast<decltype(codec.convert)>(stubs + 0x30);
    }
    return {
        layout.account.at<decltype(Loader::root)>(base),
        layout.service.at<decltype(Loader::service)>(base),
        base + layout.stickerDescriptor,
        layout.stickerCreate.at<decltype(Loader::create)>(base),
        layout.stickerStart.at<decltype(Loader::start)>(base),
        layout.stickerRelease.at<decltype(Loader::release)>(base),
        codec,
    };
}

static inline Object stickerService(const Loader &api) {
    auto account = YMWeChatChild(api.root(), 0x68);
    auto services = YMWeChatChild(account.get(), 0x30);
    auto descriptor = api.descriptor;
    return services ? api.service(services.get(), &descriptor) : nullptr;
}

static inline bool submitBytes(const Loader &api, const Object &info, Callback receive) {
    if (!api.root || !info || !NSThread.isMainThread) return false;
    try {
        // 与聊天视图的初始化顺序一致，确保所有服务对象在提交前保持有效。
        auto service = stickerService(api);
        if (!service) return false;
        void *request = nullptr;
        api.create(&request, service.get(), info);
        if (!request) return false;
        std::unique_ptr<void *, decltype(api.release)> cleanup(&request, api.release);
        if (reinterpret_cast<decltype(api.start) *>(request)[1] != api.start) return false;
        api.start(request, receive);
        return true;
    } catch (...) {
        return false;
    }
}

static inline bool submit(const Loader &api, const Object &info, Finish finish) {
    return submitBytes(api, info, [finish, codec = api.codec](const Bytes &bytes) {
        @autoreleasepool {
            finish(imageData(codec, bytes));
        }
    });
}

static inline void save(const Loader &api, const Object &info, NSArray<NSString *> *sources) {
    // 回调可来自微信工作线程。超时回退和回调只允许其中一次打开面板。
    __block BOOL completed = NO;
    Finish finish = ^(NSData *data) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completed) return;
            completed = YES;
            [YMStickerSave saveFromSources:sources cachedData:data];
        });
    };
    if (!submit(api, info, finish)) {
        finish(nil);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (!completed) finish(nil);
    });
}
}
