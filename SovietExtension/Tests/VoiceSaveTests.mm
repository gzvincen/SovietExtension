// 模拟微信回调，只使用独立剪贴板和合成采样，不依赖聊天记录。
#import "VoiceSave.mm"
#include <cassert>
#include <stdexcept>

#if defined(__x86_64__)
using namespace VoiceMenu;

namespace {
const Bytes silk = std::make_shared<const std::string>("\x02#!SILK_V3" "sample");
const Bytes opus = std::make_shared<const std::string>("opus-test-sample");
const std::string samples("\x01\0\xfe\xff", 4);
int message = 1;
unsigned submitted, finished;
NSData *saved;
Next pending;
Completed complete;
Error failed;
struct Root { uintptr_t *vtable; };
uintptr_t table[14];
Root root{table};
Object services = std::make_shared<Root>(root);
std::weak_ptr<void> subscription;

Object child(void *) { return services; }

Loader testLoader() {
    table[0x68/8] = table[0x30/8] = reinterpret_cast<uintptr_t>(&child);
    return {
        []() -> void * { return &root; },
        [](void *group, const uintptr_t *id) {
            assert(group == services.get() && *id == 123);
            return services;
        },
        123,
        [](void *service, const void *source) {
            assert(service == services.get() && source == &message);
            Task task{};
            task.action = [](Observer &) {};
            return task;
        },
        [](Task *task, Next next, Error error, Completed done, const Location *loc) {
            assert(NSThread.isMainThread && task->action && loc->file);
            submitted++;
            pending = std::move(next);
            complete = std::move(done);
            failed = std::move(error);
            auto state = std::make_shared<int>(42);
            subscription = state;
            return Subscription{123, state, {}};
        },
        {
            [](const void *p, int n) { return std::string((const char *)p, n) == *opus ? 24000 : 0; },
            [](const void *p, size_t n) {
                assert(std::string((const char *)p, n) == *opus);
                return samples;
            },
            [](const void *p, size_t n) {
                assert(std::string((const char *)p, n) == *silk);
                return samples;
            },
        }
    };
}

void checkWave(NSData *data, uint32_t rate) {
    assert(data.length == 44 + samples.size());
    const char *bytes = static_cast<const char *>(data.bytes);
    assert(!memcmp(bytes, "RIFF", 4) && !memcmp(bytes + 8, "WAVEfmt ", 8));
    assert(!memcmp(bytes + 36, "data", 4) && !memcmp(bytes + 44, samples.data(), samples.size()));
    auto field = [&](int offset) {
        uint32_t n;
        memcpy(&n, bytes + offset, 4);
        return n;
    };
    assert(field(4) + 8 == data.length && field(16) == 16 && field(20) == 0x10001);
    assert(field(24) == rate && field(28) == rate * 2 && field(32) == 0x100002);
    assert(field(40) == samples.size());
}

void waitFor(unsigned count, NSTimeInterval timeout = 3) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (finished < count && limit.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    assert(finished == count);
}

void testClipboard(NSData *data) {
    NSPasteboard *board = NSPasteboard.pasteboardWithUniqueName;
    NSInteger old = board.changeCount;
    [board clearContents];
    assert([board setString:@"test" forType:NSPasteboardTypeString]);
    assert(!copyFile(data, board, old));
    assert([[board stringForType:NSPasteboardTypeString] isEqual:@"test"]);
    assert(copyFile(data, board, board.changeCount));
    NSArray<NSURL *> *files = [board readObjectsForClasses:@[NSURL.class]
        options:@{NSPasteboardURLReadingFileURLsOnlyKey:@YES}];
    assert(files.count == 1 && [files.firstObject.pathExtension isEqual:@"wav"]);
    assert([[NSData dataWithContentsOfURL:files.firstObject] isEqual:data]);
    NSURL *folder = files.firstObject.URLByDeletingLastPathComponent;
    assert([folder.lastPathComponent hasPrefix:@"SovietVoice-"]);
    [board releaseGlobally];
    assert([NSFileManager.defaultManager removeItemAtURL:folder error:nil]);
}
}
#endif

int main() {
#if defined(__x86_64__)
    @autoreleasepool {
        auto api = testLoader();
        for (auto layout : {&WeChatIntel::build270604, &WeChatIntel::build270861})
            assert(!prepare(0, *layout));
        assert(!wave(api.codec, {}) && !wave(api.codec, std::make_shared<std::string>("short")));
        assert(!wave(api.codec, std::make_shared<std::string>(128, 'x')));
        assert(!wave(api.codec, std::make_shared<std::string>(2097153, 'x')));
        auto invalid = api.codec;
        invalid.silk = [](const void *, size_t) { return std::string(3, 0); };
        assert(!wave(invalid, silk));
        invalid.silk = [](const void *, size_t) { return std::string(16000 * 132, 0); };
        assert(!wave(invalid, silk));
        Finish finish = ^(NSData *data) {
            assert(NSThread.isMainThread);
            saved = data;
            finished++;
        };
        load(api, &message, silk, finish);
        waitFor(1);
        assert(!submitted);
        checkWave(saved, 16000);
        testClipboard(saved);

        load(api, &message, {}, finish);
        assert(submitted == 1 && !subscription.expired());
        Next next = pending;
        Completed done = complete;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
            next(opus);
            done();
            next(silk);
        });
        waitFor(2);
        checkWave(saved, 24000);
        assert(subscription.expired());

        load(api, &message, {}, finish);
        failed({});
        pending(opus);
        waitFor(3);
        assert(!saved && subscription.expired());

        api.load = [](void *, const void *) -> Task { throw std::runtime_error("test"); };
        load(api, &message, {}, finish);
        waitFor(4);
        assert(!saved && submitted == 2);

        load(testLoader(), &message, {}, finish);
        assert(submitted == 3 && !subscription.expired());
        waitFor(5, 16);
        assert(!saved && subscription.expired());
        pending(opus);
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        assert(!saved && finished == 5);
        puts("VoiceSaveTests passed");
    }
#endif
}
