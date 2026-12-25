#import "KPWShared.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <sys/sysctl.h>
#import <sys/wait.h>
#import <spawn.h>
#import <signal.h>
#import <unistd.h>
#import <string.h>

extern char **environ;

static NSString *const kKPWDomain = @"com.stobhk.keyboardprewarm";
static NSString *const kKPWEnabledKey = @"Enabled";
static NSString *const kKPWKeyboardKey = @"KeyboardBundleID";
static NSString *const kKPWResultKey = @"LastPreheatResult";

// 预热时间轴，设置页文案直接引用这几个值
const NSTimeInterval KPWPreheatStartDelay = 3.0;
const NSTimeInterval KPWPreheatHoldTime = 2.5;
const NSInteger KPWPreheatMaxSceneRetries = 10;

static id _Nullable KPWReadPref(NSString *key);

@implementation KPWKeyboardInfo
@end

#pragma mark - 日志 / 诊断文件

// SpringBoard 的沙盒不一定允许在 /var/mobile/Library 下新建目录，这里按候选目录探测可写性。
// 其中 NSHomeDirectory() 是本进程自己的容器，一定可写，作为兜底。
NSString *KPWDataDirectory(void)
{
    static NSString *directory;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray<NSString *> *candidates = @[
            @"/var/mobile/Library/KeyboardPrewarm",
            [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/KeyboardPrewarm"],
            @"/var/mobile/Library/Logs/KeyboardPrewarm",
            @"/tmp/KeyboardPrewarm",
        ];

        for (NSString *candidate in candidates) {
            [fm createDirectoryAtPath:candidate withIntermediateDirectories:YES attributes:nil error:NULL];
            NSString *probe = [candidate stringByAppendingPathComponent:@".kpw_write_probe"];
            if ([@"ok" writeToFile:probe atomically:YES encoding:NSUTF8StringEncoding error:NULL]) {
                [fm removeItemAtPath:probe error:NULL];
                directory = candidate;
                break;
            }
        }
        if (!directory.length) directory = @"/tmp";
    });
    return directory;
}

NSString *KPWLogFilePath(void)
{
    return [KPWDataDirectory() stringByAppendingPathComponent:@"kpw.log"];
}

NSString *KPWResultFilePath(void)
{
    return [KPWDataDirectory() stringByAppendingPathComponent:@"last-result.txt"];
}

// 只有 SpringBoard 里的 tweak 才把日志路径写进偏好，
// 否则设置页进程（沙盒不同、目录选择可能不同）会把它覆盖成另一条路径
static BOOL KPWIsSpringBoardProcess(void)
{
    return [[[NSProcessInfo processInfo] processName] isEqualToString:@"SpringBoard"];
}

void KPWLog(NSString *format, ...)
{
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    NSLog(@"[KPW] %@", message);

    static NSDateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
    });

    NSString *path = KPWLogFilePath();
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:KPWDataDirectory() withIntermediateDirectories:YES attributes:nil error:NULL];

    // 简单轮转，避免无限增长
    if ([[fm attributesOfItemAtPath:path error:NULL] fileSize] > 256 * 1024) {
        [fm removeItemAtPath:path error:NULL];
    }
    if (![fm fileExistsAtPath:path]) [fm createFileAtPath:path contents:nil attributes:nil];

    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!handle) return;
    [handle seekToEndOfFile];
    [handle writeData:[[NSString stringWithFormat:@"[%@] %@\n",
                        [formatter stringFromDate:[NSDate date]], message]
                       dataUsingEncoding:NSUTF8StringEncoding]];
    [handle closeFile];

    // 把实际路径记进偏好，设置页与诊断脚本据此找文件
    static BOOL pathStored = NO;
    if (!pathStored && KPWIsSpringBoardProcess()) {
        pathStored = YES;
        CFPreferencesSetAppValue(CFSTR("LogFile"), (__bridge CFPropertyListRef)path,
                                 (__bridge CFStringRef)kKPWDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kKPWDomain);
    }
}

NSString *_Nullable KPWLoggedLogPath(void)
{
    CFPreferencesAppSynchronize((__bridge CFStringRef)kKPWDomain);
    id value = KPWReadPref(@"LogFile");
    return [value isKindOfClass:[NSString class]] && [value length] ? value : nil;
}


#pragma mark - 偏好

static NSString *KPWPrefsPlistPath(NSString *root)
{
    return [root stringByAppendingPathComponent:@"Library/Preferences/com.stobhk.keyboardprewarm.plist"];
}

