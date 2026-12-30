# 纸页阅读 · Zhiye Reader

一款纸感、克制、本地优先的 Android 阅读器。打开书就是干净的正文页，工具栏按需出现；没有账号、广告、推荐流或 AI 弹窗。

> 当前为 **0.1.0 开发预览版**，优先支持 Android 7.0+（minSdk 24，targetSdk 36）。本仓库提供完整 Flutter 源码、测试和可自行构建的 Android 工程，不随仓库分发签名 APK 或签名密钥。

## 功能

- **本地导入**：通过系统文件选择器导入 TXT、EPUB、PDF；副本存放在应用私有目录，不改动原文件；同内容导入自动去重。
- **书架与续读**：继续阅读大卡片、最近阅读列表、阅读进度；TXT/EPUB 按章节、段落与段内字符位置定位，PDF 按页定位。
- **沉浸阅读**：默认隐藏界面，只有底部一条工具栏；中央轻点呼出/收起，左右边缘翻页。只有「书架、目录、上一章、下一章、书签、设置」六个按钮。
- **目录与导航**：TXT/EPUB 目录跳转对应章节；PDF 按阅读器自身目录跳转页码；无目录文档显示空态。
- **书签与文字高亮**：TXT/EPUB 可添加/跳转/删除书签；长按文字选词并拖动扩展选区，可添加或取消单色高亮。PDF 暂不支持文字选择与高亮。
- **排版可调**：字号、行距、段距、页边距、字体即时预览并保存；调节后保持阅读位置重新分页。
- **主题与字体**：
  - 纸色：自动（跟随系统明暗）、纯白、日间暖纸、护眼浅苔绿、夜间深色。
  - 点缀色：暖棕、雾蓝、苔绿、陶土、跟随系统（尝试读取系统壁纸主色并降低饱和度，失败时回退暖棕）。
  - 字体：默认跟随系统无衬线字体；内置宋体、黑体、楷体、仿宋、等宽预设；可从本机导入 `.ttf` / `.otf` 字体文件（单文件 ≤ 32 MB，不联网下载）。
- **首次引导**：第一次启动先在一小段试读文字上选择字体、纸色、点缀色，确认后进入书架；以后可在「设置 → 关于 → 重看首次引导」再次打开，不清空书库。
- **界面**：低饱和配色、大圆角卡片/弹层、克制动效；尊重系统「减少动画」设置。状态栏与手势条图标随明暗主题切换。
- **完全离线、本地优先**：没有登录、云同步、统计、遥测、广告、内购、推荐或 AI 功能；发布版 Android 清单不申请 `INTERNET`、网络状态或存储权限。

书架左下角另有一个可选的「去 Z-Library 找书」外链：应用只把一个可配置的 HTTPS 地址交给系统浏览器打开，不在应用内搜索、不下载或导入任何内容，也不会因此给应用添加网络权限。目标站点由第三方运营，其可用性与内容不由本项目控制；可通过 `--dart-define=ZLIBRARY_URL=<https 地址>` 替换或自行移除该入口。

## 明确不做（当前版本）

- 书名搜索、书内全文搜索、OCR 检索；批注、笔记、标签、导出。
- 账号、云同步、社区、书城、书源、推荐流、广告、会员、订阅。
- AI 摘要/问答、TTS、翻译、词典。
- PDF 重排、双页、扫描版 OCR 或 PDF 文字高亮。

## 从源码构建

环境：Flutter **3.50.4**（Dart 3.14.4，见 `app/.fvmrc`）、Android SDK 36、JDK 17。仓库的 `app/pubspec.lock` 固定了已验证的依赖版本。

```bash
cd app
flutter pub get
flutter analyze
flutter test
flutter build apk --release --split-per-abi
```

也可以使用 FVM 管理工具链：`fvm install && fvm flutter pub get`。

Windows 上 `pubspec.yaml` 的 sqlite3 hook 会优先使用系统自带的 `winsqlite3` 跑宿主测试；Android 打包则使用 `sqlite3` 原生库。其他宿主平台需要能提供 `sqlite3` 动态库。

