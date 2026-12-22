#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// 不暴露收件人参数，媒体发送时必须重新验证当前账号。
typedef BOOL (^YMRevokeMediaSubmission)(void);

// 与 270604 的单条消息转发入口对应。文字已经包含在撤回说明中。
FOUNDATION_EXPORT BOOL YMRevokeUsesNativeForward(uint32_t type);

// 微信的 MessageWrap 属于调用方。跨线程只传递字符串和独立的原生转发对象。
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
@property (nonatomic, copy, nullable) YMRevokeMediaSubmission submitMedia;

+ (BOOL)available;
+ (BOOL)enabled;
+ (void)setEnabled:(BOOL)enabled;
- (void)enqueueForCurrentAccount;
@end

// 由当前微信版本的适配层提供。无法验证账号或发送入口时返回 nil。
FOUNDATION_EXPORT NSString * _Nullable YMVerifiedWeChatAccount(void);

// 仅在已核实账号的主队列上调用。缓存中没有可用的群名时返回 nil。
FOUNDATION_EXPORT NSString * _Nullable YMWeChatGroupName(NSString *session);

NS_ASSUME_NONNULL_END
