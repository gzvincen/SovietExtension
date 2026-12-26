#pragma once

#include "WeChatImage.h"
#include <initializer_list>

// 由匹配版本和 UUID 的适配项指定。每个功能独立验证它依赖的指令，不能跨构建复用地址。
namespace WeChatIntel {
struct Code {
    uintptr_t va;
    size_t length;
    uint64_t fingerprint;

    template<typename T> T at(uintptr_t base) const {
        return reinterpret_cast<T>(base + va);
    }
};

inline bool matches(uintptr_t base, std::initializer_list<Code> entries) {
    if (!base) return false;
    for (const auto &entry : entries) {
        if (!entry.va || !entry.length ||
            !YMWeChatCodeMatches(base + entry.va, entry.length, entry.fingerprint)) return false;
    }
    return true;
}

struct Layout {
    // 微信服务与群名
    Code account;
    Code service;
    Code groupName;
    Code contact;
    Code displayName;
    Code unnamedRoom;
    Code unknownUser;
    Code disabledAccount;
    // 原消息副本和本人媒体转发
    Code create;
    Code snapshot;
    Code assign;
    Code destroy;
    Code batch;
    Code subscribe;
    // 聊天菜单和表情
    Code addAction;
    Code stickerMenu;
    Code stickerCreate;
    Code stickerStart;
    Code stickerCallback;
    Code stickerRelease;
    Code wxgf;
    Code wxgfStubs;
    // 语音菜单、异步加载及解码
    Code voiceMenu;
    Code voicePopulate;
    Code voiceOwner;
    Code voiceModel;
    Code voicePlayer;
    Code voiceCached;
    Code voiceLoad;
    Code voiceTask;
    Code voiceSubscribe;
    Code voiceObserver;
    Code voiceDecode;
    Code opusRate;
    Code opus;
    Code silk;
    // 单条语音转发窗口
    Code messageMenu;
    Code menuCallback;
    Code scene;
    Code restricted;
    Code window;
    Code showPicker;
    Code picker;
    Code selection;
    Code forward;
    // 数据地址、虚表和相对模型的字段偏移
    uintptr_t styleSlot;
    uintptr_t style;
    uintptr_t menuTable;
    uintptr_t stickerTable;
    uintptr_t stickerInfoTable;
    uintptr_t stickerDataTable;
    uintptr_t stickerDescriptor;
    uintptr_t stickerDataOffset;
    uintptr_t voiceTable;
    uintptr_t voiceOwnerTable;
    uintptr_t voiceDescriptor;
    uintptr_t cachedVoiceOffset;
};

inline constexpr Layout build270604 = {
    // 微信服务与群名
    .account = {0x42C4370, 0x10, 0x62fd98eee5121604ULL},
    .service = {0x41F9F10, 0x600, 0x525b55077a3824b7ULL},
    .groupName = {0x437A8D0, 0x260, 0x6076b5e465c73b8fULL},
    .contact = {0x4168790, 0x180, 0xbac841e82a28bcc2ULL},
    .displayName = {0x437A590, 0x340, 0x8e6f0c0828b1ba69ULL},
    .unnamedRoom = {0x497A520, 0x60, 0x4b104475d9447ff3ULL},
    .unknownUser = {0x4999420, 0x60, 0xe06958f116a5f679ULL},
    .disabledAccount = {0x4968460, 0x60, 0xc13bbc098cbf9c9fULL},
    // 原消息副本和本人媒体转发
    .create = {0x8D9460, 0x160, 0x5d0137d222806f7aULL},
    .snapshot = {0x4835980, 0xF90, 0xe5d462c07d026a7fULL},
    .assign = {0x48ABFE0, 0xBA0, 0xfaaf10e019f6febeULL},
    .destroy = {0x48AD1B0, 0x10, 0xee488723618245e2ULL},
    .batch = {0x3D100D0, 0x2A0, 0x8a27fc8e59edcaedULL},
    .subscribe = {0x1843520, 0x230, 0x5323a62dc5cffc11ULL},
    // 聊天菜单和表情
    .addAction = {0x1F52470, 0x1B0, 0x712fdabe75063dfcULL},
    .stickerMenu = {0x65BDD0, 0x570, 0xae0a87136c1ba221ULL},
    .stickerCreate = {0x3AD66D0, 0x140, 0xbbb4580f12431e0fULL},
    .stickerStart = {0x3B0D8A0, 0x400, 0xf87b6c3779dd1b99ULL},
    .stickerCallback = {0x3B0E000, 0xA50, 0xfd888a6d68096e42ULL},
    .stickerRelease = {0x26C40, 0x20, 0x26a9b3489332c803ULL},
    .wxgf = {0x4752C30, 0x1F0, 0x44356e96ee031374ULL},
    .wxgfStubs = {0x6E77E9E, 0x36, 0x29499f9533192dcdULL},
    // 语音菜单、异步加载及解码
    .voiceMenu = {0x716400, 0x10, 0x23e2ef430aab7803ULL},
    .voicePopulate = {0x716130, 0x2D0, 0x55b89efae7a042f2ULL},
    .voiceOwner = {0x5E0E30, 0xF0, 0xc56424571288a146ULL},
    .voiceModel = {0x714160, 0x1B0, 0x13102c41cb99eccbULL},
    .voicePlayer = {0x718E40, 0xD50, 0xaadde9081ee713b9ULL},
    .voiceCached = {0x719B90, 0x1A0, 0xf2d54b1199ddbd9aULL},
    .voiceLoad = {0x3D17F10, 0x120, 0xc7b79bb5d3eaed42ULL},
    .voiceTask = {0x3D686F0, 0x4E0, 0xec6775f5f8185988ULL},
    .voiceSubscribe = {0xE7800, 0x290, 0x11793c03f385d723ULL},
    .voiceObserver = {0xE8C40, 0x810, 0x4b5eaace0d829d94ULL},
    .voiceDecode = {0x3CF6600, 0x850, 0xb9954f5450723921ULL},
    .opusRate = {0x32241E0, 0x50, 0x1a33298b91f0d5f9ULL},
    .opus = {0x42DB140, 0x1E0, 0x1a8ffa7ef9d75f17ULL},
    .silk = {0x42DAD80, 0x1E0, 0x84cc0499c465aca8ULL},
    // 单条语音转发窗口
    .messageMenu = {0x5CB1F0, 0x770, 0x2e26db1a65cade42ULL},
    .menuCallback = {0x5E6560, 0x430, 0xc10807f63390c701ULL},
    .scene = {0x5BD890, 0x20, 0xf383fff34103149cULL},
    .restricted = {0x48AF090, 0x140, 0xb98f7538066159cdULL},
    .window = {0x59D830, 0x30, 0x78459272effe5f1aULL},
    .showPicker = {0x5CF250, 0xD80, 0xf214856bfc49cfa7ULL},
    .picker = {0x18410F0, 0x9E0, 0xab19fdcc7e7c23dfULL},
    .selection = {0x5E96C0, 0xCE0, 0xa19af9911cf2b246ULL},
    .forward = {0x1844AD0, 0xC10, 0x770857db9d41dcb7ULL},
    // 数据地址、虚表和相对模型的字段偏移
    .styleSlot = 0x7FC2FD8,
    .style = 0x8510930,
    .menuTable = 0x7FC80C0,
    .stickerTable = 0x7E814E8,
    .stickerInfoTable = 0x811CB70,
    .stickerDataTable = 0x81178C8,
    .stickerDescriptor = 0x7E6A858,
    .stickerDataOffset = 0x4E0,
    .voiceTable = 0x7E90C00,
    .voiceOwnerTable = 0x7E75C68,
    .voiceDescriptor = 0x7E56708,
    .cachedVoiceOffset = 0x588,
};

inline constexpr Layout build270861 = {
    // 微信服务与群名
    .account = {0x4AFD550, 0x10, 0x5dba3526570e3bddULL},
    .service = {0x4A1FB50, 0x600, 0x66a42881b2cb5467ULL},
    .groupName = {0x4BB8F50, 0x260, 0x09dd1ab63ffbbc7eULL},
    .contact = {0x498D8C0, 0x180, 0x274b726cdc0d0eeaULL},
    .displayName = {0x4BB8C10, 0x340, 0xec7b23851ab85822ULL},
    .unnamedRoom = {0x51F81D0, 0x60, 0xea5897bd2e935596ULL},
    .unknownUser = {0x5218B10, 0x60, 0x60313f7d271013ccULL},
    .disabledAccount = {0x51E5F90, 0x60, 0xb73caca52ea94b19ULL},
    // 原消息副本和本人媒体转发
    .create = {0xA19D80, 0x160, 0x19e0d8275361deaaULL},
    .snapshot = {0x50B0C00, 0xFA0, 0xcd10bd8275b39c37ULL},
    .assign = {0x5128630, 0xBB0, 0x2aeebe9a88519bd3ULL},
    .destroy = {0x5129820, 0x10, 0x4ec8ddb310705c12ULL},
    .batch = {0x450FAE0, 0x2A0, 0x547641f64684a77eULL},
    .subscribe = {0x1D4A8C0, 0x230, 0xa2cc2181f33822d5ULL},
    // 聊天菜单和表情
    .addAction = {0x24AFD50, 0x1B0, 0x2b89c297733f87ccULL},
    .stickerMenu = {0x705F10, 0x570, 0xee1d34b280777748ULL},
    .stickerCreate = {0x42D50A0, 0x140, 0xc0f4c6c9d856743cULL},
    .stickerStart = {0x430C270, 0x400, 0xfbd1981b0eadb1fcULL},
    .stickerCallback = {0x430C9D0, 0xA50, 0xc7159307f19dda76ULL},
    .stickerRelease = {0x26BF0, 0x20, 0x26a9b3489332c803ULL},
    .wxgf = {0x4FCA390, 0x1F0, 0x6386e9ce95b8d8f6ULL},
    .wxgfStubs = {0x78E7E42, 0x36, 0xb33a7fae9e88dc79ULL},
    // 语音菜单、异步加载及解码
    .voiceMenu = {0x7BF6A0, 0x10, 0x23e2ef430aab7803ULL},
    .voicePopulate = {0x7BF3D0, 0x2D0, 0xa830d45aab078cecULL},
    .voiceOwner = {0x68BB50, 0xF0, 0x2a34f083f64e8958ULL},
    .voiceModel = {0x7BD400, 0x1B0, 0xdf1d2f950e7dc25bULL},
    .voicePlayer = {0x7C20A0, 0xD50, 0x745b7e79f147dd7cULL},
    .voiceCached = {0x7C2DF0, 0x1A0, 0xee27ea8a930f2936ULL},
    .voiceLoad = {0x45175D0, 0x120, 0xa1d0db539793d828ULL},
    .voiceTask = {0x4561790, 0x4E0, 0x24477100f8f28914ULL},
    .voiceSubscribe = {0xE86B0, 0x290, 0xd48de1a844af2b57ULL},
    .voiceObserver = {0xE9AF0, 0x810, 0xebdcc3092a1d9bf0ULL},
    .voiceDecode = {0x44F6000, 0x850, 0xb0bfad8b48fbfe2aULL},
    .opusRate = {0x38BBDB0, 0x50, 0x57d2c4d54a4e99ecULL},
    .opus = {0x4B14880, 0x1E0, 0xc1acc01eef299d19ULL},
    .silk = {0x4B144C0, 0x1E0, 0x18b3b705808e49b9ULL},
    // 单条语音转发窗口
    .messageMenu = {0x674070, 0x770, 0x822ccec010f32cc2ULL},
    .menuCallback = {0x691570, 0x430, 0x50bb64c253ac8810ULL},
    .scene = {0x666440, 0x20, 0xf383fff34103149cULL},
    .restricted = {0x512B700, 0x140, 0xe990034bf8fc679cULL},
    .window = {0x5FF5E0, 0x30, 0x78459272effe5f1aULL},
    .showPicker = {0x677B60, 0x840, 0x916109b7453c2216ULL},
    .picker = {0x1D48460, 0xA00, 0xb96dadaca584544cULL},
    .selection = {0x6943D0, 0xCE0, 0x7f86674cc0efef59ULL},
    .forward = {0x1D4BE70, 0xC10, 0x9b6345fbb03dd50bULL},
    // 数据地址、虚表和相对模型的字段偏移
    .styleSlot = 0x8BA9360,
    .style = 0x912B0D0,
    .menuTable = 0x8BAE650,
    .stickerTable = 0x8A55DD0,
    .stickerInfoTable = 0x8D13DF0,
    .stickerDataTable = 0x8D0EB48,
    .stickerDescriptor = 0x8A2AC08,
    .stickerDataOffset = 0x500,
    .voiceTable = 0x8A65948,
    .voiceOwnerTable = 0x8A4A5E0,
    .voiceDescriptor = 0x8A15EE8,
    .cachedVoiceOffset = 0x5A8,
};

// 仅在 270861 核对过收藏页。与单条右键保存分开校验，其他版本不启用批量入口。
struct FavoriteLayout {
    Code service, key, page, lookup, release, receive, grid, preview;
    uintptr_t dataTable, md5Table, searchTable;
};
inline constexpr FavoriteLayout favorites270861 = {
    .service = {0x1157120, 0x1F0, 0xfec1aa59988e66ffULL},
    .key = {0x1156DC0, 0x90, 0x0f7925bca75c1829ULL},
    .page = {0x11590A0, 0x10, 0xc1d724110d0d16f8ULL},
    .lookup = {0x114F7B0, 0x120, 0xe4f5aa6814598b0bULL},
    .release = {0x252100, 0xC0, 0xbea31ddd9018710dULL},
    .receive = {0x1151080, 0x6E0, 0x56804cfa72ccc799ULL},
    .grid = {0x117B761, 0x14D, 0xffb4802e8e7588c4ULL},
    .preview = {0x116ACC0, 0x1C0, 0x4cb4cce863cefa27ULL},
    .dataTable = 0x8D0E968,
    .md5Table = 0x8D0EA80,
    .searchTable = 0x8D0EC10,
};
} // namespace WeChatIntel
