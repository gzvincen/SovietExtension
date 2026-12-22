// 在独立进程中用微信通知代理替身接收回复，不依赖登录或网络。
#import "RevokeForward.h"
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>

static NSString *current = @"wxid_test_me";
static NSMutableArray<NSString *> *received;
static void (^pendingGroup)(NSArray *);
static id center;
static BOOL switchAfterText;
static NSDictionary<NSString *, NSString *> *roomNames;
static NSUInteger lookupCount, notificationCount;

@interface UNNotification (TestNotification)
+ (instancetype)notificationWithRequest:(UNNotificationRequest *)request date:(NSDate *)date;
@end

static UNNotification *groupTitle(NSString *session, NSString *title, NSTimeInterval age) {
    UNMutableNotificationContent *content = [UNMutableNotificationContent new];
    content.title = title;
    content.userInfo = @{@"chatname": session};
    UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:NSUUID.UUID.UUIDString
                                                                         content:content trigger:nil];
    return [UNNotification notificationWithRequest:request date:[NSDate dateWithTimeIntervalSinceNow:-age]];
}

NSString *YMVerifiedWeChatAccount(void) { return current; }
NSString *YMWeChatGroupName(NSString *session) {
    NSCAssert(NSThread.isMainThread && ([session hasSuffix:@"@chatroom"] ||
              [session hasSuffix:@"@im.chatroom"]), @"only look up groups on the main thread");
    lookupCount++;
    return roomNames[session];
}

@interface MMNotificationService : NSObject <UNUserNotificationCenterDelegate>
@end
@implementation MMNotificationService
- (void)userNotificationCenter:(UNUserNotificationCenter *)sender
        didReceiveNotificationResponse:(UNNotificationResponse *)response
        withCompletionHandler:(void (^)(void))finish {
    NSCAssert([response isKindOfClass:UNTextInputNotificationResponse.class], @"expected text reply");
    NSCAssert([response.notification.request.content.userInfo[@"chatname"] isEqual:@"wxid_test_me"],
              @"recipient must be the original local account");
    [received addObject:((UNTextInputNotificationResponse *)response).userText];
    if (switchAfterText) current = @"wxid_another";
    finish();
}
@end

@interface TestCenter : NSObject
@property (nonatomic, strong) MMNotificationService *delegate;
@end
@implementation TestCenter
+ (id)currentNotificationCenter { return center; }
- (void)getDeliveredNotificationsWithCompletionHandler:(void (^)(NSArray *))callback {
    notificationCount++;
    pendingGroup = [callback copy];
}
@end

static YMRevokeForward *event(NSString *session, uint64_t serverID) {
    YMRevokeForward *e = [YMRevokeForward new];
    e.session = e.fromUser = session;
    e.toUser = current;
    e.serverID = serverID;
    e.content = @"会议安排:\n第二行";
    e.type = 1;
    e.replacement = @"“小李”撤回了一条消息";
    e.sentAt = @"10:00";
    e.interceptedAt = @"10:01";
    return e;
}

static void drain(void) {
    __block BOOL done = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ done = YES; });
    while (!done) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
}

