#import "StickerFavorites.h"

#if defined(__x86_64__)
#import "RevokeForward.h"
#import <AppKit/AppKit.h>
#include <array>
#include <vector>

namespace StickerFavorites {
using namespace StickerMenu;
using List = std::vector<Object>;
// Qt 5 的 QList<shared_ptr<EmoticonWrap>>。网格从每个包装对象 +0x10 取得原图模型。
struct Page {
    int32_t refs, capacity, begin, end;
};
static_assert(sizeof(Page) == 16 && sizeof(Object) == 16);
struct API {
    Loader loader;
    std::array<uintptr_t, 4> dataTables;
    void *(*service)();
    const void *(*key)();
    void (*page)(Page **, void *, const void *);
    void (*release)(Page **);
};
static API api;

void prepare(uintptr_t base, const WeChatIntel::Layout &layout, const Loader &loader) {
    const auto &v = WeChatIntel::favorites270861;
    if (&layout != &WeChatIntel::build270861 || !loader.root || !loader.codec.inspect ||
        !loader.codec.convert || !WeChatIntel::matches(base, {v.service, v.key, v.page, v.lookup,
                                                             v.release, v.receive, v.grid, v.preview})) return;
    // 聊天消息用 EmoticonMsgInfo，收藏面板的预览加载器还接收其他原图模型。
    api = {loader, {base + v.dataTable, base + v.md5Table, base + layout.stickerDataTable, base + v.searchTable},
           v.service.at<decltype(api.service)>(base), v.key.at<decltype(api.key)>(base),
           v.page.at<decltype(api.page)>(base), v.release.at<decltype(api.release)>(base)};
}

// 微信在登录后可能已完成首次加载。直接向网格的数据源请求爱心页，避免错过一次性通知。
// 只在主线程持有 Qt 对象，返回前复制模型的 shared_ptr 并交回列表。
static bool snapshot(List &items) {
    if (!NSThread.isMainThread || !api.page) return false;
    try {
        void *service = api.service();
        const void *key = api.key();
        if (!service || !key) return false;
        Page *page = nullptr;
        api.page(&page, service, key);
        if (!page) return false;
        std::unique_ptr<Page *, decltype(api.release)> cleanup(&page, api.release);
        if (page->begin < 0 || page->end < page->begin || page->end > page->capacity ||
            page->capacity > 65536) {
            NSLog(@"[StickerFavorites] invalid page bounds");
            return false;
        }
        auto slots = reinterpret_cast<const Object *const *>(page + 1);
        List copy;
        copy.reserve(page->end - page->begin);
        for (int i = page->begin; i < page->end; ++i) {
            const Object *wrap = slots[i];
            if (!wrap || !*wrap) return false;
            const auto &item = *reinterpret_cast<const Object *>(uintptr_t(wrap->get()) + 0x10);
            if (!item) return false;
            auto table = *static_cast<const uintptr_t *>(item.get());
            if (std::find(api.dataTables.begin(), api.dataTables.end(), table) == api.dataTables.end()) {
                NSLog(@"[StickerFavorites] unsupported model at %d of %d", i - page->begin + 1, page->end - page->begin);
                return false;
            }
            copy.push_back(item);
        }
        items.swap(copy);
        return true;
    } catch (...) {
        return false;
    }
}

static NSURL *newFolder(NSURL *parent) {
    NSDateFormatter *date = [NSDateFormatter new];
    date.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    date.dateFormat = @"yyyyMMdd-HHmmss";
    NSString *name = [@"微信收藏表情-" stringByAppendingString:[date stringFromDate:NSDate.date]];
    NSURL *url = [parent URLByAppendingPathComponent:name isDirectory:YES];
    return [NSFileManager.defaultManager createDirectoryAtURL:url withIntermediateDirectories:NO
        attributes:@{NSFilePosixPermissions:@0700} error:nil] ? url : nil;
}

static BOOL writeImage(NSURL *folder, NSUInteger number, NSData *image, NSError **error) {
    NSString *ext = YMStickerExtension(image);
    if (!ext) return NO;
    NSString *name = [NSString stringWithFormat:@"%04lu.%@", (unsigned long)number, ext];
    return [image writeToURL:[folder URLByAppendingPathComponent:name]
                     options:NSDataWritingWithoutOverwriting error:error];
}
}

using namespace StickerFavorites;
static YMStickerFavorites *activeExport;

@implementation YMStickerFavorites {
    NSString *_owner;
    NSURL *_folder;
    List _items;
    NSUInteger _index, _saved, _generation;
    BOOL _retry, _stopping;
    NSTimer *_timeout;
    NSMutableArray<NSString *> *_failed;
}

+ (BOOL)available {
    return activeExport || (api.page && YMVerifiedWeChatAccount().length);
}

+ (NSString *)menuTitle {
    if (!activeExport) return @"导出收藏表情…";
    return [NSString stringWithFormat:@"停止导出收藏表情（%lu/%zu）",
            (unsigned long)activeExport->_index, activeExport->_items.size()];
}

