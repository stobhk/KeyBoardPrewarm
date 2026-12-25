#import "KPWKeyboardListController.h"
#import "KPWShared.h"

@interface KPWKeyboardListController ()
@property (nonatomic, strong) NSArray<KPWKeyboardInfo *> *keyboards;
@end

@implementation KPWKeyboardListController

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"第三方输入法";
    self.keyboards = KPWInstalledKeyboards();
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"cell"];
}

#pragma mark - UITableViewDataSource

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return self.keyboards.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell" forIndexPath:indexPath];
    KPWKeyboardInfo *info = self.keyboards[indexPath.row];
    UIListContentConfiguration *content = [UIListContentConfiguration cellConfiguration];
    content.text = info.displayName;
    content.secondaryText = info.bundleID;
    content.secondaryTextProperties.color = UIColor.secondaryLabelColor;
    content.secondaryTextProperties.font = [UIFont systemFontOfSize:11];
    cell.contentConfiguration = content;
    cell.accessoryType = [info.bundleID isEqualToString:KPWSelectedKeyboardBundleID() ?: @""]
        ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    return self.keyboards.count ? @"只能选择一个输入法。切换后需要注销一次才会按新选择预热。"
                                 : @"未发现第三方键盘扩展，请先在系统设置中安装并启用第三方输入法。";
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    KPWSetSelectedKeyboardBundleID(self.keyboards[indexPath.row].bundleID);
    [tableView reloadData];
    [self.navigationController popViewControllerAnimated:YES];
}

@end
