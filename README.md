# 墨记 Moji

> [!IMPORTANT]
> **本 APP 由 Claude Fable 5.2 及 Opus 5.5 开发完成。**
> 2.0.0 的界面大改版由 Claude Opus 5.6 规划并参与验收，由 GPT-6.3 Astra（Codex）开发和复验。

墨记把计划、备忘、日历和计时放在三页里。打开「写」记下一句话，去「日子」看安排，在「时间」里开始专注、回看这一周。iOS 使用 SwiftUI，Android 使用 Jetpack Compose。日常记录不需要账号，也不依赖业务服务器。

| 平台 | 当前版本 | 开发者 | 许可 |
|---|---|---|---|
| iOS 17+ · Android 8.0+ | [2.0.0（build 50）](https://github.com/WZR0821/Moji/releases/tag/v2.0.0) | Jerry Wong | [MIT](LICENSE) |

| 写 | 日子 | 时间 |
|:---:|:---:|:---:|
| ![iOS 浅色，今天和记下的](docs/images/2.0.0/ios-write.jpg) | ![iOS 浅色，倒数和日历](docs/images/2.0.0/ios-days.jpg) | ![iOS 浅色，专注和这一周](docs/images/2.0.0/ios-time.jpg) |
| ![Android 深色，今天和记下的](docs/images/2.0.0/android-write.jpg) | ![Android 深色，倒数和日历](docs/images/2.0.0/android-days.jpg) | ![Android 深色，专注和这一周](docs/images/2.0.0/android-time.jpg) |

上排为 iOS 浅色，下排为 Android 深色。截图来自模拟器，内容均为示例。

## 主要功能

### 写

打开墨记，点「写点什么」。墨点记备忘，空心圈记要做的事，点一下就能切换。写下「周五 19:00 还书」，输入行下方会显示识别出的日期和时间，点它可以改。回车保存后，还能接着写下一条。

今天要做的在上面，按时间排。右滑就能划掉，点「划掉」或「搁着」能找回来。下面是「记下的」，留着的排在最前。点行内文字就能展开编辑，长文和清单打开后自动保存。误删后有 5 秒可以撤销。

### 计划与备忘

- 要做的事可以设置日期、时段、预计时长、类型、提醒和重复规则。没做完的旧计划默认顺延，也可以关闭顺延，在「搁着」里处理。
- 点开一行，在「更多」里可以详细编辑、复制或多选整理。常用安排可以存成模板，下次从键盘上方的「模板」取用。
- 点「记下的」右边的「找」，可以搜计划、备忘、日子和记录，也能翻清单、归档和所有留着的内容。备忘可以转为计划，原文保留。备忘本身不计入完成率和专注时长。

### 日子

左右滑动大数字，换到另一个倒数日或纪念日。将来的日子用朱色，过去的日子用墨色，到了当天就写「今天」。山水随月份更换。点进「所有日子」可调整顺序、重点标记和重复规则。

下方的日历可以在两周和整月间切换，点一天看当天安排。没选日期时，「接下来」列出将来要做的事。底栏的「日」字下方也会显示离下个日子还有多久。

### 时间与回顾

选一件事计时，或者直接点「开始」。可以正计时，也可以用番茄钟，调整专注、短休息、长休息和自动衔接。切走后，底栏仍会显示计时进度。iOS 18 起支持锁屏实时活动、灵动岛和 Apple Watch 智能叠放。

往下翻就能回顾这一周。墨柱越高，专注越久，「正」字每一笔代表划掉一件事。点柱子可以查看、补记和修改记录，展开周回顾可以看趋势、定目标、给自己写信和安排下周。提醒、外观、动效、备份等都在「时间」右上角的「设置」里。

### 小组件

Moji 提供倒数日、纪念日和计划三个桌面小组件。倒数日与纪念日组件最多显示三个可选条目；计划组件显示三条事项，可直接完成、恢复或使用预设快速添加。

### AI 整理（可选）

在「时间 → 设置 → AI 模型」配置自己的供应商和模型。可以从文字或截图整理出计划，把备忘拆成清单，或根据本周记录起草复盘、拟下周安排。涉及写入的建议先给你检查，确认后再保存。

今日提要和晚间收尾在「今天」末尾展开，本周来信在「时间」里。没有启用 AI 时，这些内容不会出现。输入时识别日期、钟点和时长在本机完成。

## 下载与安装

安装包在 [GitHub Releases](https://github.com/WZR0821/Moji/releases/latest)。

- **Android**：下载 [APK](https://github.com/WZR0821/Moji/releases/download/v2.0.0/Moji-v2.0.0-build50-release.apk) 安装，需要 Android 8.0 及以上。Release 使用首次发布时生成并固定保存的 Moji 专用密钥签名，可以直接覆盖安装旧版。
- **iOS**：提供[未签名 IPA](https://github.com/WZR0821/Moji/releases/download/v2.0.0/Moji-v2.0.0-build50-unsigned.ipa)，需要使用个人或开发者证书（SideStore、AltStore 等工具）重新签名后安装，最低 iOS 17。安装包里带桌面小组件和分享扩展（1.9.0 起），重签时会多注册一个 App ID。

### 重签与数据兼容

覆盖安装能否被 iOS 识别为同一个 App，取决于签名身份而不是 IPA 文件名。若要保留旧数据和小组件，请固定以下兼容标识，并为 App 与 Widget 配置同一个可用的 App Group：

1. App Bundle ID：`com.raydon.minuteplan`
2. Widget Bundle ID：`com.raydon.minuteplan.widget`
3. 分享扩展 Bundle ID：`com.raydon.minuteplan.share`（1.9.0 起）
4. App Group：`group.com.raydon.minuteplan`（App、Widget 和分享扩展用同一个）

## 数据与隐私

业务数据默认保存在设备本地，没有 Moji 账号、第三方业务 SDK 或业务服务器。App 与 Widget 通过兼容旧版本的 App Group 共享本地 JSON 快照。

用户可以手动导出 JSON 备份，也可以在「文件」App 中指定文件夹自动保存最新快照和每日历史备份。重新签名或换机后，可从原文件夹选取备份恢复，并重新授权该文件夹继续自动备份。

iOS 与 Android 使用同一种 Moji 备份格式；1.5.0 起使用 schema 13，兼容读取旧 schema 12 备份，模板、周目标及复盘内容随快照保存。

1.8.0 起两端另有可选的「AI 整理」，默认关闭。在「设置 → AI 模型」里填入自己的供应商密钥并打开后，才会在你点了对应操作时，把当次要整理的文字（刚写下的一句计划、一则备忘的正文、一周的计划标题和完成情况等）直接发给你选的供应商，没有 Moji 的中转服务器。首页识别是例外：开着「识别首页写下的计划」时，带时间线索的新计划会在添加后自动发去识别，可以单独关掉。密钥只存在本机（iOS 钥匙串，Android 系统 Keystore 加密），不进备份文件、App Group 和小组件；截图里的文字在本机识别，图片不上传（Android 用 Google ML Kit 识字，图片和文字都不离开手机，但 ML Kit 会把使用和性能统计发给 Google）；模型的结果先以草稿显示，确认后才写入。

1.9.0 起有几样会自动请求模型，都只在开着 AI 整理并填好密钥和模型时发生，每一种都能单独关：今日提要和晚间收尾在当天第一次显示时，发今天计划的标题和时间、最近的倒数日；本周来信每周发一次这一周的计划记录。卡片上的数字在本机算；提要、收尾、来信和写入记录只存在本机 App 自己的设置里，不进备份文件、App Group 和小组件。从别的 App 分享进来的内容在整理之前只留在本机。

## 开发与构建

使用 Xcode 打开 `Moji.xcodeproj` 可运行 iOS；Android 工程位于 `androidApp/`。完整双端发布：

```bash
export JAVA_HOME=/path/to/jdk17/Contents/Home
export DEVELOPER_DIR=/path/to/Xcode.app/Contents/Developer
./Scripts/release.sh
```

`./Scripts/release.sh` 一条命令生成签名 APK、签名 AAB、未签名 IPA、源码包与 SHA-256 校验文件。单独构建 Android Debug：`./gradlew :androidApp:assembleDebug`。单独构建 iOS 未签名 IPA：`./Scripts/build_unsigned_ipa.sh`。构建结果位于 `dist/`。

项目使用 Kotlin Multiplatform、Jetpack Compose、Room、WorkManager、SwiftUI、WidgetKit、ActivityKit、EventKit 和 UserNotifications。Android 使用 Kotlin Multiplatform 核心中的日期、统计、番茄钟与备份规则；iOS 当前仍使用 Swift 实现，通过格式契约和双端测试维护兼容。

更多说明：[构建与发布](docs/BUILD.md) · [双端架构](docs/ARCHITECTURE.md) · [开发规则](AGENTS.md)

## 项目结构

| 目录 | 用途 |
|---|---|
| `Moji/`、`MojiWidget/`、`MojiShare/` | iOS App、桌面小组件、实时活动和分享扩展 |
| `Shared/` | iOS App 与 Widget 共用的数据模型、App Group 数据层和字体 |
| `MojiTests/` | iOS 单元测试 |
| `androidApp/` | Android App：Room、系统日历、通知、后台备份和桌面组件 |
| `core/` | 无 UI 的 Kotlin Multiplatform 模块：数据结构、备份格式、日期归属、倒数计算、统计和番茄周期规则 |
| `ui/` | Android Compose 的主题与水墨组件 |
| `Scripts/`、`Tools/` | 构建、发布和截图对照脚本，图标生成工具 |
| `docs/` | 架构、构建说明、各版本更新说明与验证记录 |

两端版本号保持一致，以 `version.properties` 为准；变更版本时同步更新 Xcode 工程的构建设置。

## 版本记录

- **2.0.0（50）** 把首页和原来的四个页签整理成「写」「日子」「时间」。在一处记计划和备忘，翻日历看之后的安排，计时后往下看回顾。两端保留原有数据和备份格式。[更新说明](docs/RELEASE_NOTES_2.0.0.md) · [验证记录](docs/VERIFICATION_2.0.0.md)

- **1.11.0（49）**：新加「今天」页，排在最前、打开先到这里：一个输入框回车就存（墨点存备忘、圆圈存成今天的计划），今天的随手记和要做的事、一行倒数日、圆相番茄钟、带农历的日期，动效都用原有的水墨贴图。原来四页不变。[更新说明](docs/RELEASE_NOTES_1.11.0.md) · [验证记录](docs/VERIFICATION_1.11.0.md)
- **1.10.0（48）**：对照最初的 AI 方案逐条补齐：修好写入后撤销不了、整理成清单丢原文、下周草稿排进过去、分享介绍反复弹出；拆成步骤三个去向、周复盘先放草稿、复盘存好后提议下周、备忘转计划逐行预填可改、计划库回车筛选、没开启时主动卡片不出现；新增本机规则：预计时长取同类历史用时、「下一步」带顺延最久的去专注、重复手写提示存模板、倒数日按标题选图标。[更新说明](docs/RELEASE_NOTES_1.10.0.md) · [验证记录](docs/VERIFICATION_1.10.0.md)
- **1.9.0（47）**：AI 整理的入口放到每天会看的地方：输入框本机标签和话筒、今日提要、晚间收尾、顺延旁批、展开行的「拆成步骤」、本周来信、写入来源和「今天的整理」、从别的 App 分享、「说一句添加」（锁屏小组件、控制中心、快捷指令，Android 快捷设置和快捷方式），以及没开启时的介绍和演示。[更新说明](docs/RELEASE_NOTES_1.9.0.md) · [验证记录](docs/VERIFICATION_1.9.0.md)
- **1.8.0（46）**：两端加入可选的「AI 整理」（设置里的「AI 模型」页、快速录入建议、拆成步骤、从文字或截图添加、按一句话筛选、整理成清单、起草复盘、拟下周和准备计划），草稿确认后才写入；修好 iOS 偶尔卡在启动第一帧的问题。[更新说明](docs/RELEASE_NOTES_1.8.0.md) · [验证记录](docs/VERIFICATION_1.8.0.md)
- **1.7.0（45）**：以 iOS 为准重新对照双端截图，把 Android 的图标、颜色、字号和间距改得与 iOS 一致；iOS 只升版本号。[更新说明](docs/RELEASE_NOTES_1.7.0.md) · [验证记录](docs/VERIFICATION_1.7.0.md)
- **1.6.2（44）**：只改 iOS 安装包与 App Group 的衔接，让 SideStore 直接安装时桌面小组件能读到 App 的数据。[更新说明](docs/RELEASE_NOTES_1.6.2.md)
- **1.6.1（43）**：修正 Android 计划勾选的两处逻辑。[更新说明](docs/RELEASE_NOTES_1.6.1.md)
- **1.6.0（42）**：简化计划、备忘、时刻和回顾的编辑流程，增加字段直接编辑与未保存保护，收拢低频设置，并重新对照双端深层界面。[更新说明](docs/RELEASE_NOTES_1.6.0.md) · [验证与交付记录](docs/VERIFICATION_1.6.0.md)
- **1.5.1（41）**：双端深层界面修正。[更新说明](docs/RELEASE_NOTES_1.5.1.md)
- **1.5.0（40）**：计划库、模板、批量整理、备忘转计划、周目标与复盘。[更新说明](docs/RELEASE_NOTES_1.5.0.md)
- **1.4.1（39）**：2026-10-05 的一轮数据安全、备份体验与主线程性能维护，只生成了未签名 IPA。[更新说明](docs/RELEASE_NOTES_1.4.1.md) · [开发总结与维护方案](docs/DEVELOPMENT_REVIEW_2026-10-05.md)
- **1.4.0（38）**：首个 iOS / Android 双端版本。新增完整 Android 客户端（计划、月周日历、备忘、倒数与纪念、番茄钟、回顾和设置），支持 Room 本地存储、系统日历、计划提醒、锁屏番茄通知、自动备份和三类桌面组件。[更新说明](docs/RELEASE_NOTES_1.4.0.md)

安装包见 [Releases](https://github.com/WZR0821/Moji/releases)。

## 已知限制

- iOS 只提供[未签名 IPA](https://github.com/WZR0821/Moji/releases/download/v2.0.0/Moji-v2.0.0-build50-unsigned.ipa)，需要自行重新签名后安装。
- 2.0.0 的升级和旧备份恢复仅在模拟器上验证。没有在真机上安装，未实测 iOS 个人证书重签、系统分享、锁屏入口、通知送达或真实 AI 服务。详见[验证记录](docs/VERIFICATION_2.0.0.md)。
- 锁屏实时活动、灵动岛和 Apple Watch 智能叠放需要 iOS 18。
- 两端系统字体不同（iOS 苹方，Android 思源黑体），长段文字偶尔会在不同的字处换行。
- iOS 的业务规则仍是 Swift 实现，还没有接入 Kotlin Multiplatform 核心。

## 许可与致谢

底栏字形取自 [思源宋体](https://github.com/adobe-fonts/source-han-serif)，随附 [SIL Open Font License 1.1](Moji/Assets.xcassets/SourceHanSerifLicense.dataset/LICENSE.txt)。

Moji 自身的代码以 [MIT 许可证](LICENSE) 开源。印章字形采用 [敬峰中山王篆](https://github.com/jeffi369/JFZSKSealScript)，依照 SIL Open Font License 1.1 使用，完整授权文件已随工程提供；字体文件不在 MIT 范围内，仍按 OFL 1.1 授权。

产品与架构参考包括 Jerreader 的双端维护方法、[Kadō](https://github.com/scastiel/kado)、[Teymia Habit](https://github.com/amangeldybaiserkeev/TeymiaHabit) 和平台官方文档；本工程不包含参考项目的源代码。