static id _Nullable KPWReadPref(NSString *key)
{
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)kKPWDomain);
    if (value) return (__bridge_transfer id)value;

    // SpringBoard 与 Preferences 在某些越狱环境下 CFPreferences 域不一致，回退直接读 plist
    for (NSString *root in @[@"/var", @"/var/jb/var"]) {
        NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:KPWPrefsPlistPath(root)];
        if (dict[key]) return dict[key];
    }
    return nil;
}

static void KPWWritePref(NSString *key, id _Nullable value)
{
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, (__bridge CFStringRef)kKPWDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kKPWDomain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFSTR("com.stobhk.keyboardprewarm/changed"), NULL, NULL, true);
}

BOOL KPWPreheatEnabled(void)
{
    id value = KPWReadPref(kKPWEnabledKey);
    return value ? [value boolValue] : NO;
}

void KPWSetPreheatEnabled(BOOL enabled)
{
    KPWWritePref(kKPWEnabledKey, @(enabled));
}

NSString *_Nullable KPWSelectedKeyboardBundleID(void)
{
    id value = KPWReadPref(kKPWKeyboardKey);
    return [value isKindOfClass:[NSString class]] && [value length] ? value : nil;
}

void KPWSetSelectedKeyboardBundleID(NSString *_Nullable bundleID)
{
    KPWWritePref(kKPWKeyboardKey, bundleID.length ? bundleID : nil);
}

#pragma mark - 预热结果记录

void KPWRecordPreheatResult(NSString *bundleID, NSString *_Nullable inputMode, BOOL modeSwitched,
                            BOOL keyboardShown, BOOL extensionRunning, NSString *_Nullable note)
{
    if (!bundleID.length) return;

    // 扩展进程被拉起就说明预热目的已达到；否则必须同时确认输入模式切过去且键盘真的弹出
    BOOL success = extensionRunning || (modeSwitched && keyboardShown);
    NSDate *now = [NSDate date];

    NSDictionary *result = @{
        @"Time": now,
        @"BundleID": bundleID,
        @"InputMode": inputMode.length ? inputMode : @"",
        @"ModeSwitched": @(modeSwitched),
        @"KeyboardShown": @(keyboardShown),
        @"ExtensionRunning": @(extensionRunning),
        @"Success": @(success),
        @"Note": note.length ? note : @"",
    };
    KPWWritePref(kKPWResultKey, result);

    // 同时落一份纯文本快照，设备端诊断脚本无需解析 plist 即可读取
    static NSDateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    });

    NSString *text = [NSString stringWithFormat:
        @"# 最近一次真实预热结果\n"
         "time=%@\n"
         "bundle=%@\n"
         "inputMode=%@\n"
         "modeSwitched=%d\n"
         "keyboardShown=%d\n"
         "extensionRunning=%d\n"
         "success=%d\n"
         "note=%@\n",
        [formatter stringFromDate:now], bundleID, inputMode.length ? inputMode : @"(nil)",
        modeSwitched, keyboardShown, extensionRunning, success, note.length ? note : @"(nil)"];

    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:KPWDataDirectory() withIntermediateDirectories:YES attributes:nil error:NULL];
    [text writeToFile:KPWResultFilePath() atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    KPWLog(@"[result] success=%d modeSwitched=%d keyboardShown=%d extensionRunning=%d "
            "bundle=%@ inputMode=%@ note=%@",
           success, modeSwitched, keyboardShown, extensionRunning, bundleID,
           inputMode.length ? inputMode : @"(nil)", note.length ? note : @"(nil)");
}


NSDictionary *_Nullable KPWLastPreheatResult(void)
{
    // 结果由 SpringBoard 里的 tweak 写入，先 synchronize 让本进程读到最新落盘值
    CFPreferencesAppSynchronize((__bridge CFStringRef)kKPWDomain);
    id value = KPWReadPref(kKPWResultKey);
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

#pragma mark - 进程检测

BOOL KPWIsProcessRunning(NSString *name)
{
    const char *target = name.UTF8String;
    size_t targetLength = target ? strlen(target) : 0;
    if (!targetLength) return NO;

    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0) return NO;

    struct kinfo_proc *procs = malloc(size);
    if (!procs) return NO;
    if (sysctl(mib, 4, procs, &size, NULL, 0) != 0) { free(procs); return NO; }

    BOOL found = NO;
    size_t count = size / sizeof(struct kinfo_proc);
    for (size_t i = 0; i < count && !found; i++) {
        // p_comm 最多 16 字节，按较短一方做前缀比较
        size_t commLength = strnlen(procs[i].kp_proc.p_comm, sizeof(procs[i].kp_proc.p_comm));
        size_t length = MIN(commLength, targetLength);
        if (length > 0 && strncmp(procs[i].kp_proc.p_comm, target, length) == 0) found = YES;
    }
    free(procs);
    return found;
}

