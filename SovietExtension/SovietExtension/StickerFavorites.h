#pragma once
#import <Foundation/Foundation.h>

#if defined(__x86_64__)
#ifdef __cplusplus
#import "StickerLoader.h"
namespace StickerFavorites {
void prepare(uintptr_t base, const WeChatIntel::Layout &layout, const StickerMenu::Loader &loader);
}
#endif

@interface YMStickerFavorites : NSObject
+ (BOOL)available;
+ (NSString *)menuTitle;
+ (void)exportOrCancel;
@end
#endif
