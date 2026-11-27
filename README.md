# amble1900 iOS 版

鸿蒙版 amble1900（`C:\Harmony\harmony_music`，ArkTS）移植到 iPhone 的 SwiftUI 工程。
最低 iOS 17。播放用 AVAudioEngine + 自定义音效节点（C++ 音效链和鸿蒙版同一份），后台播放和锁屏控制用 MPNowPlayingInfoCenter / MPRemoteCommandCenter。

> 这台电脑是 Windows，编译不了 iOS 应用。做法：**GitHub Actions 云端 macOS 编译 → 下载未签名 ipa → Windows 上用 Sideloadly 自签装到 iPhone**。

---

## 一、云端编译

1. 在 GitHub 新建一个仓库（例如 `amble1900-ios`）。**公开仓库**的 macOS 编译不限时长；私有仓库每月的免费额度里，macOS 按 10 倍计时（约 200 分钟 macOS，每次编译约 5～8 分钟）。
2. 把本文件夹里的全部内容（包括隐藏的 `.github` 文件夹）推送到仓库的 `main` 分支。
   - 没装 Git 的话，可以装 [GitHub Desktop](https://desktop.github.com/)，选「Add existing repository」→ 选 `C:\iOS\amble1900_ios` → Publish。
   - 也可以在网页上「Add file → Upload files」拖进去。注意 `.github/workflows/build-ios.yml` 有可能传不上去，这时用「Add file → Create new file」，文件名填 `.github/workflows/build-ios.yml`，再把内容粘贴进去。
3. 推送后打开仓库的 **Actions** 页面，等「Build iOS」跑完（绿色对勾）。
4. 点进这次运行，在页面底部 **Artifacts** 下载 `amble1900-ipa`，解压后得到 `amble1900.ipa`。
5. 编译失败（红叉）时，下载 `build-log` 或者复制出错步骤的日志发给 Claude 修。

工程文件 `Amble1900.xcodeproj` 由 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 在云端按 `project.yml` 生成，所以不放进仓库。

## 二、装到 iPhone（Windows，免费 Apple ID）

1. 装 **iTunes**（要用 Apple 官网下载的版本，不要 Microsoft Store 版）和 **[Sideloadly](https://sideloadly.io/)**。
2. iPhone 用数据线连电脑，在手机上点「信任此电脑」。
3. 打开 Sideloadly，把 `amble1900.ipa` 拖进去，填上你的 Apple ID，点 Start。中途需要输入的 Apple ID 密码和验证码，请你自己在 Sideloadly 里输入。
4. iPhone：设置 → 通用 → VPN 与设备管理 → 信任你的 Apple ID。
5. iOS 16 以上第一次装要打开开发者模式：设置 → 隐私与安全性 → 开发者模式，打开后重启手机。

免费 Apple ID 签的 App **7 天后过期**，到期后用 Sideloadly 重新装一次就行，资料库会保留（Sideloadly 默认是覆盖安装）。如果以后加入付费的 Apple 开发者计划（每年 99 美元），签一次能用一年，也可以改用 TestFlight 安装。

## 三、把电脑上的歌放进 App

- **文件共享（推荐，适合约 1900 首这样的大批量）**：iTunes → 点手机图标 → 文件共享 → amble1900，把歌曲文件夹（可以连同 .lrc 歌词和 cover.jpg 一起）拖进去。然后在 App 里点 资料库 → 右上角「+」→「从文件共享导入」。导入时文件会**移进** App 的资料库，不会多占一份空间。
- **选择文件 / 选择文件夹**：从「文件」App、iCloud 云盘、U 盘里选，会复制一份到 App 里。
- 支持 MP3、M4A/AAC、ALAC、FLAC、WAV、AIFF、CAF。**APE、WMA、OGG 系统不支持**，导入完成的提示里会列出这些文件（鸿蒙版能播 APE，iOS 版需要自带解码器，见移植计划）。
- 歌词匹配规则：.lrc 文件名和歌曲文件名一样（不含扩展名），或者叫「歌手 - 歌名.lrc」。

---

## 代码结构（和鸿蒙版对应）

| iOS（`Amble1900/`） | 鸿蒙版（`entry/src/main/ets/`） | 说明 |
|---|---|---|
| `App/Amble1900App.swift` | `entryability/EntryAbility.ets` | 入口 |
| `Model/Song.swift` | `model/Song.ets` | 歌曲、播放列表、歌词行 |
| `Common/T2S.swift`、`T2SData.swift` | `common/T2S.ets`、`T2SData.ets` | 繁转简（同一张对照表 + 手工修正） |
| `Common/Groups.swift` | `common/Groups.ets` | 艺人 / 专辑分组，`artKey` |
| `Common/Theme.swift` | `common/Theme.ets` | 颜色、封面缩略图、主色 |
| `Service/LibraryStore.swift` | `service/LibraryStore.ets` | 资料库存储（library.json）、导入 |
| `Service/PlayerService.swift` | `service/PlayerService.ets` | 队列、播放模式、锁屏控制、歌词、后台补歌词 |
| `Service/Engine.swift`、`FxAudioUnit.swift` | `service/Engine.ets` + `cpp/fxplayer.cpp` | AVAudioEngine 播放内核 + 音效节点 |
| `Native/dsp.h`、`FxBridge.cpp` | `cpp/dsp.h`、`cpp/loudness.cpp`、`cpp/fxplayer.cpp` | C++ 音效链、响度测量、频谱 FFT |
| `Components/SpectrumView.swift` | `components/SpectrumView.ets` | 频谱 7 种样式 |
| `Service/Effects.swift` | `service/Effects.ets` | 均衡器预设 |
| `Service/Lyrics.swift` | `service/Lyrics.ets` | LRC 解析、逐字卡拉 OK、双语配对 |
| `Service/OnlineLyrics.swift` | `service/OnlineLyrics.ets` | lrclib + 网易云 |
| `View/ContentView.swift` | `pages/Index.ets` | 三个标签页、弹出面板 |
| `View/LibraryTab.swift`、`LibraryPages.swift` | `view/LibraryTab.ets`、`LibraryPages.ets` | 资料库 |
| `View/RecentTab.swift`、`SearchTab.swift` | `view/RecentTab.ets`、`SearchTab.ets` | 最近播放、搜索 |
| `View/PlayerView.swift`、`Components/LyricsView.swift` | `view/PlayerView.ets` | 播放页、滚动歌词 |
| `Components/*` | `components/*` | 迷你播放条、歌曲行、队列、播放列表选择、编辑信息、歌词搜索、音效 |

## 移植计划和进度

| 功能 | 鸿蒙版 | iOS 版状态 |
|---|---|---|
| 本地导入（文件 / 文件夹 / 文件共享），去重（同名同大小） | ✅ | ✅ 第一版 |
| 内嵌封面、文件夹 cover/folder/front.jpg 封面、封面主色 | ✅ | ✅ 第一版 |
| 内嵌歌词（MP3 USLT、M4A）、同名 .lrc | ✅ | ✅ 第一版（FLAC 内嵌歌词还没做） |
| 资料库：歌曲 / 艺人 / 专辑 / 播放列表 / 喜欢 / 最近添加 | ✅ | ✅ 第一版 |
| 最近播放、搜索（繁简通搜、最近搜索） | ✅ | ✅ 第一版 |
| 编辑歌曲信息、删除歌曲 | ✅ | ✅ 第一版（批量改艺人名 / 专辑名的入口还没做） |
| 播放队列、下一首播放、列表循环 / 单曲循环 / 随机 | ✅ | ✅ 第一版 |
| 后台播放、锁屏和控制中心、耳机线控、拔耳机暂停、来电打断恢复 | ✅ | ✅ 第一版 |
| 滚动歌词、逐字卡拉 OK（逐字时间 / 按字权重估算）、点歌词跳转 | ✅ | ✅ 第一版 |
| 歌词繁转简 | ✅ | ✅ 第一版 |
| 联网找歌词：后台自动配 + 手动搜索（lrclib + 网易云） | ✅ | ✅ 第一版 |
| 双语歌词（网易云翻译） | ✅ | ✅ 第一版 |
| 均衡器 10 段 + 11 预设 + 前级、自动余量 | ✅ | ✅ 第二批（改用和鸿蒙版同一份 C++ `dsp.h`，音色和电脑版一致） |
| 响度补偿（按系统音量）、耳机交叉馈送、立体声宽度、预读限幅 | ✅ C++ | ✅ 第二批：`Native/dsp.h` 通过自定义 AUv3 节点（`Service/FxAudioUnit.swift`）接在混音器和输出之间 |
| 音量均衡（EBU R128，按曲目 / 按专辑） | ✅ C++ | ✅ 第二批：`Native/FxBridge.cpp` 的 Meter，后台用 AVAudioFile 逐首测 |
| 频谱（7 种样式） | ✅ | ✅ 第二批：FFT 同鸿蒙版（C++），`Components/SpectrumView.swift` 用 SwiftUI Canvas 画；播放页艺人行下面点一下切换歌词 / 频谱，「…」→「频谱样式」 |
| 联网补专辑封面（iTunes / 网易云）、歌手照片（QQ 音乐 / 网易云 / Deezer） | ✅ | ✅ 第三批：`Service/OnlineArt.swift`，启动和导入后在后台补，每张专辑、每个歌手只找一次 |
| 手动更换封面 / 歌手照片（相册、联网候选） | ✅ | ✅ 第三批：专辑页 / 艺人页右上角「…」，播放页「…」→「更换封面」（`Components/ArtPicker.swift`） |
| 皮肤（跟随系统 / 黑胶 / 银白）、唱机画布 | ✅ | ✅ 第三批：唱机、玻璃播放键照鸿蒙版画法移植（`Components/Turntable.swift`）；播放页调色板按钮或资料库「+」→「皮肤」切换 |
| 播放页横屏 | ✅ | ✅ 第三批：只有播放页能横过来（跟随系统方向锁定），左唱机、右歌名 / 歌词 / 信息 |
| 人声自动校准歌词（`cpp/vocal.cpp` + `VocalAlign.ets`） | ✅ | ✅ 第四批：`Native/VocalBridge.cpp`（同鸿蒙版分析算法）+ `Service/VocalAlign.swift`，结果存 `<歌词>.v1.auto` |
| 桌面小组件（2×4、2×2） | ✅ | ➖ 不做（用户决定） |
| APE / WMA 播放 | APE ✅ | ✅ 第四批：自带精简 FFmpeg（`scripts/build-ffmpeg.sh` 云端编译并缓存，LGPL），导入时转存：APE / WavPack / TTA / WMA Lossless → ALAC，WMA / OGG / Opus / Musepack → 256k AAC（`Service/AudioConvert.swift`） |

第一版的代码是在 Windows 上写的，**还没在 Mac 上编译过**，第一次云端编译可能会报几个错误，把日志发回来修就行。
