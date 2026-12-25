#pragma once

#import "WeChatIntel.h"
#import <Foundation/Foundation.h>
#include <cstring>
#include <functional>
#include <memory>

namespace VoiceMenu {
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

static inline Picker pickerForImage(uintptr_t base, const WeChatIntel::Layout &layout) {
    if (!WeChatIntel::matches(base, {layout.messageMenu, layout.menuCallback, layout.scene, layout.restricted,
                                    layout.window, layout.showPicker, layout.picker, layout.selection,
                                    layout.forward})) return {};
    return {base + layout.voiceTable,
            layout.scene.at<decltype(Picker::scene)>(base),
            layout.restricted.at<decltype(Picker::restricted)>(base),
            layout.window.at<decltype(Picker::window)>(base),
            layout.showPicker.at<decltype(Picker::show)>(base)};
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
