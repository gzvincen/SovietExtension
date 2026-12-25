#import "VoiceSave.h"

#if defined(__x86_64__)
#import "WeChatImage.h"
#import <AppKit/AppKit.h>
#include <cstring>
#include <exception>
#include <functional>
#include <string>

namespace VoiceMenu {
using Object = std::shared_ptr<void>;
using Bytes = std::shared_ptr<const std::string>;
using Next = std::function<void(const Bytes &)>;
using Error = std::function<void(const std::exception_ptr &)>;
using Completed = std::function<void()>;
using Decode = std::string (*)(const void *, size_t);

// 微信异步语音读取接口。任务复制消息，订阅会在微信自己的调度器上取数据。
struct Observer;
struct Task {
    std::function<void(Observer &)> action;
    std::weak_ptr<void> scheduler;
    uint64_t flags;
};
struct Subscription {
    uint64_t token;
    Object state, lifetime;
};
struct Location {
    const char *function, *file;
    int line;
    const void *address;
};
static_assert(sizeof(std::string) == 24 && sizeof(Next) == 48 && sizeof(Location) == 32);
static_assert(sizeof(Task) == 0x50 && sizeof(Subscription) == 0x28 && sizeof(Bytes) == 16);

struct Codec {
    int (*opusRate)(const void *, int);
    Decode opus, silk;
};
struct Loader {
    void *(*root)();
    Object (*service)(void *, const uintptr_t *);
    uintptr_t descriptor;
    Task (*load)(void *, const void *);
    Subscription (*subscribe)(Task *, Next, Error, Completed, const Location *);
    Codec codec;
};
static Loader loader;
static uintptr_t cachedVoiceOffset;

bool prepare(uintptr_t base, const WeChatIntel::Layout &layout) {
    if (!WeChatIntel::matches(base, {layout.voiceOwner, layout.voiceModel, layout.voicePlayer,
                                    layout.voiceCached, layout.account, layout.service,
                                    layout.voiceLoad, layout.voiceTask, layout.voiceSubscribe,
                                    layout.voiceObserver, layout.voiceDecode, layout.opusRate,
                                    layout.opus, layout.silk})) return false;
    loader = {
        layout.account.at<decltype(Loader::root)>(base),
        layout.service.at<decltype(Loader::service)>(base),
        base + layout.voiceDescriptor,
        layout.voiceLoad.at<decltype(Loader::load)>(base),
        layout.voiceSubscribe.at<decltype(Loader::subscribe)>(base),
        {layout.opusRate.at<decltype(Codec::opusRate)>(base),
         layout.opus.at<Decode>(base),
         layout.silk.at<Decode>(base)},
    };
    cachedVoiceOffset = layout.cachedVoiceOffset;
    return true;
}

// 微信聊天播放器使用单声道 16 位小端 PCM。使用实际解码长度，不按气泡上的整秒数截断。
static NSData *wave(const Codec &codec, const Bytes &bytes) {
    if (!bytes || bytes->size() < 12 || bytes->size() > 2 * 1024 * 1024) return nil;
    const char *input = bytes->data();
    const size_t length = bytes->size();
    const bool silk = memcmp(input + 1, "#!SILK_V3", 9) == 0;
    const int rate = silk ? 16000 : codec.opusRate(input, static_cast<int>(length));
    if (rate != 8000 && rate != 12000 && rate != 16000 && rate != 24000 && rate != 48000) return nil;
    auto pcm = (silk ? codec.silk : codec.opus)(input, length);
    if (pcm.empty() || pcm.size() % 2 || pcm.size() > 2u * rate * 65) return nil;
    const uint32_t count = static_cast<uint32_t>(pcm.size());
    const uint32_t hz = static_cast<uint32_t>(rate);
    struct Header {
        char riff[4];
        uint32_t riffBytes;
        char wave[4], fmt[4];
        uint32_t fmtBytes;
        uint16_t format, channels;
        uint32_t rate, bytesPerSecond;
        uint16_t alignment, bits;
        char data[4];
        uint32_t dataBytes;
    };
    static_assert(sizeof(Header) == 44);
    const Header header = {{'R','I','F','F'}, 36 + count, {'W','A','V','E'}, {'f','m','t',' '},
                           16, 1, 1, hz, hz * 2, 2, 16, {'d','a','t','a'}, count};
    NSMutableData *result = [NSMutableData dataWithBytes:&header length:sizeof(header)];
    [result appendBytes:pcm.data() length:count];
    return result;
}

using Finish = void (^)(NSData *);

static void load(const Loader &api, const void *message, const Bytes &cached, Finish finish) {
    // 只在主线程仲裁首个结果、错误和超时。先接收再解码，避免完成通知抢在解码之前。
    struct Request {
        bool received = false;
        Subscription ticket = {};
    };
    auto request = std::make_shared<Request>();
    Codec codec = api.codec;
    void (^deliver)(Bytes) = ^(Bytes bytes) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (request->received) return;
            request->received = true;
            request->ticket = {};
            if (!bytes) {
                finish(nil);
                return;
            }
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                @autoreleasepool {
                    NSData *result = nil;
                    try {
                        result = wave(codec, bytes);
                    } catch (...) {
                        NSLog(@"[VoiceSave] decode failed");
                    }
                    dispatch_async(dispatch_get_main_queue(), ^{ finish(result); });
                }
            });
        });
    };
    Next receive = [deliver](const Bytes &bytes) { deliver(bytes); };
    if (cached && !cached->empty()) {
        receive(cached);
        return;
    }
    try {
        auto account = YMWeChatChild(api.root(), 0x68);
        auto services = YMWeChatChild(account.get(), 0x30);
        auto descriptor = api.descriptor;
        auto service = services ? api.service(services.get(), &descriptor) : nullptr;
        if (!service || !message) return receive({});
        auto task = api.load(service.get(), message);
        if (!task.action) return receive({});
        const Location location = {"exportVoice", "VoiceSave.mm", __LINE__, __builtin_return_address(0)};
        request->ticket = api.subscribe(&task, receive, [receive](const std::exception_ptr &) { receive({}); },
                                       [receive] { receive({}); }, &location);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (!request->received) receive({});
        });
    } catch (...) {
        receive({});
    }
}