NSString *_Nullable KPWExtensionExecutableName(NSString *bundleID)
{
    for (KPWKeyboardInfo *info in KPWInstalledKeyboards()) {
        if (![info.bundleID isEqualToString:bundleID]) continue;

        NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:
            [info.extensionPath stringByAppendingPathComponent:@"Info.plist"]];
        NSString *executable = plist[@"CFBundleExecutable"];
        return [executable isKindOfClass:[NSString class]] && executable.length ? executable : nil;
    }
    return nil;
}

#pragma mark - 键盘枚举

static BOOL KPWIsKeyboardExtension(NSString *appexPath, NSString **outBundleID, NSString **outName)
{
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
        [appexPath stringByAppendingPathComponent:@"Info.plist"]];
    NSDictionary *ext = info[@"NSExtension"];
    if (![ext[@"NSExtensionPointIdentifier"] isEqualToString:@"com.apple.keyboard-service"]) return NO;

    NSString *bundleID = info[@"CFBundleIdentifier"];
    if (![bundleID isKindOfClass:[NSString class]] || !bundleID.length) return NO;
    if ([bundleID hasPrefix:@"com.apple."]) return NO;

    NSString *name = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"];
    if (![name isKindOfClass:[NSString class]] || !name.length) name = bundleID;
    if (outBundleID) *outBundleID = bundleID;
    if (outName) *outName = name;
    return YES;
}

NSArray<KPWKeyboardInfo *> *KPWInstalledKeyboards(void)
{
    NSMutableArray<KPWKeyboardInfo *> *result = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *root = @"/var/containers/Bundle/Application";

    for (NSString *uuid in [fm contentsOfDirectoryAtPath:root error:NULL]) {
        NSString *container = [root stringByAppendingPathComponent:uuid];
        for (NSString *app in [fm contentsOfDirectoryAtPath:container error:NULL]) {
            if (![app.pathExtension isEqualToString:@"app"]) continue;
            NSString *plugins = [[container stringByAppendingPathComponent:app] stringByAppendingPathComponent:@"PlugIns"];
            for (NSString *appex in [fm contentsOfDirectoryAtPath:plugins error:NULL]) {
                if (![appex.pathExtension isEqualToString:@"appex"]) continue;
                NSString *path = [plugins stringByAppendingPathComponent:appex];
                NSString *bundleID = nil, *name = nil;
                if (!KPWIsKeyboardExtension(path, &bundleID, &name)) continue;
                if ([seen containsObject:bundleID]) continue;
                [seen addObject:bundleID];

                KPWKeyboardInfo *info = [KPWKeyboardInfo new];
                info.bundleID = bundleID;
                info.displayName = name;
                info.extensionPath = path;
                [result addObject:info];
            }
        }
    }

    [result sortUsingComparator:^NSComparisonResult(KPWKeyboardInfo *a, KPWKeyboardInfo *b) {
        return [a.displayName localizedStandardCompare:b.displayName];
    }];
    return result;
}

NSString *_Nullable KPWDisplayNameForKeyboards(NSString *bundleID)
{
    for (KPWKeyboardInfo *info in KPWInstalledKeyboards()) {
        if ([info.bundleID isEqualToString:bundleID]) return info.displayName;
    }
    return nil;
}

#pragma mark - 切换输入模式

static id KPWSharedInputModeController(void)
{
    Class cls = objc_getClass("UIKeyboardInputModeController");
    if (!cls) return nil;
    SEL sel = @selector(sharedInputModeController);
    if ([cls respondsToSelector:sel]) return ((id (*)(id, SEL))objc_msgSend)(cls, sel);
    return nil;
}

NSString *_Nullable KPWCurrentInputModeIdentifier(void)
{
    id controller = KPWSharedInputModeController();
    if (!controller) return nil;

    for (NSString *name in @[@"currentInputMode", @"_currentInputMode"]) {
        SEL sel = NSSelectorFromString(name);
        if (![controller respondsToSelector:sel]) continue;

        id mode = ((id (*)(id, SEL))objc_msgSend)(controller, sel);
        NSString *identifier = [mode respondsToSelector:@selector(identifier)] ? [mode valueForKey:@"identifier"] : nil;
        if ([identifier isKindOfClass:[NSString class]] && identifier.length) return identifier;
    }
    return nil;
}

