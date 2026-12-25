# KeyboardPrewarm

## 1. 这个包是做什么的，怎么用

**解决的问题**：注销（respring）或重启 SpringBoard 之后，第三方输入法的键盘扩展进程已经被杀掉。此时第一次点输入框，系统要现场冷启动这个扩展，常出现键盘半天弹不出来、先闪一下系统键盘、或弹出空白键盘的情况。

**做法**：`KeyboardPrewarm` 是一个注入 SpringBoard 的 tweak。SpringBoard 起来 3 秒后，它在当前前台场景上放一个用户看不见（透明、不可交互）的高层级窗口，里面放一个 1×1 的隐藏输入框并让它成为第一响应者，同时用私有 `UIKeyboardInputModeController` 把输入模式切到你选定的第三方输入法，从而让系统按正常流程把这个键盘扩展提前拉起。保持 2.5 秒后收起，扩展进程仍留在内存里——等你真正去点输入框时，键盘已经预热完毕。若此时还没有前台可用场景，会每秒重试，最多 10 次。

**使用步骤**：

1. 安装 `com.stobhk.keyboardprewarm` 的 deb（Sileo / Filza / `dpkg -i` 均可），装完注销一次。要求 iOS 15.0+，rootless 或 roothide 环境，依赖 `mobilesubstrate` 与 `preferenceloader`。
2. 打开「设置 → 键盘预热」：
   - 打开「启动预热」开关；
   - 进入「预热输入法」，从系统已安装的第三方键盘扩展里选中一个（只能选一个）；
   - 点右上角「注销」，让开关与选择生效。
3. 注销后约 3 秒 tweak 会自动预热一次。回到设置页看「实际预热状态」：`成功` 代表键盘扩展进程已拉起（或输入模式已切换且键盘确实弹出），`失败` 时下方会列出三项证据（输入模式是否切换、键盘是否弹出、扩展进程是否拉起）和日志路径。
4. 需要更细的排查时，在设备上（root 或 mobile 身份）运行诊断脚本：

```sh
kpw-diagnose        # 环境 + 偏好 + 预热记录 + 关键日志行
kpw-diagnose -q     # 只看结论
```

日志与结果快照默认写在 `/var/mobile/Library/KeyboardPrewarm/`（`kpw.log`、`last-result.txt`）；若该目录不可写，会自动退到 SpringBoard 容器内的 `Library/Caches/KeyboardPrewarm`、`/var/mobile/Library/Logs/KeyboardPrewarm` 或 `/tmp/KeyboardPrewarm`。

## 2. 编译 rootless 与 roothide 双包

### 准备环境（macOS）

一次编译要产出两种布局，因此需要两套 Theos：rootless 用官方 Theos，roothide 用 roothide 分支的 Theos。

```sh
# Xcode 命令行工具（提供 clang / SDK）
xcode-select --install

# 打包依赖（ldid 签名、dpkg-deb、fakeroot；xz 用于查看 deb 内容）
brew install ldid dpkg fakeroot xz

# 两套 Theos
git clone --recursive https://github.com/theos/theos.git "$HOME/theos"
git clone --recursive https://github.com/roothide/theos.git "$HOME/theos-roothide"
```

若 Theos 不在默认位置，用 `THEOS_ROOTLESS` / `THEOS_ROOTHIDE` 指定。

### 一键出双包（推荐）

在工程根目录执行：

```sh
cd /path/to/KeyBoardPrewarm
./build.sh
```

脚本会先把 `control` 的 patch 版本号加一（并同步 `prefs/Resources/Info.plist`），再依次用两套 Theos 各执行一次 `make clean` + `make package`，最后列出产物：

| 产物 | 布局 | Architecture |
| --- | --- | --- |
| `packages/com.stobhk.keyboardprewarm_<版本>_iphoneos-arm64.deb` | rootless（文件装在 `/var/jb` 下） | `iphoneos-arm64` |
| `packages/com.stobhk.keyboardprewarm_<版本>_iphoneos-arm64e.deb` | roothide（文件装在 jbroot 根下） | `iphoneos-arm64e` |

注意：`build.sh` 每次运行都会升版本号，所以两个产物版本号一致、且是本次新版本；想固定版本号就改用手动分步。

### 手动分步（想自己控制版本号时）

`Makefile` 里默认 `THEOS_PACKAGE_SCHEME = rootless`，所以构建 roothide 时必须显式传 `THEOS_PACKAGE_SCHEME`，且切换 Theos 前一定要 `make clean`。

rootless：

```sh
cd /path/to/KeyBoardPrewarm
export THEOS="$HOME/theos"
make clean
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless
```

roothide：

```sh
cd /path/to/KeyBoardPrewarm
export THEOS="$HOME/theos-roothide"
make clean
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide
```

两次执行后 `packages/` 下同时存在 `..._iphoneos-arm64.deb`（rootless）与 `..._iphoneos-arm64e.deb`（roothide），按目标设备环境装对应的那个即可。`FINALPACKAGE=1` 会开启 strip 与 `-O2`，正式发布必须带上。

打包前 Makefile 会校验 `control` 的 `Version` 与 `prefs/Resources/Info.plist` 的 `CFBundleShortVersionString` 一致，不一致会直接报错；手动改版本时两处都要改（`build.sh` 会自动同步）。

### 验证产物布局

```sh
# rootless：应看到 var/jb/ 前缀
ar p packages/*_iphoneos-arm64.deb data.tar.lzma | xz -dc | tar -tf - | head

# roothide：应直接从 Library/ 开始，没有 var/jb 前缀
ar p packages/*_iphoneos-arm64e.deb data.tar.lzma | xz -dc | tar -tf - | head
```
