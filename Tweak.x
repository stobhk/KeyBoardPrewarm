#import <UIKit/UIKit.h>
#import "KPWShared.h"

// 预热时间轴：SpringBoard 起来后 KPWPreheatStartDelay 秒开始，0.2s 后请求第一响应者，
// 1.2s 时若键盘还没出现再要一次，KPWPreheatHoldTime 秒采集证据并收起
static const NSTimeInterval kKPWFocusDelay = 0.2;
static const NSTimeInterval kKPWRetryTime = 1.2;

@interface KPWPreheat : NSObject
@property (nonatomic, strong) UIWindow *prewarmWindow;
@property (nonatomic, strong) UITextField *prewarmField;
@property (nonatomic, assign) NSInteger retries;
+ (instancetype)shared;
- (void)schedule;
@end

@implementation KPWPreheat

+ (instancetype)shared
{
    static KPWPreheat *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [KPWPreheat new]; });
    return instance;
}

- (void)schedule
{
    KPWLog(@"[schedule] %.1fs 后开始尝试预热", KPWPreheatStartDelay);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(KPWPreheatStartDelay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self begin];
    });
}

- (UIWindowScene *)activeScene
{
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]] &&
            scene.activationState == UISceneActivationStateForegroundActive) {
            return (UIWindowScene *)scene;
        }
    }
    return nil;
}

// 日志用：当前所有场景及激活状态
- (NSString *)sceneSummary
{
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        [parts addObject:[NSString stringWithFormat:@"%@(state=%ld)",
                          NSStringFromClass(scene.class), (long)scene.activationState]];
    }
    return parts.count ? [parts componentsJoinedByString:@", "] : @"无";
}

