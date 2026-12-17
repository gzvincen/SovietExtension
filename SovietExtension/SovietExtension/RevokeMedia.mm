#import "RevokeMedia.h"

#if defined(__x86_64__)
#import <mach/mach.h>
#include <cstddef>
#include <exception>
#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace {
// 仅适用 Intel 270604。消息快照和实际发件对象均由微信构造、复制和释放。
// 下面的 C++ 类型描述客户端的 libc++ ABI，不能将原始 MessageWrap 按字节复制。
using Message = std::shared_ptr<void>;
using Batch = std::vector<Message>;
struct alignas(16) Snapshot { unsigned char bytes[0x310]; };
struct Observer;
struct Task {
    std::function<void(Observer &)> action;
    std::weak_ptr<void> scheduler;
    uint64_t flags;
};
struct Observer {
    uint64_t reserved[2] = {};
    std::function<void()> next;
    std::function<void(const std::exception_ptr &)> error;
    std::function<void()> completed;
};
struct Subscription {
    uint64_t token;
    std::shared_ptr<void> state, lifetime;
};
static_assert(sizeof(Message) == 16 && sizeof(Batch) == 24 && sizeof(std::string) == 24);
static_assert(sizeof(Task) == 0x50 && sizeof(Observer) == 0xa0 && sizeof(Subscription) == 0x28);

struct MediaAPI {
    Message (*create)();
    void (*snapshot)(Snapshot *, const void *);
    void (*assign)(void *, const Snapshot *);
    void (*destroy)(Snapshot *);
    Task (*batch)(void *, const Batch &);
    Subscription (*subscribe)(Task *, const Observer *);
};

// 检查每个完整函数的编译结果，避免在同版本号的不同切片上误用对象布局。
// FNV-1a 只用于识别代码版本。账号和 dylib UUID 由 YMVerifiedWeChatAccount 校验。
static bool matches(uintptr_t address, size_t length, uint64_t expected) {
    uint8_t bytes[4096];
    vm_size_t copied = 0;
    if (length > sizeof(bytes) || vm_read_overwrite(mach_task_self(), address, length,
            reinterpret_cast<vm_address_t>(bytes), &copied) != KERN_SUCCESS || copied != length) return false;
    uint64_t hash = 14695981039346656037ULL;
    for (size_t i = 0; i < length; i++) hash = (hash ^ bytes[i]) * 1099511628211ULL;
    return hash == expected;
}

static const MediaAPI *apiForImage(uintptr_t base) {
    if (!base) return nullptr;
    static MediaAPI api = {};
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (!matches(base + 0x8D9460,  0x160, 0x5d0137d222806f7aULL) ||
            !matches(base + 0x4835980, 0xF90, 0xe5d462c07d026a7fULL) ||
            !matches(base + 0x48ABFE0, 0xBA0, 0xfaaf10e019f6febeULL) ||
            !matches(base + 0x48AD1B0, 0x010, 0xee488723618245e2ULL) ||
            !matches(base + 0x3D100D0, 0x2A0, 0x8a27fc8e59edcaedULL) ||
            !matches(base + 0x1843520, 0x230, 0x5323a62dc5cffc11ULL)) {
            NSLog(@"[RevokeForward] media unavailable: incompatible build");
            return;
        }
        api.create = reinterpret_cast<decltype(api.create)>(base + 0x8D9460);
        api.snapshot = reinterpret_cast<decltype(api.snapshot)>(base + 0x4835980);
        api.assign = reinterpret_cast<decltype(api.assign)>(base + 0x48ABFE0);
        api.destroy = reinterpret_cast<decltype(api.destroy)>(base + 0x48AD1B0);
        api.batch = reinterpret_cast<decltype(api.batch)>(base + 0x3D100D0);
        api.subscribe = reinterpret_cast<decltype(api.subscribe)>(base + 0x1843520);
    });
    return api.subscribe ? &api : nullptr;
}

static YMRevokeMediaSubmission prepare(const MediaAPI &api, const void *wrap, uint32_t type) {
    NSString *owner = YMVerifiedWeChatAccount();
    if (!owner.length || !wrap || !YMRevokeUsesNativeForward(type) || ![YMRevokeForward enabled]) return nil;
    try {
        // 与微信单条转发的构造顺序一致。这里完成所有对原消息的访问。
        Message message = api.create();
        if (!message) return nil;
        Snapshot copy;
        api.snapshot(&copy, wrap);
        std::unique_ptr<Snapshot, decltype(api.destroy)> cleanup(&copy, api.destroy);
        auto *object = static_cast<uint8_t *>(message.get());
        api.assign(object + 0xE8, &copy);
        uint32_t copiedType = 0;
        memcpy(&copiedType, object + 0xF0, sizeof(copiedType));
        if (copiedType != type) return nil;
        // 微信原生副本的子类型来自查询结果，不以 XML 中可编辑的标签选择发送方式。
        uint32_t subtype = 0;
        memcpy(&subtype, object + 0xF4, sizeof(subtype));
        // 转账、红包和访问申请只保留说明，不能作为普通卡片重新发起。
        if (type == 49 && (subtype == 84 || subtype == 103 || (subtype >= 2000 && subtype <= 2099))) return nil;

        auto batch = api.batch;
        auto subscribe = api.subscribe;
        return ^BOOL{
            @autoreleasepool {
                try {
                    NSString *current = YMVerifiedWeChatAccount();
                    if (![NSThread isMainThread] || ![current isEqualToString:owner] ||
                        ![YMRevokeForward enabled]) return NO;
                    // 转发对象的收件人字段独立于原始消息。唯一来源是当前登录账号。
                    auto *data = static_cast<uint8_t *>(message.get());
                    auto &recipient = *reinterpret_cast<std::string *>(data + 0x90);
                    const char *username = current.UTF8String;
                    if (!username || !*username || !recipient.empty()) return NO;
                    recipient.assign(username);
                    if (![current isEqualToString:[NSString stringWithUTF8String:recipient.c_str()]]) return NO;
                    // 此切片的批量转发入口只复制第三个参数中的对象，第二个寄存器未使用。
                    // 订阅后由微信调度到自己的消息队列，不能从主线程直接调用数据库服务。
                    Batch entries{message};
                    Task task = batch(nullptr, entries);
                    if (!task.action || ![current isEqualToString:YMVerifiedWeChatAccount()] ||
                        ![YMRevokeForward enabled]) return NO;
                    Observer observer;
                    observer.error = [type, subtype](const std::exception_ptr &) {
                        NSLog(@"[RevokeForward] media rejected type=%u subtype=%u", type, subtype);
                    };
                    observer.completed = [type, subtype] {
                        NSLog(@"[RevokeForward] media accepted type=%u subtype=%u", type, subtype);
                    };
                    auto subscription = subscribe(&task, &observer);
                    return YES;
                } catch (...) {
                    NSLog(@"[RevokeForward] media submission failed");
                    return NO;
                }
            }
        };
    } catch (...) {
        NSLog(@"[RevokeForward] media copy failed");
        return nil;
    }
}
} // namespace

YMRevokeMediaSubmission YMPrepareRevokeMedia270604(uintptr_t slide, uintptr_t wrap, uint32_t type) {
    if (!wrap || !YMVerifiedWeChatAccount().length) return nil;
    const MediaAPI *api = apiForImage(slide);
    if (!api) return nil;
    return prepare(*api, reinterpret_cast<const void *>(wrap), type);
}
#endif
