#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface KPWKeyboardInfo : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *extensionPath;
@end

/// 枚举系统中所有第三方键盘扩展（NSExtensionPointIdentifier == com.apple.keyboard-service）
FOUNDATION_EXPORT NSArray<KPWKeyboardInfo *> *KPWInstalledKeyboards(void);

/// 按 bundle id 查显示名，找不到返回 nil
FOUNDATION_EXPORT NSString *_Nullable KPWDisplayNameForKeyboards(NSString *bundleID);

FOUNDATION_EXPORT BOOL KPWPreheatEnabled(void);
FOUNDATION_EXPORT void KPWSetPreheatEnabled(BOOL enabled);
FOUNDATION_EXPORT NSString *_Nullable KPWSelectedKeyboardBundleID(void);
FOUNDATION_EXPORT void KPWSetSelectedKeyboardBundleID(NSString *_Nullable bundleID);

/// 把当前输入模式切到指定第三方键盘（尽力而为，依赖私有 UIKeyboardInputModeController）。
/// 返回值表示是否成功下发了切换/加载请求
FOUNDATION_EXPORT BOOL KPWForceInputMode(NSString *bundleID);

/// 当前输入模式 identifier，用于判断是否真的切到了目标键盘
FOUNDATION_EXPORT NSString *_Nullable KPWCurrentInputModeIdentifier(void);

/// 键盘扩展的可执行文件名（在扩展 Info.plist 里读 CFBundleExecutable）
FOUNDATION_EXPORT NSString *_Nullable KPWExtensionExecutableName(NSString *bundleID);

/// 进程列表里是否存在该名字的进程（p_comm 最长 16 字节，比较时取较短一方）
FOUNDATION_EXPORT BOOL KPWIsProcessRunning(NSString *name);

/// 记录一次真实预热结果：inputMode 预热后的输入模式 identifier，
/// modeSwitched 是否切到目标输入模式，keyboardShown 键盘是否真的弹出，
/// extensionRunning 目标键盘扩展进程是否被拉起，note 给设置页看的失败原因。
/// 成功 = extensionRunning || (modeSwitched && keyboardShown)
FOUNDATION_EXPORT void KPWRecordPreheatResult(NSString *bundleID, NSString *_Nullable inputMode,
                                              BOOL modeSwitched, BOOL keyboardShown,
                                              BOOL extensionRunning, NSString *_Nullable note);

/// 读取上次真实预热记录（由 tweak 预热时写入），没有记录返回 nil
FOUNDATION_EXPORT NSDictionary *_Nullable KPWLastPreheatResult(void);

/// 追加一行带时间戳的日志（同时 NSLog），写入实际可写的目录（见 KPWDataDirectory）
FOUNDATION_EXPORT void KPWLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
/// 实际选中的可写目录：SpringBoard 沙盒不一定允许创建 /var/mobile/Library/KeyboardPrewarm，
/// 会按候选目录依次探测，取第一个可写的
FOUNDATION_EXPORT NSString *KPWDataDirectory(void);
FOUNDATION_EXPORT NSString *KPWLogFilePath(void);
/// 预热结果的纯文本快照，设备端诊断脚本直接读它
FOUNDATION_EXPORT NSString *KPWResultFilePath(void);
/// tweak 实际写日志用的路径（存在偏好里，设置页与脚本用它定位文件）；没有记录返回 nil
FOUNDATION_EXPORT NSString *_Nullable KPWLoggedLogPath(void);

/// 注销（重启 SpringBoard）
FOUNDATION_EXPORT void KPWRespring(void);

/// 预热时间轴（tweak 行为与设置页文案共用，避免两处数值不一致）
/// SpringBoard 起来后多久开始预热（秒）
FOUNDATION_EXPORT const NSTimeInterval KPWPreheatStartDelay;
/// 预热窗口保留多久（秒）
FOUNDATION_EXPORT const NSTimeInterval KPWPreheatHoldTime;
/// 找不到前台活跃场景时每秒重试一次，最多重试这么多次
FOUNDATION_EXPORT const NSInteger KPWPreheatMaxSceneRetries;

NS_ASSUME_NONNULL_END