- (void)begin
{
    if (self.prewarmWindow) return;

    BOOL enabled = KPWPreheatEnabled();
    NSString *bundleID = KPWSelectedKeyboardBundleID();
    KPWLog(@"[begin] retry=%ld enabled=%d selected=%@ scenes=%@",
           (long)self.retries, enabled, bundleID ?: @"(nil)", [self sceneSummary]);

    if (!enabled) {
        KPWLog(@"[begin] 开关关闭，本次不预热");
        return;
    }
    if (!bundleID.length) {
        KPWLog(@"[begin] 未选择输入法，本次不预热");
        return;
    }

    UIWindowScene *scene = [self activeScene];
    if (!scene) {
        if (self.retries++ < KPWPreheatMaxSceneRetries) {
            KPWLog(@"[begin] 没有前台活跃场景，1s 后重试（%ld/%ld）",
                   (long)self.retries, (long)KPWPreheatMaxSceneRetries);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ [self begin]; });
        } else {
            // 一直没拿到可用场景，预热实际没跑起来
            KPWLog(@"[begin] 重试 %ld 次仍无前台场景，预热未执行", (long)KPWPreheatMaxSceneRetries);
            KPWRecordPreheatResult(bundleID, KPWCurrentInputModeIdentifier(), NO, NO, NO);
        }
        return;
    }

    // 真实结果的三项证据：输入模式是否切到目标键盘、键盘是否真的弹出、扩展进程是否被拉起
    __block BOOL keyboardShown = NO;
    id keyboardObserver =
        [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardDidShowNotification
                                                         object:nil
                                                          queue:[NSOperationQueue mainQueue]
                                                     usingBlock:^(__unused NSNotification *note) {
        keyboardShown = YES;
        KPWLog(@"[keyboard] 收到 UIKeyboardDidShowNotification");
    }];

    // 先把输入模式切到目标键盘，再靠第一响应者让系统按正常流程拉起扩展
    NSString *modeBefore = KPWCurrentInputModeIdentifier();
    BOOL forced = KPWForceInputMode(bundleID);
    NSString *modeAfter = KPWCurrentInputModeIdentifier();
    if (![modeAfter hasPrefix:bundleID]) {
        // 场景刚就绪时偶发切不过去，补一次
        KPWLog(@"[mode] 首次切换未生效（forced=%d），再试一次", forced);
        forced = KPWForceInputMode(bundleID);
        modeAfter = KPWCurrentInputModeIdentifier();
    }
    KPWLog(@"[mode] UIKeyboardInputModeController=%@ forced=%d 切换前=%@ 切换后=%@ target=%@",
           NSClassFromString(@"UIKeyboardInputModeController") ? @"存在" : @"缺失", forced,
           modeBefore ?: @"(nil)", modeAfter ?: @"(nil)", bundleID);

    UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
    window.frame = scene.coordinateSpace.bounds;
    // 用较高的层级并让它成为 key window，否则系统常常不理会这个窗口里的键盘请求
    window.windowLevel = UIWindowLevelAlert - 1;
    window.backgroundColor = UIColor.clearColor;

    UIViewController *root = [[UIViewController alloc] init];
    root.view.backgroundColor = UIColor.clearColor;

    // 窗口/输入框必须真正可见（alpha 太小会被系统判为不可见而不弹键盘），靠透明背景隐藏
    UITextField *field = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 1, 1)];
    field.textColor = UIColor.clearColor;
    field.tintColor = UIColor.clearColor;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    [root.view addSubview:field];

    window.rootViewController = root;
    self.prewarmWindow = window;
    self.prewarmField = field;
    [window makeKeyAndVisible];
    // 预热窗口不参与触摸，避免这段高层级窗口挡住桌面操作
    root.view.userInteractionEnabled = NO;

    KPWLog(@"[window] 预热窗口已显示 level=%.0f applicationState=%ld，0.2s 后请求第一响应者",
           window.windowLevel, (long)UIApplication.sharedApplication.applicationState);

    // 窗口刚上屏时立刻 becomeFirstResponder 会被系统忽略，稍等再请求
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kKPWFocusDelay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        BOOL ok = [field becomeFirstResponder];
        KPWLog(@"[window] becomeFirstResponder=%d isFirstResponder=%d keyboardShown=%d",
               ok, field.isFirstResponder, keyboardShown);
    });

    // 键盘迟迟没出来就再要一次第一响应者，避免一次失败就整轮白跑
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kKPWRetryTime * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (keyboardShown) return;
        KPWLog(@"[window] 1.2s 内键盘未出现，重新请求第一响应者");
        [field resignFirstResponder];
        BOOL ok = [field becomeFirstResponder];
        KPWLog(@"[window] 重试 becomeFirstResponder=%d isFirstResponder=%d", ok, field.isFirstResponder);
    });

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(KPWPreheatHoldTime * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        // 收起前采集真实证据：此刻键盘应当在显示，扩展进程应当已存在
        NSString *inputMode = KPWCurrentInputModeIdentifier();
        BOOL modeSwitched = [inputMode hasPrefix:bundleID];
        if (!modeSwitched) {
            // 键盘已经弹出却没换到目标键盘，补切一次再重新取证
            KPWLog(@"[evidence] 键盘弹出时输入模式仍非目标（%@），补切一次", inputMode ?: @"(nil)");
            KPWForceInputMode(bundleID);
            inputMode = KPWCurrentInputModeIdentifier();
            modeSwitched = [inputMode hasPrefix:bundleID];
        }

        NSString *executable = KPWExtensionExecutableName(bundleID);
        BOOL extensionRunning = (executable.length && KPWIsProcessRunning(executable)) ||
                                KPWIsProcessRunning(bundleID);
        KPWLog(@"[evidence] keyboardShown=%d inputMode=%@ extensionExecutable=%@ extensionRunning=%d",
               keyboardShown, inputMode ?: @"(nil)", executable ?: @"(nil)", extensionRunning);

        [[NSNotificationCenter defaultCenter] removeObserver:keyboardObserver];
        KPWRecordPreheatResult(bundleID, inputMode, modeSwitched, keyboardShown, extensionRunning);

        [field resignFirstResponder];
        window.hidden = YES;
        // 稍后再释放，尽量让扩展进程留在内存里
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            self.prewarmWindow = nil;
            self.prewarmField = nil;
        });
    });
}

@end

%ctor
{
    @autoreleasepool {
        KPWLog(@"[ctor] tweak 已注入，enabled=%d selected=%@ log=%@",
               KPWPreheatEnabled(), KPWSelectedKeyboardBundleID() ?: @"(nil)", KPWLogFilePath());
        if (KPWPreheatEnabled()) {
            [[KPWPreheat shared] schedule];
        } else {
            KPWLog(@"[ctor] 开关关闭，跳过预热调度");
        }
    }
}
