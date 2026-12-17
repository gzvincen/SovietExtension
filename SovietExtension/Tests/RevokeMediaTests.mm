// 独立测试进程直接编译适配层，用内存对象替代微信。测试不会加载微信或发出消息。
#import "RevokeMedia.mm"
#include <cassert>
#include <stdexcept>

#if defined(__x86_64__)
static NSString *account = @"wxid_test_me";
NSString *YMVerifiedWeChatAccount(void) { return account; }

namespace {
struct Payload {
    uint64_t identifier;
    uint32_t type;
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
uint32_t expectedType;
const MediaAPI fake = {
    []() -> Message {
        auto m = std::make_shared<ForwardObject>();
        if (presetRecipient) m->recipient = "wxid_someone_else";
        return m;
    },
    [](Snapshot *out, const void *source) {
        snapshots++;
        memcpy(out->bytes, source, sizeof(Payload));
    },
    [](void *destination, const Snapshot *copy) {
        if (failCopy) throw std::runtime_error("copy");
        memcpy(destination, copy->bytes, sizeof(Payload));
    },
    [](Snapshot *) { released++; },
    [](void *, const Batch &entries) {
        assert(entries.size() == 1);
        auto m = std::static_pointer_cast<ForwardObject>(entries.front());
        assert(m->recipient == "wxid_test_me");
        assert(m->payload.identifier == 123 && m->payload.type == expectedType);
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
        for (uint32_t type : {3U, 47U}) {
            expectedType = type;
            Payload wrap{123, type};
            auto send = prepare(fake, &wrap, type);
            wrap = {}; // 原始查询结果已经失效。
            assert(send && released == snapshots);
            assert(send() && !send());
        }
        assert(submitted == 2);
        Payload wrap{123, 3};
        expectedType = 3;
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
        assert(released == snapshots && submitted == 2);
        puts("RevokeMediaTests passed");
    }
}
#endif
