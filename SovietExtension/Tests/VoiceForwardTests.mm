// 独立模拟消息和窗口生命周期。测试中没有微信账号、收件人或实际发送接口。
#import "VoiceForward.h"
#include <cassert>
#include <thread>

using namespace VoiceMenu;

namespace {
struct Item {
    uintptr_t table;
    uint8_t padding[0x120 - sizeof(table)];
    uint64_t created;
    uint32_t type;
    uint8_t unused[0x1D1 - 12];
    uint8_t hidden, invalid, reserved;
    uint32_t state, padding2, delivery;
};
static_assert(offsetof(Item, created) == 0x120 && offsetof(Item, delivery) == 0x2FC);
static unsigned opened;
static bool blocked;
static int scene;
static uintptr_t table[0x1E8 / 8 + 1];

void show(void *model, Picker::Context context, bool mode) {
    assert(NSThread.isMainThread && !mode);
    assert(static_cast<Item *>(model)->type == 34 && *static_cast<int *>(context.get()) == 7);
    opened++;
}
}

int main() {
    @autoreleasepool {
        for (auto layout : {&WeChatIntel::build270604, &WeChatIntel::build270861})
            assert(!pickerForImage(0, *layout).show);
        table[0x1E8/8] = reinterpret_cast<uintptr_t>(&show);
        Picker api = {
            reinterpret_cast<uintptr_t>(table),
            [](void *) { return scene; },
            [](const void *) { return blocked; },
            [](void *host) -> void * { return *static_cast<int *>(host) ? host : nullptr; },
            show
        };
        auto host = std::make_shared<int>(7);
        auto item = std::make_shared<Item>();
        item->table = api.modelClass;
        item->created = 100;
        item->type = 34;
        assert(!forwardAction({}, item, host));
        assert(!forwardAction(api, {}, host));
        assert(!forwardAction(api, item, {}));
        auto open = forwardAction(api, item, host);
        assert(open && opened == 0);
        open();
        assert(opened == 1);

        std::thread background([&] {
            @autoreleasepool {
                assert(!forwardAction(api, item, host));
                open();
            }
        });
        background.join();
        item->table = 0;
        open();
        item->table = api.modelClass;
        for (auto type : {1, 3, 47, 49}) {
            item->type = type;
            assert(!forwardAction(api, item, host));
            open();
        }
        item->type = 34;
        item->created++;
        open();
        item->created--;
        blocked = true;
        open();
        blocked = false;
        scene = 3;
        open();
        scene = 0;
        item->hidden = 1;
        open();
        item->hidden = 0;
        item->invalid = 1;
        open();
        item->invalid = 0;
        for (auto state : {1, 2, 4}) {
            item->state = state;
            assert(!forwardAction(api, item, host));
            open();
        }
        item->state = 0;
        for (auto delivery : {3, 4}) {
            item->delivery = delivery;
            assert(!forwardAction(api, item, host));
            open();
        }
        item->delivery = 0;
        *host = 0;
        open();
        *host = 7;
        table[0x1E8/8] = 0;
        open();
        assert(opened == 1);
        table[0x1E8/8] = reinterpret_cast<uintptr_t>(&show);
        std::weak_ptr<Item> observed = item;
        item.reset();
        assert(observed.expired());
        open();
        assert(opened == 1);
        puts("VoiceForwardTests passed");
    }
}
