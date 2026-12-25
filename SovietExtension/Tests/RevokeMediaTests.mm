// 独立测试进程直接编译适配层，用内存对象替代微信。测试不会加载微信或发出消息。
#import "RevokeMedia.mm"
#include <cassert>
#include <stdexcept>

#if defined(__x86_64__)
static NSString *account = @"wxid_test_me";
NSString *YMVerifiedWeChatAccount(void) { return account; }
NSString *YMWeChatGroupName(NSString *session) { return nil; }

namespace {
struct Payload {
    uint64_t identifier;
    uint32_t type;
    uint32_t subtype;
};
struct ForwardObject {
    uint8_t prefix[0x90];
    std::string recipient;
    uint8_t padding[0x40];
    Payload payload;
};
static_assert(offsetof(ForwardObject, recipient) == 0x90);
static_assert(offsetof(ForwardObject, payload) == 0xE8);

unsigned snapshots, released, submitted;
bool changeAccount, failCopy, presetRecipient;
uint32_t expectedType, expectedSubtype;
const MediaAPI fake = {
    []() -> Message {
        auto m = std::make_shared<ForwardObject>();
        if (presetRecipient) m->recipient = "wxid_someone_else";
        return m;
    },
    [](Snapshot *out, const void *source) {
        snapshots++;
        static_assert(sizeof(Snapshot) >= 0x330 && alignof(Snapshot) >= 16);
        out->bytes[0x32F] = 0x5A;
        memcpy(out->bytes, source, sizeof(Payload));
    },
    [](void *destination, const Snapshot *copy) {
        assert(copy->bytes[0x32F] == 0x5A);
        if (failCopy) throw std::runtime_error("copy");
        memcpy(destination, copy->bytes, sizeof(Payload));
    },
    [](Snapshot *) { released++; },
    [](void *, const Batch &entries) {
        assert(entries.size() == 1);
        auto m = std::static_pointer_cast<ForwardObject>(entries.front());
        assert(m->recipient == "wxid_test_me");
        assert(m->payload.identifier == 123 && m->payload.type == expectedType);
        assert(m->payload.subtype == expectedSubtype);
        if (changeAccount) account = @"wxid_other";
        Task task{};
        task.action = [](Observer &observer) { observer.completed(); };
        return task;
    },
    [](Task *task, const Observer *observer) {
        assert(observer->error && observer->completed);
        submitted++;
        Observer callbacks = *observer;
        task->action(callbacks);
        return Subscription{};
    },
};
} // namespace

int main() {
    @autoreleasepool {
        [YMRevokeForward setEnabled:YES];
        unsigned expectedCount = 0;
        auto verify = [&](uint32_t type, uint32_t subtype) {
            expectedType = type;
            expectedSubtype = subtype;
            Payload wrap{123, type, subtype};
            auto send = prepare(fake, &wrap, type);
            wrap = {}; // 原始查询结果已经失效。
            assert(send && released == snapshots);
            assert(send() && !send());
            expectedCount++;
        };
        for (uint32_t type : {3, 34, 42, 43, 47, 48, 62, 66, 67}) verify(type, 0);
        for (uint32_t subtype : {1, 2, 3, 4, 5, 6, 8, 19, 24, 33, 36, 40, 44, 50, 51, 53, 57,
                                 63, 68, 74, 82, 88, 92, 93, 96, 101, 105, 107, 111, 130, 131, 132, 135, 139}) {
            verify(49, subtype);
        }
        assert(submitted == expectedCount);
        for (uint32_t subtype : {84, 103, 2000, 2001, 2002}) {
            Payload action{123, 49, subtype};
            assert(!prepare(fake, &action, 49));
        }
        unsigned before = snapshots;
        for (uint32_t type : {0, 1, 37, 50, 51, 10000, 10002, 99999}) {
            Payload excluded{123, type, 0};
            assert(!prepare(fake, &excluded, type));
        }
        assert(snapshots == before);
        Payload wrap{123, 3, 0};
        expectedType = 3;
        expectedSubtype = 0;
        assert(!prepare(fake, &wrap, 1));
        assert(!prepare(fake, &wrap, 47));
        failCopy = true;
        assert(!prepare(fake, &wrap, 3));
        failCopy = false;
        presetRecipient = true;
        auto invalid = prepare(fake, &wrap, 3);
        assert(invalid && !invalid());
        presetRecipient = false;
        auto pending = prepare(fake, &wrap, 3);
        account = @"wxid_other";
        [YMRevokeForward setEnabled:YES];
        assert(pending && !pending());
        [YMRevokeForward setEnabled:NO];
        account = @"wxid_test_me";
        changeAccount = true;
        assert(!pending());
        account = @"wxid_test_me";
        auto disabled = prepare(fake, &wrap, 3);
        [YMRevokeForward setEnabled:NO];
        assert(disabled && !disabled() && !prepare(fake, &wrap, 3));
        assert(released == snapshots && submitted == expectedCount);
        puts("RevokeMediaTests passed");
    }
}
#endif
