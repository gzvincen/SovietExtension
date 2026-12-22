#import "RevokeForward.h"
#import <UserNotifications/UserNotifications.h>

// 本机 macOS 的 UserNotifications 对象工厂。只在进程内把文本交给微信的快捷回复入口。
@interface UNNotification (YMReply)
+ (instancetype)notificationWithRequest:(UNNotificationRequest *)request date:(NSDate *)date;
@end
@interface UNTextInputNotificationResponse (YMReply)
+ (instancetype)responseWithNotification:(UNNotification *)notification
                         actionIdentifier:(NSString *)identifier
                                 userText:(NSString *)text;
@end

static NSString *YMForwardKey(NSString *account) {
    return [@"kRevokeForward.SOVIET." stringByAppendingString:account];
}

static BOOL YMForwardEnabledFor(NSString *account) {
    return account.length && [NSUserDefaults.standardUserDefaults boolForKey:YMForwardKey(account)];
}

static NSString *YMOneLine(NSString *value) {
    return [[value componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]
            componentsJoinedByString:@" "];
}

static NSString *YMGroupTitle(NSString *value, NSString *session) {
    NSString *name = [YMOneLine(value) stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!name.length || [name isEqualToString:session]) return nil;
    return name;
}

static NSString *YMActor(NSString *prompt) {
    // 只解析有明确动词的提示。管理员代撤等情况同时保留微信原句。
    for (NSString *verb in @[@"撤回了", @"撤回一条", @"撤回一則", @" recalled ", @" retracted "]) {
        NSRange range = [prompt rangeOfString:verb options:NSCaseInsensitiveSearch | NSBackwardsSearch];
        if (range.location == NSNotFound || !range.location) continue;
        NSString *before = [[prompt substringToIndex:range.location]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if ([before containsString:@"<"]) return nil;
        for (NSString *role in @[@"群管理员", @"群管理員", @"管理员", @"管理員", @"群主"]) {
            if (![before hasPrefix:role]) continue;
            NSString *name = [[before substringFromIndex:role.length]
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if ([name hasPrefix:@"\""] || [name hasPrefix:@"“"] || [name hasPrefix:@"「"]) before = name;
            break;
        }
        NSCharacterSet *edges = [NSCharacterSet characterSetWithCharactersInString:@" \t\"“”「」"];
        return [before stringByTrimmingCharactersInSet:edges];
    }
    return nil;
}

BOOL YMRevokeUsesNativeForward(uint32_t type) {
    switch (type) {
        case 3:                 // 图片
        case 34:                // 语音
        case 42: case 66: case 67: // 名片
        case 43: case 62:       // 视频、旧版小视频
        case 47:                // 表情
        case 48:                // 位置
        case 49:                // 文件、分享卡片、聊天记录、引用等
            return YES;
        default:
            return NO;
    }
}

static NSString *YMMessageLabel(uint32_t type) {
    NSDictionary *names = @{@3:@"图片", @34:@"语音", @42:@"名片", @43:@"视频", @47:@"表情",
                            @48:@"位置", @49:@"文件或链接", @62:@"小视频", @66:@"名片", @67:@"名片"};
    NSString *kind = names[@(type)] ?: [NSString stringWithFormat:@"消息类型 %u", type];
    return [NSString stringWithFormat:@"[%@]", kind];
}

// 只读取直接子节点的纯文本或 CDATA。嵌套结构可能含下载参数，不拼接其子孙节点。
static NSString *YMCardField(NSXMLElement *parent, NSString *name) {
    NSXMLElement *element = [parent elementsForName:name].firstObject;
    for (NSXMLNode *child in element.children) {
        if (child.kind != NSXMLTextKind) return @"";
    }
    return element.stringValue ?: @"";
}

static NSString *YMCardSummary(NSXMLElement *app) {
    NSInteger subtype = YMCardField(app, @"type").integerValue;
    NSDictionary *labels = @{@2:@"[图片]", @3:@"[音乐]", @4:@"[视频]", @5:@"[链接]",
                             @6:@"[文件]", @8:@"[表情]", @19:@"[聊天记录]", @24:@"[笔记]",
                             @33:@"[小程序]", @36:@"[小程序]", @51:@"[视频号]", @57:@"[引用回复]",
                             @63:@"[视频号直播]", @74:@"[文件]", @92:@"[音乐]", @130:@"[文件]", @131:@"[文件]"};
    NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithObject:labels[@(subtype)] ?: YMMessageLabel(49)];
    NSString *title = YMCardField(app, @"title");
    if (title.length) [lines addObject:title];
    if (subtype == 57) {
        NSXMLElement *reference = [app elementsForName:@"refermsg"].firstObject;
        uint32_t type = YMCardField(reference, @"type").intValue;
        NSString *name = YMOneLine(YMCardField(reference, @"displayname"));
        // 引用图片等资源的 content 通常是完整 XML，仅在明确为文字时展示原文。
        NSString *quoted = type == 1 ? YMCardField(reference, @"content") : (type ? YMMessageLabel(type) : @"");
        if (quoted.length) {
            NSString *who = name.length ? [NSString stringWithFormat:@"（%@）", name] : @"";
            [lines addObject:[NSString stringWithFormat:@"引用%@：%@", who, quoted]];
        }
    } else {
        NSString *description = YMCardField(app, @"des");
        if (description.length && ![lines containsObject:description]) [lines addObject:description];
        if (subtype == 51 || subtype == 63) {
            NSXMLElement *feed = [app elementsForName:subtype == 51 ? @"finderFeed" : @"finderLive"].firstObject;
            for (NSString *key in @[@"nickname", @"desc"]) {
                NSString *value = YMCardField(feed, key);
                if (value.length && ![lines containsObject:value]) [lines addObject:value];
            }
        }
        if (subtype == 5 || subtype == 0) {
            NSString *link = YMCardField(app, @"url");
            NSURLComponents *url = [NSURLComponents componentsWithString:link];
            if (url.host.length && !url.user && !url.password && ![lines containsObject:link] &&
                [@[@"http", @"https"] containsObject:url.scheme.lowercaseString]) [lines addObject:link];
        }
    }
    return [lines componentsJoinedByString:@"\n"];
}

static NSString *YMMessageSummary(NSString *content, uint32_t type) {
    if (type == 1) return content.length ? content : @"（空文本）";
    NSString *label = YMMessageLabel(type);
    if (content.length > 262144 || ![content containsString:@"<"] ||
        [content containsString:@"<!DOCTYPE"]) return label;
    NSXMLDocument *document = [[NSXMLDocument alloc] initWithXMLString:content
        options:NSXMLNodeLoadExternalEntitiesNever error:nil];
    if (!document) return label;
    if (type == 49) {
        NSXMLElement *root = document.rootElement;
        NSXMLElement *app = [root.name isEqual:@"appmsg"] ? root : [root elementsForName:@"appmsg"].firstObject;
        return app ? YMCardSummary(app) : label;
    }
    // 只提取可读字段，避免把资源下载参数或整份 XML 带入本人会话。
    NSMutableArray *parts = [NSMutableArray arrayWithObject:label];
    NSArray *paths = @[];
    switch (type) {
        case 48: paths = @[@"//location/@poiname", @"//location/@label"]; break;
        case 42: case 66: case 67: paths = @[@"//msg/@nickname"]; break;
        case 43: case 62: paths = @[@"//videomsg/@playlength"]; break;
        case 34: paths = @[@"//voicemsg/@voicelength"]; break;
    }
    for (NSString *path in paths) {
        NSXMLNode *node = [document nodesForXPath:path error:nil].firstObject;
        NSString *value = [node.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!value.length || [parts containsObject:value]) continue;
        if (type == 34 || type == 43 || type == 62) {
            double seconds = value.doubleValue / (type == 34 ? 1000.0 : 1.0);
            if (seconds <= 0) continue;
            value = [NSString stringWithFormat:@"%.1f 秒", seconds];
        }
        [parts addObject:value];
    }
    return [parts componentsJoinedByString:@"\n"];
}

// 用组合字符边界分段，长文本不会沿用灰条的 1200 字截断。
static NSArray<NSString *> *YMForwardParts(NSString *header, NSString *body) {
    const NSUInteger limit = 1800;
    NSString *text = [header stringByAppendingString:body];
    if (text.length <= limit) return @[text];
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSUInteger start = 0;
    while (start < text.length) {
        NSUInteger end = MIN(start + limit, text.length);
        if (end < text.length) {
            NSRange cluster = [text rangeOfComposedCharacterSequenceAtIndex:end];
            end = cluster.location > start ? cluster.location : NSMaxRange(cluster);
        }
        [parts addObject:[text substringWithRange:NSMakeRange(start, end - start)]];
        start = end;
    }
    for (NSUInteger i = 0; i < parts.count; i++) {
        parts[i] = [NSString stringWithFormat:@"（%lu/%lu）%@", (unsigned long)i + 1,
                    (unsigned long)parts.count, parts[i]];
    }
    return parts;
}

@implementation YMRevokeForward

+ (BOOL)available {
    return YMVerifiedWeChatAccount().length &&
        [UNNotification respondsToSelector:@selector(notificationWithRequest:date:)] &&
        [UNTextInputNotificationResponse respondsToSelector:@selector(responseWithNotification:actionIdentifier:userText:)];
}

+ (BOOL)enabled {
    return YMForwardEnabledFor(YMVerifiedWeChatAccount());
}

+ (void)setEnabled:(BOOL)enabled {
    NSString *account = YMVerifiedWeChatAccount();
    if (!account.length) return;
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:YMForwardKey(account)];
    NSLog(@"[RevokeForward] enabled=%d", enabled);
}

