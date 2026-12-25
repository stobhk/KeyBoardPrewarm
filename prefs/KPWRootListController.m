#import <UIKit/UIKit.h>
#import <Preferences/PSViewController.h>
#import <Preferences/PSSpecifier.h>
#import "KPWKeyboardListController.h"
#import "KPWShared.h"

@interface KPWRootListController : PSViewController <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@end

static NSString *KPWFormattedDate(NSDate *date)
{
    static NSDateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    });
    return [formatter stringFromDate:date];
}

// 状态详情全部取自 tweak 预热时写下的真实记录
static NSString *KPWPreheatDetailText(NSDictionary *result)
{
    // tweak 与设置页沙盒不同，日志目录以 tweak 实际写入的路径为准
    NSString *logPath = KPWLoggedLogPath() ?: KPWLogFilePath();

    if (!result) {
        return [NSString stringWithFormat:
            @"还没有预热记录：注销或重启 SpringBoard 后，tweak 会真实预热一次并把结果写回这里。\n日志：%@",
            logPath];
    }

    NSString *bundleID = [result[@"BundleID"] isKindOfClass:[NSString class]] ? result[@"BundleID"] : nil;
    NSString *name = bundleID.length ? KPWDisplayNameForKeyboards(bundleID) : nil;
    if (!name.length) name = bundleID.length ? bundleID : @"未知输入法";

    NSDate *time = [result[@"Time"] isKindOfClass:[NSDate class]] ? result[@"Time"] : nil;
    NSString *note = [result[@"Note"] isKindOfClass:[NSString class]] ? result[@"Note"] : nil;

    NSMutableString *text = [NSMutableString stringWithFormat:
        @"输入法：%@\n时间：%@\n输入模式：%@　键盘：%@　扩展进程：%@\n日志：%@\n"
         "（记录来自上次真实预热；开关关闭或未选择输入法时不会刷新）",
        name,
        time ? KPWFormattedDate(time) : @"未知",
        [result[@"ModeSwitched"] boolValue] ? @"已切换" : @"未切换",
        [result[@"KeyboardShown"] boolValue] ? @"已弹出" : @"未弹出",
        [result[@"ExtensionRunning"] boolValue] ? @"已拉起" : @"未检测到",
        logPath];

    if (![result[@"Success"] boolValue] && note.length) {
        [text insertString:[NSString stringWithFormat:@"原因：%@\n", note] atIndex:0];
    }
    return text;
}

@implementation KPWRootListController

- (void)viewDidLoad
{
    [super viewDidLoad];
    KPWLog(@"[prefs] root viewDidLoad");

    self.title = @"键盘预热";
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"cell"];
    [self.view addSubview:self.tableView];

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"注销"
                                         style:UIBarButtonItemStyleDone
                                        target:self
                                        action:@selector(respring)];

    // 版本号固定在页面最底部，不随列表内容滚动
    UILabel *versionLabel = [self makeVersionLabel];
    [self.view addSubview:versionLabel];

    [NSLayoutConstraint activateConstraints:@[
        [self.tableView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:versionLabel.topAnchor],
        [versionLabel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
        [versionLabel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
        [versionLabel.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-8],
    ]];
}

#pragma mark - 版本号

// 直接取本 bundle Info.plist 的版本（打包时自动与 control 同步），避免在代码里再写一份
- (UILabel *)makeVersionLabel
{
    NSString *version = [[NSBundle bundleForClass:[self class]] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = [NSString stringWithFormat:@"版本号：%@", version];
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    label.textColor = [UIColor secondaryLabelColor];
    label.textAlignment = NSTextAlignmentCenter;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    return label;
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

#pragma mark - 兼容 PL 按 PSListController 协议的调用

- (void)setSpecifiers:(id)specifiers
{
}

- (NSArray *)specifiers
{
    return @[];
}

- (void)reloadSpecifiers
{
}

#pragma mark - 数据

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return 3;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    if (section == 0) {
        return [NSString stringWithFormat:
            @"注销或重启 SpringBoard 后约 %.0f 秒自动唤起所选输入法一次，预热约 %.0f 秒后结束"
             "（若一时拿不到前台场景，会每秒重试，最多 %.0f 次），使其在第一次点输入框前就完成加载。"
             "修改开关后需注销一次生效。",
            KPWPreheatStartDelay, KPWPreheatHoldTime, (double)KPWPreheatMaxSceneRetries];
    }
    if (section == 1) {
        return @"只可勾选一个输入法，列表来自系统已安装的第三方键盘扩展。";
    }
    return KPWPreheatDetailText(KPWLastPreheatResult());
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell" forIndexPath:indexPath];

    UIListContentConfiguration *content = [UIListContentConfiguration valueCellConfiguration];
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;

    if (indexPath.section == 0) {
        content.text = @"启动预热";
        UISwitch *toggle = [[UISwitch alloc] init];
        toggle.on = KPWPreheatEnabled();
        [toggle addTarget:self action:@selector(preheatChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
    } else if (indexPath.section == 1) {
        content.text = @"预热输入法";
        NSString *bundleID = KPWSelectedKeyboardBundleID();
        content.secondaryText = bundleID.length ? (KPWDisplayNameForKeyboards(bundleID) ?: bundleID) : @"未选择";
        content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else {
        NSDictionary *result = KPWLastPreheatResult();
        content.text = @"实际预热状态";
        if (result) {
            BOOL success = [result[@"Success"] boolValue];
            content.secondaryText = success ? @"成功" : @"失败";
            content.secondaryTextProperties.color = success ? [UIColor systemGreenColor] : [UIColor systemRedColor];
        } else {
            content.secondaryText = @"暂无记录";
            content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
        }
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }

    cell.contentConfiguration = content;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1) {
        [self.navigationController pushViewController:[[KPWKeyboardListController alloc] init] animated:YES];
    }
}

- (void)preheatChanged:(UISwitch *)sender
{
    KPWSetPreheatEnabled(sender.isOn);
}

- (void)respring
{
    KPWRespring();
}

@end
