#pragma once
#import <mach/mach.h>
#include <cstdint>
#include <memory>

// 只用于已核对过对象布局的 Intel 客户端。账号和服务容器由调用方持有到提交完成。
static inline std::shared_ptr<void> YMWeChatChild(void *object, size_t offset) {
    if (!object) return {};
    auto table = *reinterpret_cast<uintptr_t **>(object);
    using Getter = std::shared_ptr<void> (*)(void *);
    return reinterpret_cast<Getter>(table[offset / sizeof(uintptr_t)])(object);
}

// 对完整函数做 FNV-1a 版本匹配，避免在同版本号的不同切片上误用对象布局。
static inline bool YMWeChatCodeMatches(uintptr_t address, size_t length, uint64_t expected) {
    uint8_t bytes[4096];
    vm_size_t copied = 0;
    if (length > sizeof(bytes) || vm_read_overwrite(mach_task_self(), address, length,
            reinterpret_cast<vm_address_t>(bytes), &copied) != KERN_SUCCESS || copied != length) return false;
    uint64_t hash = 14695981039346656037ULL;
    for (size_t i = 0; i < length; i++) hash = (hash ^ bytes[i]) * 1099511628211ULL;
    return hash == expected;
}