- (void)finish:(NSString *)title {
    if (activeExport != self) return;
    [_timeout invalidate];
    NSAlert *alert = [NSAlert new];
    alert.messageText = title;
    if (_items.size() && _folder) {
        NSString *detail = [NSString stringWithFormat:@"已保存 %lu / %zu 张。\n%@",
                            (unsigned long)_saved, _items.size(), _folder.path];
        if (_failed.count) {
            NSString *numbers = [_failed componentsJoinedByString:@"、"];
            BOOL listed = [[numbers dataUsingEncoding:NSUTF8StringEncoding]
                writeToURL:[_folder URLByAppendingPathComponent:@"未保存的序号.txt"]
                   options:NSDataWritingWithoutOverwriting error:nil];
            detail = [detail stringByAppendingFormat:@"\n未保存 %lu 张，%@", (unsigned long)_failed.count,
                      listed ? @"序号见文件夹内的清单。" : @"请按文件名核对缺失的序号。"];
        }
        alert.informativeText = detail;
    }
    NSLog(@"[StickerFavorites] saved=%lu total=%zu failed=%lu", (unsigned long)_saved,
          _items.size(), (unsigned long)_failed.count);
    [alert addButtonWithTitle:@"好"];
    _items.clear();
    activeExport = nil;
    [alert runModal];
}

- (BOOL)current {
    if (activeExport != self) return NO;
    if (_stopping || ![_owner isEqualToString:YMVerifiedWeChatAccount()]) {
        [self finish:@"已停止导出收藏表情"];
        return NO;
    }
    return YES;
}

- (void)loadNext {
    if (![self current]) return;
    if (_index == _items.size()) {
        [self finish:_failed.count ? @"部分表情未能保存，请稍后重试" : @"收藏表情已导出"];
        return;
    }
    const auto &item = _items[_index];
    // 每次请求和重试都用独立标识。超时后的旧回调不得覆盖下一张，解码和写盘串行进行。
    const NSUInteger generation = ++_generation;
    __weak YMStickerFavorites *weakSelf = self;
    void (^deliver)(StickerMenu::Bytes) = ^(StickerMenu::Bytes bytes) {
        dispatch_async(dispatch_get_main_queue(), ^{
            YMStickerFavorites *job = weakSelf;
            if (!job || job->_generation != generation || ![job current]) return;
            ++job->_generation;
            [job->_timeout invalidate];
            NSURL *folder = job->_folder;
            NSUInteger number = job->_index + 1;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                @autoreleasepool {
                    NSData *image = nil;
                    try { image = StickerMenu::imageData(api.loader.codec, bytes); }
                    catch (...) { NSLog(@"[StickerFavorites] conversion failed"); }
                    NSError *error = nil;
                    BOOL saved = writeImage(folder, number, image, &error);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (activeExport != job) return;
                        if (error) return [job finish:error.localizedDescription];
                        if (!saved && !job->_retry) {
                            job->_retry = YES;
                        } else {
                            job->_retry = NO;
                            if (saved) ++job->_saved;
                            else [job->_failed addObject:[NSString stringWithFormat:@"%04lu", (unsigned long)number]];
                            ++job->_index;
                        }
                        [job loadNext];
                    });
                }
            });
        });
    };
    _timeout = [NSTimer scheduledTimerWithTimeInterval:20 repeats:NO block:^(NSTimer *) { deliver({}); }];
    if (!StickerMenu::submitBytes(api.loader, item, [deliver](const StickerMenu::Bytes &b) { deliver(b); }))
        deliver({});
}

- (void)beginIn:(NSURL *)parent {
    if (![self current]) return;
    if (!snapshot(_items)) return [self finish:@"无法识别微信收藏表情列表"];
    if (_items.empty()) return [self finish:@"收藏表情列表为空，请打开微信爱心页加载后重试"];
    _folder = newFolder(parent);
    if (!_folder) return [self finish:@"无法新建文件夹，请换个保存位置"];
    _failed = [NSMutableArray array];
    NSLog(@"[StickerFavorites] received=%zu", _items.size());
    [self loadNext];
}

+ (void)exportOrCancel {
    if (activeExport) {
        activeExport->_stopping = YES;
        if (activeExport->_timeout.valid) [activeExport finish:@"已停止导出收藏表情"];
        return;
    }
    NSString *owner = YMVerifiedWeChatAccount();
    if (!api.page || !owner.length) return;
    NSOpenPanel *panel = NSOpenPanel.openPanel;
    panel.title = @"导出收藏表情";
    panel.prompt = @"导出";
    panel.message = @"选择保存位置。将新建文件夹，按爱心页的顺序编号。可从助手菜单停止导出。";
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.canCreateDirectories = YES;
    panel.allowsMultipleSelection = NO;
    panel.directoryURL = [NSFileManager.defaultManager URLsForDirectory:NSDownloadsDirectory inDomains:NSUserDomainMask].firstObject;
    [panel beginWithCompletionHandler:^(NSModalResponse result) {
        if (result != NSModalResponseOK || !panel.URL.isFileURL || activeExport) return;
        YMStickerFavorites *job = [YMStickerFavorites new];
        activeExport = job;
        job->_owner = owner.copy;
        [job beginIn:panel.URL];
    }];
}
@end
#endif