- (BOOL)isGroup {
    return [self.session hasSuffix:@"@chatroom"] || [self.session hasSuffix:@"@im.chatroom"];
}

- (NSArray<NSString *> *)messagesWithTitle:(NSString *)title account:(NSString *)account {
    BOOL group = self.isGroup;
    NSString *body = self.content ?: @"";
    NSString *author = group ? self.sender : self.fromUser;
    if (group) {
        if ([author isEqualToString:self.session]) author = @"";
        if (!author.length && [self.fromUser isEqualToString:account]) author = account;
        NSRange delimiter = [body rangeOfString:@":\n"];
        if (delimiter.location != NSNotFound && delimiter.location > 0 && delimiter.location <= 128) {
            NSString *prefix = [body substringToIndex:delimiter.location];
            if ([prefix isEqualToString:author] ||
                (!author.length && [prefix hasPrefix:@"wxid_"] &&
                 [prefix rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location == NSNotFound)) {
                author = prefix;
                body = [body substringFromIndex:NSMaxRange(delimiter)];
            }
        }
    }
    if ([author isEqualToString:account]) author = @"我";
    NSMutableString *header = [NSMutableString stringWithString:@"【拦截撤回】\n"];
    if (group) {
        [header appendFormat:@"群聊：%@%@\n", title.length ? [title stringByAppendingString:@" "] : @"",
            self.session];
    } else {
        [header appendFormat:@"私聊：%@\n", self.session];
    }
    // 保留微信本身的完整描述，避免将管理员、原发送者或群 ID 混为撤回人。
    if (self.replacement.length) {
        NSString *prompt = YMOneLine(self.replacement);
        NSString *actor = YMActor(prompt);
        if (actor.length) [header appendFormat:@"撤回人：%@\n", actor];
        if (!actor.length || [prompt containsString:@"管理员"] || [prompt containsString:@"管理員"] ||
            [prompt containsString:@"群主"] || [prompt containsString:@"的消息"] ||
            [prompt containsString:@"的訊息"] || [prompt containsString:@"的一条消息"]) {
            [header appendFormat:@"撤回提示：%@\n", prompt];
        }
    } else if (!group && author.length) {
        [header appendFormat:@"撤回人：%@\n", author];
    } else {
        [header appendString:@"撤回人：微信未提供\n"];
    }
    if (author.length && group) [header appendFormat:@"原发送者：%@\n", YMOneLine(author)];
    if (self.sentAt.length) [header appendFormat:@"发送时间：%@\n", self.sentAt];
    [header appendFormat:@"拦截时间：%@\n内容：", self.interceptedAt];
    return YMForwardParts(header, YMMessageSummary(body, self.type));
}

// 入口只接受已验证的本人账号。收件人永远从当前微信服务重新获取。
- (BOOL)submitText:(NSString *)text expectedAccount:(NSString *)expected {
    NSString *account = YMVerifiedWeChatAccount();
    if (![account isEqualToString:expected] || !YMForwardEnabledFor(account) || !text.length) return NO;
    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    id<UNUserNotificationCenterDelegate> service = center.delegate;
    if (![service isMemberOfClass:NSClassFromString(@"MMNotificationService")] ||
        ![service respondsToSelector:@selector(userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:)]) return NO;
    UNMutableNotificationContent *content = [UNMutableNotificationContent new];
    content.userInfo = @{@"chatname":account};
    UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:NSUUID.UUID.UUIDString
                                                                         content:content trigger:nil];
    UNNotification *notification = [UNNotification notificationWithRequest:request date:[NSDate date]];
    UNTextInputNotificationResponse *reply = [UNTextInputNotificationResponse
        responseWithNotification:notification actionIdentifier:@"reply_action" userText:text];
    if (![reply.userText isEqualToString:text] ||
        ![reply.notification.request.content.userInfo[@"chatname"] isEqual:account]) return NO;
    [service userNotificationCenter:center didReceiveNotificationResponse:reply withCompletionHandler:^{}];
    return YES;
}

