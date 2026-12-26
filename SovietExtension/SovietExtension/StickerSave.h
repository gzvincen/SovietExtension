#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

static const NSUInteger YMStickerMaxBytes = 32 * 1024 * 1024;
FOUNDATION_EXPORT NSString * _Nullable YMStickerExtension(NSData * _Nullable data);

// 仅传入本次右键选中的表情资源，不保留微信的消息对象。
@interface YMStickerSave : NSObject
+ (void)saveFromSources:(NSArray<NSString *> *)sources cachedData:(nullable NSData *)data;
@end

NS_ASSUME_NONNULL_END
