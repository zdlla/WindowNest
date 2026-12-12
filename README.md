# 窗匣 WindowNest

macOS 原生窗口、应用与桌面文件夹入口，使用 SwiftUI/AppKit。文件全局查找由本机 Cardinal Rust helper 提供。当前审查版本：0.21.8。

**[下载最新正式版](https://github.com/zdlla/WindowNest/releases/latest)**

## 0.21.8 更新修复

修复中文应用包名称在部分 macOS 版本上被旧版更新器误判的问题。若旧版提示校验失败，请从 [GitHub Releases](https://github.com/zdlla/WindowNest/releases/latest) 下载 universal.zip，核对 SHA-256，退出窗匣后将解压的 App 拖到原安装位置并选择替换。请保留 Application Support 下的配置。此版采用本地签名，未经过 Apple 公证。自动检查成功后间隔一天，失败后半小时可在再次激活时重试。

## 0.21.7 统一外观与交互

窗口与文件页使用一致的侧栏行高和选中色。顶部速览、文件搜索和桌面文件盒的选项卡采用无描边的主题色胶囊、悬停与切换反馈。文件盒在根目录显示项目数和选择数量，进入子目录后提供可点击路径。兼容模式和减少动态效果下，切换以短淡入淡出为主。

## 0.21.5 全局应用搜索

应用资源库搜索已收纳应用、应用程序目录、正在运行的常规应用和 Spotlight 索引中的独立应用。支持名称、拼音、分类、应用标识和路径。搜索不会自动收纳应用。未被索引的非标准安装位置可通过“选择应用”手动添加。

## 更新与文件盒

设置提供检查更新、每日自动提醒与下载并更新。更新只替换 App，配置、主题、文件盒书签和多屏布局保存在本机独立目录。更新需访问 GitHub 获取公开版本信息；不会上传文件、目录、索引或配置。签名清单通过后才接受安装包。

文件盒内单击选中，双击文件夹进入下级，双击文件使用系统默认应用打开。选中后慢点名称或按回车可行内重命名；空格与右键提供预览。当前目录空白处右键可新建文件夹或新建 TXT、RTF、XML、Word、Excel、PPT、Markdown、Python，或从任意本地文件模板创建副本，同名项目不覆盖；拖入仍为移动。

## 构建

要求 macOS 14 或更新版本、Xcode Command Line Tools、Rust 的 `nightly-2025-12-11` 工具链，以及 arm64/x86_64 macOS 目标。首次构建会从包注册表下载锁定依赖；应用运行时不依赖图标 CDN。

```sh
rustup toolchain install nightly-2025-12-11
rustup target add aarch64-apple-darwin x86_64-apple-darwin --toolchain nightly-2025-12-11
export WINDOW_NEST_BUILD_DIR="$PWD/.build"
python3 Scripts/check_licenses.py
bash build.sh
```

生成 `窗匣.app`，默认使用本地 ad-hoc hardened runtime 签名。公开二进制发行的 Developer ID、公证及权限说明见 `SECURITY.md`。最低部署版本和构建 SDK 以脚本为准，推荐 macOS 26 SDK。

## 第三方代码与图标

Cardinal、LRUCache、Amethyst 的注明改编部分和 Lucide 图标均保留完整许可证。104 个 Rust 注册表依赖的版本、来源、许可选择和声明文件见 [第三方总声明](Licenses/THIRD_PARTY_NOTICES.md) 与 [机器可读清单](Licenses/DEPENDENCIES.json)。自有代码的主许可状态见 [授权范围](LICENSE-SCOPE.md)，不能把所有第三方文件重新声称为自己的作品。

```sh
python3 Scripts/check_licenses.py --bundle 窗匣.app
```

依赖锁定图、图标来源或声明文件改变时，检查会阻止构建，需重新核对。完整审查边界及发布操作见 [GitHub 发布说明](GITHUB_RELEASE.md) 与 [审查记录](OPEN_SOURCE_AUDIT.md)。

运行时文件和偏好保存在本机；桌面文件盒只在用户选定目录后显示其内容。源码发布包不包含任何目录清单、用户配置、个人文档、屏幕截图、凭据或旧 App 副本。

## 0.21.4

文件盒支持 Ctrl/Command 点选多选、Shift 连选、整组拖动和移到废纸篓。图标采用项目原创的 41 个彩色填充文件图标，使用柔和同色层次和类型色，深浅外观均保留颜色，不引入运行时图标框架。见 FILE_ICON_DESIGN.md。

发布通过逐文件白名单和产物隐私检查，详见 [发布隐私边界](PUBLICATION_PRIVACY.md)。运行配置和用户文件不进入源码包或 App。

文件盒及文件页面的列表行高、图标网格和上下留白进一步收紧；两行文件名、Ctrl 多选和重命名编辑继续保留。

## 文件盒快捷操作

文件盒支持复制/粘贴、移动到此处、副本、方向键与 Shift 连选、父目录/后退/前进、新建及视图切换。空白处右键、⌘⇧F 或左右鼠标键短按组合，在访达打开当前浏览目录。右上角移除添加文件夹及刷新按钮。详见 [键盘与鼠标操作](KEYBOARD_SHORTCUTS.md)。

0.21.4 修正翻转视图中的右键命中坐标；菜单在按下时锁定文件，防止延迟或行复用导致动作错位。补齐原生 Copy/Paste 响应，增加按需加载的“打开方式”和“其他应用”选择，不改变默认文件关联。