- (void)deliverForAccount:(NSString *)account title:(NSString *)title {
    @try {
        NSArray *messages = [self messagesWithTitle:title account:account];
        for (NSString *text in messages) {
            if (![self submitText:text expectedAccount:account]) {
                NSLog(@"[RevokeForward] stopped: account or reply service unavailable");
                return;
            }
        }
        NSLog(@"[RevokeForward] submitted group=%d title=%d replacement=%d parts=%lu",
              self.isGroup, title.length > 0, self.replacement.length > 0, (unsigned long)messages.count);
        if (YMRevokeUsesNativeForward(self.type)) {
            // 两条消息共用上游去重逻辑。说明先排队，媒体由微信处理下载和发送。
            YMRevokeMediaSubmission send = self.submitMedia;
            self.submitMedia = nil;
            if (![account isEqualToString:YMVerifiedWeChatAccount()] || !YMForwardEnabledFor(account)) return;
            BOOL queued = send && send();
            NSLog(@"[RevokeForward] media type=%u queued=%d", self.type, queued);
        }
    } @catch (NSException *exception) {
        NSLog(@"[RevokeForward] reply failed: %@", exception.name);
    }
}

- (void)enqueueForCurrentAccount {
    if (!self.serverID || !self.session.length || self.type == 10000 || self.type == 10002) return;
    NSString *account = YMVerifiedWeChatAccount();
    if (!YMForwardEnabledFor(account) || [self.session isEqualToString:account]) return;
    BOOL incoming = [self.fromUser isEqualToString:self.session] && [self.toUser isEqualToString:account];
    BOOL outgoing = [self.fromUser isEqualToString:account] && [self.toUser isEqualToString:self.session];
    if (!incoming && !outgoing) {
        NSLog(@"[RevokeForward] skipped: original message account mismatch");
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![YMRevokeForward available] || ![account isEqualToString:YMVerifiedWeChatAccount()] ||
            !YMForwardEnabledFor(account)) return;
        static NSMutableOrderedSet *recent;
        if (!recent) recent = [NSMutableOrderedSet orderedSet];
        NSArray *key = @[account, self.session, @(self.serverID)];
        if ([recent containsObject:key]) return;
        [recent addObject:key];
        if (recent.count > 512) [recent removeObjectAtIndex:0];
        if (!self.isGroup) {
            [self deliverForAccount:account title:nil];
            return;
        }
        // 微信前台、群静音或自己撤回时可能没有系统通知。每次读当前会话，避免沿用旧群名。
        NSString *name = YMGroupTitle(YMWeChatGroupName(self.session), self.session);
        if (name.length) {
            [self deliverForAccount:account title:name];
            return;
        }
        // 微信暂时没有群资料时，才查询同一会话的最近通知。
        __block BOOL delivered = NO;
        void (^finish)(NSString *) = ^(NSString *title) {
            if (delivered) return;
            delivered = YES;
            [self deliverForAccount:account title:title];
        };
        // 系统通知中心未返回时仍按群 ID 发送；两个分支都在主队列完成。
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            finish(nil);
        });
        [UNUserNotificationCenter.currentNotificationCenter getDeliveredNotificationsWithCompletionHandler:
            ^(NSArray<UNNotification *> *notifications) {
                NSDate *latest = nil;
                NSString *title = nil;
                for (UNNotification *notification in notifications) {
                    UNNotificationContent *content = notification.request.content;
                    if (![content.userInfo[@"chatname"] isEqual:self.session]) continue;
                    NSString *candidate = YMGroupTitle(content.title, self.session);
                    if (candidate && (!latest || [notification.date compare:latest] == NSOrderedDescending)) {
                        latest = notification.date;
                        title = candidate;
                    }
                }
                dispatch_async(dispatch_get_main_queue(), ^{
                    finish(title);
                });
            }];
    });
}

@end
