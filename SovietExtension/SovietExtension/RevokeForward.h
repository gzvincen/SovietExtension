#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// 只保留本次撤回需要的值。微信返回的 MessageWrap 属于调用方，不能跨线程持有。
@interface YMRevokeForward : NSObject
@property (nonatomic, copy) NSString *session;
@property (nonatomic, copy) NSString *fromUser;
@property (nonatomic, copy) NSString *toUser;
@property (nonatomic, copy) NSString *sender;
@property (nonatomic, copy) NSString *replacement;
@property (nonatomic, copy) NSString *content;
@property (nonatomic, copy) NSString *sentAt;
@property (nonatomic, copy) NSString *interceptedAt;
@property (nonatomic) uint64_t serverID;
@property (nonatomic) uint32_t type;

+ (BOOL)available;
+ (BOOL)enabled;
+ (void)setEnabled:(BOOL)enabled;
- (void)enqueueForCurrentAccount;
@end

// 由当前微信版本的适配层提供。无法验证账号或发送入口时返回 nil。
FOUNDATION_EXPORT NSString * _Nullable YMVerifiedWeChatAccount(void);

NS_ASSUME_NONNULL_END
