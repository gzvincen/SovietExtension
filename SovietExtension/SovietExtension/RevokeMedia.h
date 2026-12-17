#import "RevokeForward.h"

#if defined(__x86_64__)
// 从本次已命中的查询结果创建转发副本。此函数返回后不再访问原消息内存。
FOUNDATION_EXPORT YMRevokeMediaSubmission _Nullable YMPrepareRevokeMedia270604(
    uintptr_t slide, uintptr_t wrap, uint32_t type);
#endif
