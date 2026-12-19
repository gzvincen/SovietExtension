#pragma once

#import "WeChatImage.h"
#import <Foundation/Foundation.h>
#include <cstring>
#include <functional>
#include <memory>

namespace VoiceMenu270604 {
// 只调用单条消息的联系人选择器。收件人、预览和发送都由微信处理。
// 与防撤回的自动转发通道独立，不能从这里构造发送任务。
struct Picker {
    using Context = std::shared_ptr<void>;
    uintptr_t modelClass;
    int (*scene)(void *);
    bool (*restricted)(const void *);
    void *(*window)(void *);
    void (*show)(void *, Context, bool);
};

static inline Picker pickerForImage(uintptr_t base) {
    if (!base ||
        !YMWeChatCodeMatches(base + 0x5CB1F0,  0x770, 0x2e26db1a65cade42ULL) ||
        !YMWeChatCodeMatches(base + 0x5E6560,  0x430, 0xc10807f63390c701ULL) ||
        !YMWeChatCodeMatches(base + 0x5BD890,  0x020, 0xf383fff34103149cULL) ||
        !YMWeChatCodeMatches(base + 0x48AF090, 0x140, 0xb98f7538066159cdULL) ||
        !YMWeChatCodeMatches(base + 0x59D830,  0x030, 0x78459272effe5f1aULL) ||
        !YMWeChatCodeMatches(base + 0x5CF250,  0xD80, 0xf214856bfc49cfa7ULL) ||
        !YMWeChatCodeMatches(base + 0x18410F0, 0x9E0, 0xab19fdcc7e7c23dfULL) ||
        !YMWeChatCodeMatches(base + 0x5E96C0,  0xCE0, 0xa19af9911cf2b246ULL) ||
        !YMWeChatCodeMatches(base + 0x1844AD0, 0xC10, 0x770857db9d41dcb7ULL)) return {};
    return {base + 0x7E90C00,
            reinterpret_cast<decltype(Picker::scene)>(base + 0x5BD890),
            reinterpret_cast<decltype(Picker::restricted)>(base + 0x48AF090),
            reinterpret_cast<decltype(Picker::window)>(base + 0x59D830),
            reinterpret_cast<decltype(Picker::show)>(base + 0x5CF250)};
}

static inline bool eligible(const Picker &api, void *model, const Picker::Context &context) {
    if (!NSThread.isMainThread || !api.show || !model || !context) return false;
    auto table = *static_cast<const uintptr_t *>(model);
    if (table != api.modelClass ||
        *reinterpret_cast<const uintptr_t *>(table + 0x1E8) != reinterpret_cast<uintptr_t>(api.show)) return false;
    const auto *message = static_cast<const uint8_t *>(model) + 0x120;
    uint32_t type, state, delivery;
    memcpy(&type, message + 8, 4);
    memcpy(&state, message + 0x1D4, 4);
    memcpy(&delivery, message + 0x1DC, 4);
    // 与单条消息菜单相同的场景和消息状态检查，只处理语音。
    return type == 34 && !message[0x1D1] && !message[0x1D2] &&
           state != 1 && state != 2 && state != 4 && delivery != 3 && delivery != 4 &&
           api.scene(model) != 3 && !api.restricted(message) && api.window(context.get());
}

static inline std::function<void()> forwardAction(Picker api, const std::weak_ptr<void> &selected,
                                                  const Picker::Context &context) {
    auto model = selected.lock();
    if (!eligible(api, model.get(), context)) return {};
    uint64_t created;
    memcpy(&created, static_cast<const uint8_t *>(model.get()) + 0x120, sizeof(created));
    // 和微信菜单一样，保留含 Qt 弱窗口引用的上下文。点击时重新核对消息和窗口。
    return [api, selected, context, created] {
        auto current = selected.lock();
        if (!eligible(api, current.get(), context) ||
            memcmp(&created, static_cast<const uint8_t *>(current.get()) + 0x120, sizeof(created))) return;
        auto host = context;
        api.show(current.get(), std::move(host), false);
    };
}
}