int main(void) {
    @autoreleasepool {
        SEL getCenter = @selector(currentNotificationCenter);
        TestCenter *test = [TestCenter new];
        test.delegate = [MMNotificationService new];
        center = test;
        method_setImplementation(class_getClassMethod(UNUserNotificationCenter.class, getCenter),
                                 method_getImplementation(class_getClassMethod(TestCenter.class, getCenter)));
        received = [NSMutableArray array];
        [YMRevokeForward setEnabled:YES];
        YMRevokeForward *direct = event(@"wxid_friend", 1);
        [direct enqueueForCurrentAccount];
        [direct enqueueForCurrentAccount];
        drain();
        NSCAssert(received.count == 1 && [received.lastObject containsString:direct.content] &&
                  [received.lastObject containsString:@"小李"], @"direct message or deduplication");

        YMRevokeForward *group = event(@"123@chatroom", 2);
        group.replacement = @"管理员“小李”撤回了“小王”的一条消息";
        group.sender = @"wxid_sender";
        group.content = @"wxid_sender:\n内容";
        [group enqueueForCurrentAccount];
        drain();
        pendingGroup(@[]);
        drain();
        NSCAssert(received.count == 2 && [received.lastObject containsString:group.replacement] &&
                  [received.lastObject containsString:@"撤回人：小李\n"] &&
                  [received.lastObject containsString:group.session] &&
                  [received.lastObject containsString:@"原发送者：wxid_sender"] &&
                  [received.lastObject hasSuffix:@"内容：内容"], @"preserve actor and group");

        [event(@"123@chatroom", 3) enqueueForCurrentAccount];
        drain();
        current = @"wxid_another";
        [YMRevokeForward setEnabled:YES];
        pendingGroup(@[]);
        drain();
        [YMRevokeForward setEnabled:NO];
        current = @"wxid_test_me";
        [event(current, 4) enqueueForCurrentAccount];
        YMRevokeForward *mismatch = event(@"wxid_friend", 5);
        mismatch.toUser = @"wxid_another";
        [mismatch enqueueForCurrentAccount];
        [event(@"wxid_friend", 6) enqueueForCurrentAccount];
        [YMRevokeForward setEnabled:NO];
        drain();
        NSCAssert(received.count == 2, @"reject self loop, account switch, mismatch and disabled queue");

        [YMRevokeForward setEnabled:YES];
        YMRevokeForward *card = event(@"wxid_friend", 7);
        card.type = 49;
        card.content = @"<msg><appmsg><title><![CDATA[报告.pdf]]></title><aeskey>private</aeskey></appmsg></msg>";
        [card enqueueForCurrentAccount];
        drain();
        NSCAssert([received.lastObject containsString:@"报告.pdf"] &&
                  ![received.lastObject containsString:@"private"], @"file summary");
        YMRevokeForward *quote = event(@"123@chatroom", 14);
        quote.type = 49;
        quote.sender = @"wxid_friend";
        quote.content = @"wxid_friend:\n<msg><appmsg><type>57</type>"
            "<title><![CDATA[我明天再看\n谢谢]]></title>"
            "<refermsg><type>1</type><displayname>小王</displayname>"
            "<content><![CDATA[周五下午 & 周末]]></content><svrid>private</svrid>"
            "</refermsg></appmsg></msg>";
        [quote enqueueForCurrentAccount];
        drain();
        pendingGroup(@[groupTitle(@"123@chatroom", @"工作群", 1)]);
        drain();
        NSCAssert([received.lastObject containsString:@"群聊：工作群 123@chatroom"] &&
                  [received.lastObject containsString:@"撤回人：小李"] &&
                  [received.lastObject containsString:@"[引用回复]\n我明天再看\n谢谢"] &&
                  [received.lastObject containsString:@"引用（小王）：周五下午 & 周末"] &&
                  ![received.lastObject containsString:@"private"], @"text reply in group");
        YMRevokeForward *quotedPhoto = event(@"wxid_friend", 15);
        quotedPhoto.type = 49;
        quotedPhoto.content = @"<msg><appmsg><type>57</type><title>这是哪儿？</title>"
            "<refermsg><type>3</type><content><![CDATA[<img aeskey='private'/>]]></content>"
            "</refermsg></appmsg></msg>";
        [quotedPhoto enqueueForCurrentAccount];
        drain();
        NSCAssert([received.lastObject hasSuffix:@"这是哪儿？\n引用：[图片]"] &&
                  ![received.lastObject containsString:@"private"], @"quoted photo hides raw data");
        for (NSArray *example in @[
            @[@"6", @"[文件]", @"报告.pdf"],
            @[@"5", @"[链接]", @"项目主页"],
            @[@"33", @"[小程序]", @"预约"],
        ]) {
            YMRevokeForward *item = event(@"wxid_friend", 100 + [example[0] intValue]);
            item.type = 49;
            item.content = [NSString stringWithFormat:
                @"<msg><appmsg><type>%@</type><title>%@</title><url>https://example.org/share</url>"
                "<appattach><aeskey>private</aeskey></appattach></appmsg></msg>", example[0], example[2]];
            [item enqueueForCurrentAccount];
            drain();
            NSCAssert([received.lastObject containsString:example[1]] &&
                      [received.lastObject containsString:example[2]] &&
                      ![received.lastObject containsString:@"private"], @"card type and readable title");
            NSCAssert([received.lastObject containsString:@"https://example.org/share"] ==
                      [example[0] isEqual:@"5"], @"only link cards need the web URL");
        }
        YMRevokeForward *invalidCard = event(@"wxid_friend", 16);
        invalidCard.type = 49;
        invalidCard.content = @"<appmsg><type>5</type><title>公开标题</title>"
            "<des><aeskey>private</aeskey></des><url>https://user:private@example.org/</url></appmsg>";
        [invalidCard enqueueForCurrentAccount];
        drain();
        NSCAssert([received.lastObject hasSuffix:@"[链接]\n公开标题"], @"ignore nested metadata and credentials");
        YMRevokeForward *untrustedCard = event(@"wxid_friend", 17);
        untrustedCard.type = 49;
        untrustedCard.content = @"<!DOCTYPE msg [<!ENTITY label 'private'>]>"
            "<msg><appmsg><type>5</type><title>&label;</title></appmsg></msg>";
        [untrustedCard enqueueForCurrentAccount];
        drain();
        NSCAssert([received.lastObject hasSuffix:@"内容：[文件或链接]"], @"never expand XML entities");
        [received removeAllObjects];
        YMRevokeForward *longText = event(@"wxid_friend", 8);
        longText.content = [@"中👨‍👩‍👦" stringByPaddingToLength:7200 withString:@"中👨‍👩‍👦" startingAtIndex:0];
        [longText enqueueForCurrentAccount];
        drain();
        NSMutableString *all = [NSMutableString string];
        for (NSString *text in received) {
            NSCAssert(text.length < 2000 && [text canBeConvertedToEncoding:NSUTF8StringEncoding], @"invalid split");
            [all appendString:[text substringFromIndex:NSMaxRange([text rangeOfString:@"）"])]];
        }
        NSCAssert(received.count > 1 && [all hasSuffix:longText.content], @"lost text");
        [received removeAllObjects];
        [event(@"123@chatroom", 9) enqueueForCurrentAccount];
        drain();
        pendingGroup(@[groupTitle(@"123@chatroom", @"123@chatroom", 0),
                       groupTitle(@"123@chatroom", @"   ", 0),
                       groupTitle(@"123@chatroom", @"新群名", 1),
                       groupTitle(@"123@chatroom", @"旧群名", 60),
                       groupTitle(@"999@chatroom", @"另一个群", 0)]);
        drain();
        NSCAssert(received.count == 1 && [received.lastObject containsString:@"新群名 123@chatroom"] &&
                  [received.lastObject containsString:@"撤回人：小李"], @"wrong notification title or actor");
        [event(@"456@chatroom", 10) enqueueForCurrentAccount];
        drain();
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.2]];
        pendingGroup(@[]);
        drain();
        NSCAssert(received.count == 2 && [received.lastObject containsString:@"456@chatroom"],
                  @"timeout must forward once even if the notification response is late");
        YMRevokeForward *outgoing = event(@"456@chatroom", 11);
        outgoing.fromUser = current;
        outgoing.toUser = outgoing.session;
        outgoing.replacement = @"群管理員「小張」撤回了你的訊息";
        [outgoing enqueueForCurrentAccount];
        drain();
        pendingGroup(@[]);
        drain();
        NSCAssert(received.count == 3 && [received.lastObject containsString:@"撤回人：小張\n"] &&
                  [received.lastObject containsString:@"原发送者：我\n"] &&
                  [received.lastObject containsString:outgoing.replacement], @"admin recalled local message");
        YMRevokeForward *unknown = event(@"456@chatroom", 12);
        unknown.replacement = @"";
        unknown.content = @"wxid_friend:\n原文";
        [unknown enqueueForCurrentAccount];
        drain();
        pendingGroup(@[]);
        drain();
        NSCAssert(received.count == 4 && [received.lastObject containsString:@"撤回人：微信未提供"] &&
                  [received.lastObject containsString:@"原发送者：wxid_friend\n"] &&
                  [received.lastObject hasSuffix:@"内容：原文"], @"unknown actor must stay unknown");
        for (NSNumber *type in @[@10000, @10002]) {
            YMRevokeForward *system = event(@"wxid_friend", type.unsignedLongLongValue);
            system.type = type.unsignedIntValue;
            [system enqueueForCurrentAccount];
        }
        drain();
        NSCAssert(received.count == 4, @"system messages must stay local");
        YMRevokeForward *afterLogout = event(@"wxid_friend", 13);
        [afterLogout enqueueForCurrentAccount];
        current = nil;
        drain();
        current = @"wxid_test_me";
        drain();
        NSCAssert(received.count == 4, @"system messages and logout");
        [received removeAllObjects];
        __block NSUInteger mediaCount = 0;
        YMRevokeForward *image = event(@"wxid_friend", 200);
        image.type = 3;
        image.content = @"<msg><img aeskey='private'/></msg>";
        image.submitMedia = ^BOOL{
            NSCAssert([NSThread isMainThread] && received.count == 1 &&
                      [received.lastObject containsString:@"撤回人：小李"] &&
                      [received.lastObject hasSuffix:@"[图片]"] &&
                      ![received.lastObject containsString:@"private"], @"caption before image");
            mediaCount++;
            return YES;
        };
        [image enqueueForCurrentAccount];
        [image enqueueForCurrentAccount];
        drain();
        NSCAssert(mediaCount == 1 && received.count == 1 && !image.submitMedia, @"exactly one photo");
        YMRevokeForward *sticker = event(@"123@chatroom", 201);
        sticker.type = 47;
        sticker.content = @"wxid_sender:\n<msg><emoji md5='private'/></msg>";
        sticker.submitMedia = ^BOOL{
            NSCAssert([received.lastObject containsString:@"工作群 123@chatroom"] &&
                      [received.lastObject hasSuffix:@"[表情]"], @"caption before sticker");
            mediaCount++;
            return YES;
        };
        [sticker enqueueForCurrentAccount];
        drain();
        pendingGroup(@[groupTitle(@"123@chatroom", @"工作群", 0)]);
        drain();
        pendingGroup(@[]);
        drain();
        NSCAssert(mediaCount == 2 && received.count == 2, @"exactly one group sticker");

        YMRevokeMediaSubmission unexpected = ^BOOL{ mediaCount++; return YES; };
        YMRevokeForward *selfMessage = event(current, 202);
        selfMessage.type = 3;
        selfMessage.submitMedia = unexpected;
        [selfMessage enqueueForCurrentAccount];
        YMRevokeForward *notMedia = event(@"wxid_friend", 203);
        notMedia.submitMedia = unexpected;
        [notMedia enqueueForCurrentAccount];
        YMRevokeForward *copyFailed = event(@"wxid_friend", 204);
        copyFailed.type = 3;
        [copyFailed enqueueForCurrentAccount];
        drain();
        NSCAssert(mediaCount == 2 && received.count == 4 && [received.lastObject hasSuffix:@"[图片]"],
                  @"self loop, type filter and caption fallback");
        YMRevokeForward *switching = event(@"wxid_friend", 205);
        switching.type = 47;
        switching.submitMedia = unexpected;
        switchAfterText = YES;
        [switching enqueueForCurrentAccount];
        drain();
        switchAfterText = NO;
        current = @"wxid_test_me";
        NSCAssert(mediaCount == 2 && received.count == 5, @"account changed between caption and media");

        uint64_t testID = 1000;
        for (NSArray *sample in @[
            @[@34, @"<msg><voicemsg voicelength='2500' voiceurl='private'/></msg>", @"[语音]\n2.5 秒"],
            @[@43, @"<msg><videomsg playlength='12' aeskey='private'/></msg>", @"[视频]\n12.0 秒"],
            @[@62, @"<msg><videomsg playlength='3'/></msg>", @"[小视频]\n3.0 秒"],
            @[@42, @"<msg nickname='小明' username='private'/>", @"[名片]\n小明"],
            @[@48, @"<msg><location poiname='公园' label='西门'/></msg>", @"[位置]\n公园\n西门"],
            @[@49, @"<appmsg><type>6</type><title>音频.m4a</title></appmsg>", @"[文件]\n音频.m4a"],
            @[@49, @"<appmsg><type>5</type><title>文章</title></appmsg>", @"[链接]\n文章"],
            @[@49, @"<appmsg><type>36</type><title>预约</title></appmsg>", @"[小程序]\n预约"],
            @[@49, @"<appmsg><type>19</type><title>讨论</title></appmsg>", @"[聊天记录]\n讨论"],
            @[@49, @"<appmsg><type>3</type><title>歌曲</title><dataurl>private</dataurl></appmsg>", @"[音乐]\n歌曲"],
            @[@49, @"<appmsg><type>92</type><title>歌曲</title></appmsg>", @"[音乐]\n歌曲"],
            @[@49, (@"<appmsg><type>51</type><finderFeed><nickname>频道</nickname><desc>内容</desc>"
                     "<mediaList><url>private</url></mediaList></finderFeed></appmsg>"), @"[视频号]\n频道\n内容"],
            @[@49, @"<appmsg><type>63</type><finderLive><nickname>主播</nickname></finderLive></appmsg>",
                    @"[视频号直播]\n主播"]
        ]) {
            YMRevokeForward *item = event(@"123@chatroom", testID++);
            item.type = [sample[0] unsignedIntValue];
            item.content = [@"wxid_sender:\n" stringByAppendingString:sample[1]];
            NSUInteger before = mediaCount;
            NSUInteger captions = received.count;
            item.submitMedia = ^BOOL{
                NSCAssert([received.lastObject containsString:@"群聊：工作群 123@chatroom"] &&
                          [received.lastObject hasSuffix:sample[2]] &&
                          ![received.lastObject containsString:@"private"], @"safe caption before attachment");
                mediaCount++;
                return YES;
            };
            [item enqueueForCurrentAccount];
            [item enqueueForCurrentAccount];
            drain();
            pendingGroup(@[groupTitle(@"123@chatroom", @"工作群", 0)]);
            drain();
            NSCAssert(mediaCount == before + 1 && received.count == captions + 1, @"one attachment per event");
        }
        [received removeAllObjects];
        NSUInteger notices = notificationCount;
        NSUInteger lookups = lookupCount;
        roomNames = @{@"111@chatroom": @"  项目群  ", @"222@im.chatroom": @"工作群"};
        YMRevokeForward *local = event(@"111@chatroom", testID++);
        local.fromUser = current;
        local.toUser = local.session;
        local.replacement = @"你撤回了一条消息";
        [local enqueueForCurrentAccount];
        [local enqueueForCurrentAccount];
        drain();
        NSCAssert(received.count == 1 && lookupCount == lookups + 1 && notificationCount == notices &&
                  [received.lastObject containsString:@"群聊：项目群 111@chatroom\n"] &&
                  [received.lastObject containsString:@"原发送者：我\n"], @"own recall without notifications");
        roomNames = @{@"111@chatroom": @"新群名\n👩‍💻", @"222@im.chatroom": @"工作群"};
        [event(@"111@chatroom", testID++) enqueueForCurrentAccount];
        YMRevokeForward *im = event(@"222@im.chatroom", testID++);
        im.type = 3;
        im.submitMedia = ^BOOL{
            NSCAssert([received.lastObject containsString:@"群聊：工作群 222@im.chatroom\n"],
                      @"group name before media submission");
            mediaCount++;
            return YES;
        };
        NSUInteger beforeMedia = mediaCount;
        [im enqueueForCurrentAccount];
        drain();
        NSCAssert(received.count == 3 && lookupCount == lookups + 3 && notificationCount == notices &&
                  mediaCount == beforeMedia + 1 &&
                  [received[1] containsString:@"群聊：新群名 👩‍💻 111@chatroom\n"], @"fresh name by exact session");
        roomNames = @{@"111@chatroom": @"111@chatroom"};
        [event(@"111@chatroom", testID++) enqueueForCurrentAccount];
        drain();
        NSCAssert(notificationCount == notices + 1, @"ignore ID as a native title");
        pendingGroup(@[groupTitle(@"111@chatroom", @"通知群名", 1)]);
        drain();
        NSCAssert([received.lastObject containsString:@"群聊：通知群名 111@chatroom\n"], @"notification fallback");
        roomNames = @{@"111@chatroom": @" \n "};
        [event(@"111@chatroom", testID++) enqueueForCurrentAccount];
        drain();
        pendingGroup(@[]);
        drain();
        NSCAssert(received.count == 5 && [received.lastObject containsString:@"群聊：111@chatroom\n"],
                  @"no cache or notification still forwards once with ID");
        [YMRevokeForward setEnabled:NO];
        puts("RevokeForwardTests passed");
    }
    return 0;
}