BOOL KPWForceInputMode(NSString *bundleID)
{
    id controller = KPWSharedInputModeController();
    if (!controller || !bundleID.length) return NO;

    NSArray *modes = nil;
    for (NSString *name in @[@"activeInputModes", @"enabledInputModes"]) {
        SEL sel = NSSelectorFromString(name);
        if (![controller respondsToSelector:sel]) continue;
        modes = ((id (*)(id, SEL))objc_msgSend)(controller, sel);
        if ([modes count]) break;
    }

    id exact = nil;
    NSMutableArray *candidates = [NSMutableArray array];
    for (id mode in modes) {
        NSString *identifier = [mode respondsToSelector:@selector(identifier)] ? [mode valueForKey:@"identifier"] : nil;
        if (![identifier isKindOfClass:[NSString class]] || !identifier.length) continue;
        if ([identifier isEqualToString:bundleID]) exact = mode;
        else if ([identifier hasPrefix:bundleID]) [candidates addObject:mode];
    }

    id target = exact;
    if (!target) {
        NSString *language = [[[NSLocale preferredLanguages] firstObject] componentsSeparatedByString:@"-"].firstObject.lowercaseString;
        for (id mode in candidates) {
            NSString *primary = [[mode valueForKey:@"primaryLanguage"] lowercaseString];
            NSString *identifier = [[mode valueForKey:@"identifier"] lowercaseString];
            if (language.length && ([primary hasPrefix:language] || [identifier containsString:language])) {
                target = mode;
                break;
            }
        }
    }
    if (!target) target = candidates.firstObject;
    if (!target) return NO;

    BOOL applied = NO;
    if ([controller respondsToSelector:@selector(setCurrentInputMode:)]) {
        ((void (*)(id, SEL, id))objc_msgSend)(controller, @selector(setCurrentInputMode:), target);
        applied = YES;
    } else if ([controller respondsToSelector:@selector(_setCurrentInputMode:)]) {
        ((void (*)(id, SEL, id))objc_msgSend)(controller, @selector(_setCurrentInputMode:), target);
        applied = YES;
    } else {
        [controller setValue:target forKey:@"currentInputMode"];
        applied = YES;
    }

    // 只改 controller 的 currentInputMode 有时不会让键盘实例换扩展，
    // 再通知 UIKeyboardImpl 以用户主动方式切换，让目标扩展被真正加载
    Class implClass = objc_getClass("UIKeyboardImpl");
    id impl = nil;
    if (implClass && [implClass respondsToSelector:@selector(sharedInstance)]) {
        impl = ((id (*)(id, SEL))objc_msgSend)(implClass, @selector(sharedInstance));
    }
    if (impl && [impl respondsToSelector:@selector(setKeyboardInputMode:userInitiated:)]) {
        ((void (*)(id, SEL, id, BOOL))objc_msgSend)(impl, @selector(setKeyboardInputMode:userInitiated:), target, YES);
    }
    return applied;
}


#pragma mark - 注销

static pid_t KPWSpringBoardPID(void)
{
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0) return 0;
    struct kinfo_proc *procs = malloc(size);
    if (!procs) return 0;
    if (sysctl(mib, 4, procs, &size, NULL, 0) != 0) { free(procs); return 0; }

    pid_t found = 0;
    size_t count = size / sizeof(struct kinfo_proc);
    for (size_t i = 0; i < count; i++) {
        if (strcmp(procs[i].kp_proc.p_comm, "SpringBoard") == 0) { found = procs[i].kp_proc.p_pid; break; }
    }
    free(procs);
    return found;
}

void KPWRespring(void)
{
    @try {
        // SpringBoard 与 Preferences 同为 mobile 用户，直接发信号即可，避免 FBSSystemService 的 ent 校验
        pid_t pid = KPWSpringBoardPID();
        if (pid > 0) {
            kill(pid, SIGKILL);
            return;
        }

        // 兜底：jbroot 里的 sbreload / killall
        const char *candidates[] = {
            "/usr/bin/sbreload", "/var/jb/usr/bin/sbreload",
            "/usr/bin/killall", "/var/jb/usr/bin/killall"
        };
        for (int i = 0; i < 4; i++) {
            const char *path = candidates[i];
            if (access(path, X_OK) != 0) continue;
            const char *argv[4] = {path, i < 2 ? NULL : "-9", i < 2 ? NULL : "SpringBoard", NULL};
            pid_t child = 0;
            if (posix_spawn(&child, path, NULL, NULL, (char *const *)argv, environ) == 0) {
                int status = 0;
                waitpid(child, &status, 0);
                return;
            }
        }
    } @catch (NSException *exception) {
    }
}