构建产物位于 `app/build/app/outputs/flutter-apk/`。Release 签名默认读取环境变量 `READER_KEYSTORE_PROPERTIES` 指向的 `key.properties`、Gradle 属性 `-Preader.keystore.properties=<path>` 或未入库的 `app/android/key.properties`；没有密钥配置时会回退到 debug 签名，仅用于本地试用发布构建，不应作为正式分发包。

## 项目结构

```text
app/
  lib/
    data/        SQLite(Drift) 数据层与仓储：书、章节、进度、书签、高亮、设置
    models/      书籍、排版外观、阅读锚点、进度、书架条目
    pages/       首次引导、书架、阅读器、设置
    reading/     分页/布局引擎、阅读控制器、主题解析、高亮与设置存储
    services/    TXT/EPUB/PDF 解析、导入、本地字体、系统平台桥
    theme/       低饱和纸色、排版与克制动效
    widgets/     文字/PDF 视图、目录、书签、排版面板、高亮工具等
  test/          宿主单元与 Widget 回归测试，以及压力/隐私/打包静态检查
  android/       Android 工程（Kotlin 仅用于系统能力桥接）
docs/data-model.md   本地数据模型说明
samples/             项目自造的 TXT / EPUB / PDF 测试样例
```

## 测试与验证边界

开发过程中以 `flutter analyze`、`dart format`、全量宿主 `flutter test` 与 release 构建作为合并和发布的门槛；全量测试覆盖导入、解析、分页布局、目录、进度、书签、高亮、主题与字体、首次引导、动效、异常处理、隐私边界与打包静态约束。

需要注意，宿主自动化测试**不能替代**所有真机结论：

- 大文件、滚动流畅度与内存压力测试是桌面宿主的近似回归，不是手机帧率或长时内存证明。
- PDF 仅验证过项目样例：支持未加密的单页 PDF、缩放、目录/书签/页码跳转；不做重排、双页或 OCR，复杂/扫描版 PDF 兼容性未充分验证。
- EPUB 支持普通文字、插图与目录，会跳过开头没有正文的包装章；带 DRM/加密的 EPUB 会被拒绝。超大 EPUB/插图本性能未充分验证。
- TXT 自动识别常见编码（UTF-8、UTF-8 BOM、GBK、Big5 等），不自动识别 GB18030；超大单行/单块会被拒绝并提示原因。
- Android 文件选择器、不同厂商 ROM 的字体回退、长时后台、强杀恢复、运行时无网验证等仍需在真实设备上按机型确认。
- 包名目前为 `com.example.reader_app`，尚未上架应用商店；准备正式分发前应替换为自有包名并配置自己的发布签名。

## 数据与隐私

- 书目、进度、书签、高亮、外观设置只保存在应用私有 SQLite 数据库；导入的书本副本保存在应用私有文档目录。
- 应用不申请存储权限，通过系统文件选择器（SAF）读取用户选择的文件。
- 卸载应用或清除应用数据会同时移除应用内导入副本、书库与阅读记录；请保留原始书籍文件。
- 应用不提供用户数据备份/云导出；亦不收集或上传任何阅读数据。

## 第三方依赖与许可

本项目使用 Flutter、Material UI、Drift/SQLite、pdf_reader、file_picker 等开源组件，直接依赖与版本见 [`app/pubspec.yaml`](app/pubspec.yaml) 与 [`app/pubspec.lock`](app/pubspec.lock)。应用内「设置 → 关于 → 开源许可」可查看随构建附带的第三方许可文本；第三方组件版权归各自作者所有，并适用其各自许可证。

项目自身以 [MIT License](LICENSE) 开源。

## 参与贡献

欢迎提交 Issue 和 Pull Request。提交前请运行：

```bash
cd app
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
```

请勿在 issue、截图、测试夹具或提交中包含个人书籍内容、设备标识、真实签名密钥或口令。