static void showError(NSString *reason) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"无法导出语音";
    alert.informativeText = reason;
    [alert addButtonWithTitle:@"好"];
    [alert runModal];
}

static NSString *fileName() {
    NSDateFormatter *date = [NSDateFormatter new];
    date.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    date.dateFormat = @"yyyyMMdd-HHmmss";
    return [NSString stringWithFormat:@"语音-%@.wav", [date stringFromDate:NSDate.date]];
}

static void save(NSData *data) {
    NSSavePanel *panel = NSSavePanel.savePanel;
    panel.title = @"保存语音到本地";
    panel.allowedFileTypes = @[@"wav"];
    panel.canCreateDirectories = YES;
    panel.extensionHidden = NO;
    panel.nameFieldStringValue = fileName();
    [panel beginWithCompletionHandler:^(NSModalResponse result) {
        if (result != NSModalResponseOK || !panel.URL.isFileURL) return;
        NSError *error = nil;
        if (![data writeToURL:panel.URL options:NSDataWritingAtomic error:&error]) {
            showError(error.localizedDescription ?: @"请检查保存位置是否可写。");
        } else {
            NSLog(@"[VoiceSave] saved");
        }
    }];
}

// 让用户自行选择粘贴目标和确认发送。临时文件仅供本机粘贴，不写入聊天标识。
static BOOL copyFile(NSData *data, NSPasteboard *board, NSInteger expectedChange) {
    if (board.changeCount != expectedChange) return NO;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *folder = [fm.temporaryDirectory URLByAppendingPathComponent:
        [@"SovietVoice-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
    if (![fm createDirectoryAtURL:folder withIntermediateDirectories:NO
                       attributes:@{NSFilePosixPermissions:@0700} error:nil]) return NO;
    NSURL *file = [folder URLByAppendingPathComponent:fileName()];
    if ([data writeToURL:file options:NSDataWritingWithoutOverwriting error:nil] &&
        board.changeCount == expectedChange) {
        [board prepareForNewContentsWithOptions:NSPasteboardContentsCurrentHostOnly];
        if ([board writeObjects:@[file]]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3600LL * NSEC_PER_SEC),
                           dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                [fm removeItemAtURL:folder error:nil];
            });
            return YES;
        }
    }
    [fm removeItemAtURL:folder error:nil];
    return NO;
}

void exportVoice(const std::weak_ptr<void> &selected, Destination destination) {
    if (!NSThread.isMainThread) return;
    auto item = selected.lock();
    if (!item) {
        dispatch_async(dispatch_get_main_queue(), ^{ showError(@"这条消息已关闭，请重新打开后再试。"); });
        return;
    }
    // 菜单收到的是控制器 +0x10，消息位于模型 +0x120，缓存偏移由版本决定。
    auto model = static_cast<const uint8_t *>(item.get());
    auto &cached = *reinterpret_cast<const Bytes *>(model + cachedVoiceOffset);
    NSPasteboard *board = destination == Destination::Clipboard ? NSPasteboard.generalPasteboard : nil;
    NSInteger change = board.changeCount;
    load(loader, model + 0x120, cached, ^(NSData *data) {
        if (!data) {
            NSLog(@"[VoiceSave] no playable data");
            showError(@"微信未能加载或解码这条语音。请确认语音可播放后重试。");
        } else if (!board) {
            save(data);
        } else if (!copyFile(data, board, change)) {
            showError(@"剪贴板已更改或无法写入临时文件，请重新复制语音。");
        } else {
            NSLog(@"[VoiceSave] copied");
        }
    });
}
}
#endif
