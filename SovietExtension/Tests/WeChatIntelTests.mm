// 只读验证 270861 的 x86_64 薄切片。不会加载或执行其中的微信代码。
#import <Foundation/Foundation.h>
#import "WeChatIntel.h"
#include <cassert>
#include <cstring>
#include <mach-o/loader.h>

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 2) {
            fprintf(stderr, "usage: %s path/to/270861-x86_64.dylib\n", argv[0]);
            return 2;
        }
        NSData *image = [NSData dataWithContentsOfFile:@(argv[1]) options:NSDataReadingMappedIfSafe error:nil];
        assert(image.length >= sizeof(mach_header_64));
        auto header = static_cast<const mach_header_64 *>(image.bytes);
        assert(header->magic == MH_MAGIC_64 && header->cputype == CPU_TYPE_X86_64);
        auto base = reinterpret_cast<uintptr_t>(image.bytes);
        auto read = [&](uintptr_t offset) {
            assert(offset <= image.length - sizeof(uintptr_t));
            uintptr_t word;
            memcpy(&word, reinterpret_cast<const void *>(base + offset), sizeof(word));
            return word;
        };
        // 由调用方缓冲区和 cmp 指令推导有效标志，再与查询函数成功、失败两处写入核对。
        auto disp32 = [&](uintptr_t offset) {
            return static_cast<int32_t>(read(offset));
        };
        constexpr uintptr_t call = 0x37B361A, check = 0x37B36AF;
        assert((read(call) & 0xFF) == 0xE8 && call + 5 + disp32(call + 1) == 0x3411110);
        assert((read(call - 21) & 0xFFFFFF) == 0x8A8B48 && disp32(call - 18) == 0x1C8);
        assert((read(call - 14) & 0xFFFFFF) == 0xC28148 && disp32(call - 11) == 0x1E8);
        assert((read(call - 7) & 0xFFFFFF) == 0xBD8D48);
        assert((read(check) & 0xFFFF) == 0xBD80 && (read(check + 6) & 0xFF) == 1);
        const auto flag = int64_t{disp32(check + 2)} - disp32(call - 4);
        assert(flag == 0x268);
        for (uintptr_t write : {0x34114A4, 0x34115DA}) {
            assert((read(write) & 0xFFFF) == 0x80C6 && disp32(write + 2) == flag);
            assert((read(write + 6) & 0xFF) == (write == 0x34114A4 ? 1 : 0));
        }
        using namespace WeChatIntel;
        const auto &v = build270861;
        assert(matches(base, {v.account, v.service, v.groupName, v.contact, v.displayName,
                              v.unnamedRoom, v.unknownUser, v.disabledAccount}));
        assert(matches(base, {v.create, v.snapshot, v.assign, v.destroy, v.batch, v.subscribe}));
        assert(matches(base, {v.addAction, v.stickerMenu, v.stickerCreate, v.stickerStart,
                              v.stickerCallback, v.stickerRelease, v.wxgf, v.wxgfStubs}));
        const auto &fav = favorites270861;
        assert(matches(base, {fav.service, fav.key, fav.page, fav.lookup, fav.release, fav.receive, fav.grid, fav.preview}));
        // 收藏键与网格取数调用必须来自同一个已适配的切片。
        assert(!memcmp(reinterpret_cast<const void *>(base + 0x83268E9), "xWechat-Fav-Emoticon", 21));
        assert(0x1156DF4 + disp32(0x1156DF0) == 0x83268E9);
        assert(0x117B766 + disp32(0x117B762) == fav.service.va);
        assert(0x117B78D + disp32(0x117B789) == fav.page.va);
        assert(0x11590AE + disp32(0x11590AA) == fav.lookup.va);
        assert((read(0x117B894) & 0xFFFFFFFF) == 0x10488B48);
        assert(0x116AD89 + disp32(0x116AD85) == v.stickerCreate.va);
        for (auto model : {fav.dataTable, fav.md5Table, v.stickerDataTable, fav.searchTable}) {
            assert(read(read(model - 8) + 0x10) == 0x8D0E948);
            assert(read(model + 0x18) == 0x504F010);
        }
        assert(matches(base, {v.voiceMenu, v.voicePopulate, v.voiceOwner, v.voiceModel, v.voicePlayer,
                              v.voiceCached, v.voiceLoad, v.voiceTask, v.voiceSubscribe, v.voiceObserver,
                              v.voiceDecode, v.opusRate, v.opus, v.silk}));
        assert(matches(base, {v.messageMenu, v.menuCallback, v.scene, v.restricted, v.window,
                              v.showPicker, v.picker, v.selection, v.forward}));
        assert(read(v.styleSlot) == v.style);
        assert(read(v.stickerTable + 0x1C8) == v.stickerMenu.va);
        assert(read(v.voiceTable + 0x1C8) == v.voiceMenu.va);
        assert(read(v.voiceTable + 0x1E8) == v.showPicker.va);
        // 构造函数开头 mov edx, sizeof(snapshot)，旧版快照少 32 字节。
        assert((read(v.snapshot.va + 0x17) & 0xFFFFFFFFFFULL) == 0x330BA);
        assert(!matches(base, {build270604.snapshot}));
        auto changed = v.batch;
        changed.fingerprint ^= 1;
        assert(!matches(base, {v.create, changed}));
        assert(!matches(0, {v.batch}));
        puts("WeChatIntelTests passed");
    }
}
