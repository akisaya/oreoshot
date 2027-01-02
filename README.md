<h1 align="center">
  <img src="site/images/oreoshot.png" width="108" height="108" alt=""><br>
  OreoShot
</h1>

<p align="center">
  <strong>框选后原地标注，按 <kbd>P</kbd> 把截图贴在手边。</strong><br>
  <sub>原生 Mac 截图工具 · 滚动长截图 · GIF / MP4 录屏 · 本机处理</sub>
</p>

<p align="center">
  <strong><a href="https://github.com/akisaya/oreoshot/releases/latest">下载最新版</a></strong> · <a href="https://akisaya.github.io/oreoshot/">产品主页</a> · <a href="#安装与授权">安装</a> · <a href="#第一张截图">截图</a> · <a href="#长截图">长截图</a> · <a href="#编辑图片">编辑</a> · <a href="#压缩与导出">压缩与导出</a> · <a href="#拾色器">拾色器</a> · <a href="#快捷键">快捷键</a> · <a href="#录屏">录屏</a> · <a href="#常见问题">常见问题</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="site/images/capture-to-pin.png">
    <img src="site/images/capture-to-pin.gif" width="720" alt="框选 16:30 的集合时间，画箭头并按 P 贴图。切到出发清单，拖动贴图右下角缩小，再按 Esc 关闭。">
  </picture>
  <br>
  <sub>把集合时间贴在清单旁，拖动边缘或四角调整大小。</sub>
</p>

## 安装与授权

**下载安装**　需要搭载 **Apple M 系列芯片** 且运行 **macOS 14 或更高版本** 的 Mac。从 [GitHub Releases](https://github.com/akisaya/oreoshot/releases/latest) 下载 `OreoShot-版本号-macOS-arm64.zip`，解压后将 `OreoShot.app` 拖入「应用程序」，再双击打开。

OreoShot 常驻菜单栏，不占用 Dock。点击菜单栏的猫头图标即可截图、录屏或打开编辑器。

**首次打开**　当前分发包未经 Apple 公证。如果 macOS 提示无法验证开发者，请先确认文件来自本仓库的 Release。确认信任后，按 [Apple 的说明](https://support.apple.com/zh-cn/102445) 前往「系统设置 → 隐私与安全性」，找到 OreoShot，点击「仍要打开」并确认。无需安装证书或关闭系统安全保护。若系统提示文件已损坏或含有恶意软件，请停止安装。

<details>
<summary>从源码安装</summary>

准备好 Swift 5.10 或更高版本和 macOS SDK。在 GitHub 仓库首页选择「Code → Download ZIP」，解压后用终端进入项目根目录，运行以下命令。

```sh
./Scripts/setup-signing.sh
./Scripts/build.sh
open dist/OreoShot.app
```

第一条命令会在登录钥匙串中创建或复用本机代码签名证书，每台 Mac 只需执行一次。以后更新源码，运行后两条命令即可。重新打开前，请先保存需要的图片并退出旧版。

</details>

**首次截图或录屏**　按系统提示，在「系统设置 → 隐私与安全性 → 录屏与系统录音」中允许 OreoShot，然后从猫头菜单退出并重新打开应用。部分系统版本将这项权限称为「屏幕录制」。

> [!TIP]
> 想先试试标注？点猫头图标，选择「打开编辑器」。首次打开时可以直接在富士山示例图上练习。打开本地图片和从剪贴板贴图都不需要录屏权限。

## 第一张截图

1. **选范围**　按 <kbd>⌃</kbd> <kbd>⌘</kbd> <kbd>2</kbd> 或选择「区域截图」，所有屏幕的画面会立即固定。单击高亮窗口，或拖动框选任意区域。按 <kbd>Space</kbd> 可选中鼠标所在的整块屏幕。
2. **画重点**　松开鼠标，在选区旁的工具栏里选工具。按 <kbd>A</kbd> 拖出箭头，按 <kbd>T</kbd> 点击画面输入文字，按回车确认文字。
3. **复制、贴图或保存**　按 <kbd>Return</kbd> 复制，按 <kbd>P</kbd> 贴图，按 <kbd>S</kbd> 导出图片（默认 PNG），按 <kbd>E</kbd> 进入编辑器。按 <kbd>Esc</kbd> 或单击右键取消截图。

**贴图**会浮在其他窗口上方。拖动中间换位置，拖动边缘或四角等比缩放，按住 <kbd>⌥</kbd> 滚动调整透明度。用完后，把指针移到贴图上按 <kbd>Esc</kbd> 即可关闭。[查看缩放手势、恢复大小与多张贴图管理](docs/shortcuts.md#桌面贴图)

<details>
<summary><strong>选区调整、窗口遮挡与贴图编辑</strong></summary>

- 在开始标注前，拖动选区内部可移动，拖动四角可调整大小，在外面重新拖动可重选。工具栏挡住画面时，拖动左侧六个小点，或按 <kbd>Tab</kbd> 暂时隐藏。
- 单击窗口会按窗口边界自动框选，和手动框选同一范围得到的画面一致。如果窗口被遮挡，挡在前面的内容也会出现在截图里。跨屏窗口只截取当前屏幕内的部分。
- 移动选区、重新框选、标注、复制、保存和贴图都使用启动截图时的画面。遮罩和工具栏不会出现在结果中。
- 菜单栏的「全屏截图」会直接打开编辑器。想在全屏范围内原地标注，请先启动「区域截图」，再按空格。
- 右键点击贴图，选择「继续标注」可回到编辑器。改好后按 <kbd>⌘</kbd> <kbd>P</kbd> 再次置顶。

</details>

## 长截图

**v1.4.0 新增**　网页、聊天记录或行程单一屏放不下时，从想保留的第一行开始，向下滚动就能拼成一张长图。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/images/scroll-dark.webp">
    <img src="site/images/scroll-light.webp" width="660" alt="自动滚动到第二天的行程时，右侧预览已拼接两天的内容。下方控制栏显示长图尺寸、暂停和完成按钮。">
  </picture>
  <br>
  <sub>左边是当前选区，右边是已拼好的长图。点击控制栏左侧的缩略图可展开或收起预览。</sub>
</p>

1. **框选正文**　从猫头菜单选「长截图」，框住要截的内容。让截图框的中点落在正文上，避免自动滚动时滚到侧栏。
2. **向下滚动**　点「手动滚动」，把鼠标移到正文上，用滚轮或触控板向下滚动。也可以点「自动滚动」，让 OreoShot 自动向下滚动。页面不再移动时会自动暂停，期间你可以自由移动鼠标，随时点击「完成」。
3. **随时切换**　点暂停切回手动，点播放继续自动滚动，也可以在控制栏按 <kbd>Space</kbd> 切换。两种模式共用同一张长图，已经拼好的部分会保留。
4. **完成或取消**　点「完成」、按 <kbd>Return</kbd> 或再按区域截图快捷键，即可在编辑器中浏览、标注或导出长图。点 × 或按 <kbd>Esc</kbd> 放弃本次截图。

已经用「区域截图」框好了范围？在开始标注前，点工具栏的向下箭头选择滚动方式，或直接按 <kbd>G</kbd> 自动滚动、<kbd>⇧G</kbd> 手动滚动。[查看长截图快捷键](docs/shortcuts.md#长截图)

### 自动滚动授权

手动滚动只需屏幕录制权限。选择「自动滚动」时，如果 OreoShot 还没有控制权限，会弹窗说明授权步骤。点「打开系统设置」，在「隐私与安全」中按以下步骤授权。也可以点「继续手动滚动」或按 <kbd>Esc</kbd> 关闭提示，保留当前长图。

- **macOS 27.3 及以上**　打开「系统与 App 保护覆盖」，选择 OreoShot。若未列出，点「+」从「最近请求」中添加。首次添加时，系统会让你选择 OreoShot 可控制的 App。点左下角的「覆盖系统保护」会允许 OreoShot 控制整台 Mac 和所有 App。若只需在部分 App 中自动滚动，点右下角的「选取 App」并选择这些 App。[Apple 的权限变更说明](https://developer.apple.com/cn/news/?id=oqng0zjk)
- **macOS 27.0 至 27.2**　打开「设备控制和数据访问」，找到 OreoShot。
- **macOS 26 及更早版本**　打开「辅助功能」，找到 OreoShot。

授权后回到原窗口，点播放按钮继续。若仍提示需要权限，请先保存重要图片，从猫头菜单退出 OreoShot 后重新打开。没有控制权限时，仍可在选区内手动向下滚动。

> [!TIP]
> 尽量避开固定侧栏、播放中的视频和整片重复图案。截图期间保持窗口位置和大小不变。出现「未对齐」时，缓慢回滚到上次拼接的位置，再继续向下。回看时不会向上扩展长图。无法确认的画面不会接进长图。长截图隐藏鼠标指针，按原像素拼接，单张最多 6,400 万像素或 65,000 像素高，先达到的限制生效。

## 编辑图片

截图时按 <kbd>E</kbd>，可以带着标注进入编辑器。也可以从猫头菜单选择「打开编辑器」，拖入图片、按 <kbd>⌘</kbd> <kbd>O</kbd> 打开文件，或用 <kbd>⌘</kbd> <kbd>V</kbd> 粘贴图片。点左上角的时钟图标，可以找回本次运行中最近打开或截取的图片。打开较长的竖图时，可点击左下角的双向箭头按宽度显示，从顶部开始浏览。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/images/editor-dark.webp">
    <img src="site/images/editor-light.webp" width="860" alt="富士山标注示例。编辑器左上角是压缩、旋转与翻转，底部是标注工具，右下角有贴图、复制和导出。">
  </picture>
</p>

- **裁切**　按 <kbd>⌘</kbd> <kbd>K</kbd> 框出要保留的部分，拖动边缘微调，按回车确认。裁切后仍可移动标注，也能用 <kbd>⌘</kbd> <kbd>Z</kbd> 撤销。
- **旋转与翻转**　点击编辑器左上角的旋转图标，可向左或向右旋转 90°、水平或垂直翻转。标注随图变换，仍可单独调整。支持撤销和重做。
- **修改标注**　按 <kbd>V</kbd> 选中并拖动标注，或调整颜色和线宽。双击文字重新编辑，按 <kbd>Delete</kbd> 删除选中项。
- **打码**　按 <kbd>M</kbd> 后拖动框选。截图浮条和编辑器都在色板右侧提供两种模式。像素块是默认模式，实心色块用于纯色遮挡，默认黑色。直接点色板也可切换到对应的纯色。按 <kbd>V</kbd> 选中已有打码后可以切换模式或改色。
- **贴图**　点击编辑器右下角的图钉，或按 <kbd>⌘</kbd> <kbd>P</kbd>，即可置顶当前图片。点图钉旁的下拉箭头，可从剪贴板贴图或管理已有贴图。

## 压缩与导出

**压缩图片**　点编辑器左上角的压缩按钮。它在旋转按钮左侧，图标是画框内的两支向内箭头。选择 JPEG 或 HEIC，拖动「尺寸」或「质量」滑块，确认文件大小和输出分辨率后，点「保存压缩副本」。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/images/compress-dark.webp">
    <img src="site/images/compress-light.webp" width="596" alt="图片压缩面板。示例选择 JPEG，尺寸 75%，质量 85%，输出 1254 × 706 像素，文件大小为 363 KB。">
  </picture>
  <br>
  <sub>这张图缩至 75% 后为 363 KB。默认保留原尺寸，JPEG 质量为 85%。</sub>
</p>

**导出图片**　截图时按 <kbd>S</kbd>，或在编辑器按 <kbd>⌘</kbd> <kbd>S</kbd>。导出面板默认选用 PNG，可将尺寸调至原图的 10%–100%。

- **PNG、TIFF** 可保留透明背景。**JPEG、HEIC** 可调整质量，透明区域会填白。
- 图片和录屏的默认文件名都用下划线分隔，例如 `OreoShot_2026-12-31_15.04.05.png`。压缩副本在扩展名前加 `_压缩`。
- 复制和导出会把标注合并到图片中，画布缩放不会改变导出尺寸。用马赛克遮挡敏感信息时，请在分享前检查导出结果。

## 拾色器

选择「猫头菜单 → 拾色器」。画面会暂时固定，指针旁的放大镜同步显示目标像素的色块、HEX 和 RGB。靠近屏幕右边缘时，放大镜会移到左侧。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/images/picker-dark.webp">
    <img src="site/images/picker-light.webp" width="352" alt="在富士山山顶取色，放大镜中央框出一个像素，下方显示色块、#F2BF90 和 RGB 242, 191, 144。">
  </picture>
</p>

用方向键逐像素微调，单击或按 <kbd>Return</kbd> 复制 `#RRGGBB` 格式的 sRGB 色值。按 <kbd>Esc</kbd> 或右键取消，剪贴板内容保持不变。取色不会生成截图记录。

未授权屏幕录制时，OreoShot 会调用 macOS 系统取色器，仍可单击复制色值。

## 快捷键

[**快捷键与贴图操作指南**](docs/shortcuts.md) · [截图选区](docs/shortcuts.md#截图选区) · [标注与裁切](docs/shortcuts.md#标注与裁切) · [编辑器](docs/shortcuts.md#编辑器) · [自定义快捷键](docs/shortcuts.md#自定义快捷键)

| 默认键 | 全局操作 |
| :--- | :--- |
| <kbd>⌃</kbd> <kbd>⌘</kbd> <kbd>2</kbd> | 截取窗口或区域，长截图时完成拼接，录制时停止录屏 |
| <kbd>⌃</kbd> <kbd>⌘</kbd> <kbd>3</kbd> | 把剪贴板里的图片直接贴到桌面 |

<kbd>⌃</kbd> 是 Control，<kbd>⌘</kbd> 是 Command，<kbd>⌥</kbd> 是 Option。

全屏截图、长截图、录屏、显示或隐藏全部贴图和拾色器默认没有全局快捷键。在「猫头菜单 → 设置 → 全局快捷键」中，点击对应的「未设置」即可录入。长截图或录屏开始后，再按一次对应的快捷键即可完成长截图或停止录屏。

点击已有的按键框可更换组合。取消勾选可单独停用，关闭总开关可全部停用。停用后会释放按键，重新开启时保留原来的组合和勾选状态。

<details>
<summary><strong>查看标注工具和编辑器快捷键</strong></summary>

| 操作 | 截图选区 | 独立编辑器 |
| :--- | :--- | :--- |
| 复制 | <kbd>Return</kbd> 或 <kbd>C</kbd> | <kbd>⌘ C</kbd> |
| 贴图 | <kbd>P</kbd> | <kbd>⌘ P</kbd> |
| 打开编辑器 | <kbd>E</kbd> | — |
| 开始长截图 | 标注前按 <kbd>G</kbd> 自动滚动，<kbd>⇧G</kbd> 手动滚动 | — |
| 导出图片 | <kbd>S</kbd> | <kbd>⌘ S</kbd> |
| 画笔 | <kbd>B</kbd> | <kbd>P</kbd> |
| 裁切 | <kbd>⌘ K</kbd> | <kbd>⌘ K</kbd> |
| 撤销 / 重做 | <kbd>⌘ Z</kbd> / <kbd>⇧ ⌘ Z</kbd> | <kbd>⌘ Z</kbd> / <kbd>⇧ ⌘ Z</kbd> |

两处通用的工具键有 <kbd>V</kbd> 选择、<kbd>R</kbd> 矩形、<kbd>O</kbd> 椭圆、<kbd>A</kbd> 箭头、<kbd>H</kbd> 荧光笔、<kbd>T</kbd> 文字、<kbd>N</kbd> 序号、<kbd>M</kbd> 马赛克。

在编辑器里可双指捏合或按住 <kbd>⌘</kbd> 滚动缩放，按 <kbd>⌘ 0</kbd> 让图片适合窗口大小。

</details>

## 录屏

选择「猫头菜单 → 录屏」，单击窗口或拖动框选，按回车开始。已经框好截图范围时，也可以在**开始标注前**点工具栏上的摄像机图标。切到录屏时画面恢复实时更新，切回截图时会重新固定当时的画面。

| 格式 | GIF | MP4 |
| :--- | :--- | :--- |
| 适合场景 | 循环短演示 | 滚动或长视频 |
| 长边上限 | 720 px | 1600 px |
| 目标帧率 | 8 fps | 24 fps |

单独录制窗口时，画面会跟随窗口移动。录制固定区域时，红框标出边界。两种格式都包含鼠标指针，**不录制声音**。

点击浮动条上的「停止」或菜单栏的「停止并保存录屏」，确认文件大小和保存位置。选用 MP4（H.264）仅影响本次录制，下次仍默认使用 GIF。

## 常见问题

<details>
<summary><strong>截图会上传吗？退出后还能找回吗？</strong></summary>

截图、标注和录屏都在本机处理。录屏编码会使用本机临时文件，保存或取消后自动清理。「最近图片」将原图临时缓存在本机磁盘上，点开时按需读取，最多保留 10 张，大图可能提前移出列表。可随时在列表中点「清空」删除缓存。**退出应用会清空最近图片和贴图**，重要内容请先保存为文件。

</details>

<details>
<summary><strong>已允许屏幕录制，为什么仍提示授权？</strong></summary>

允许打开应用和允许录屏是两项独立的授权。升级临时签名版本，或在本机编译版和下载版之间切换时，macOS 可能要求重新授权。先保存需要的图片，从菜单栏选择「退出 OreoShot」。在系统录屏权限列表中移除旧条目，用「+」添加当前使用的 `OreoShot.app`，开启权限后再启动。自己构建时请保留原来的签名证书和私钥。

</details>

<details>
<summary><strong>快捷键被占用，如何更换或清除？</strong></summary>

点击对应按键框，按包含 ⌃、⌥ 或 ⌘ 的组合键，也可单独使用 F1–F20。录入时按 Esc 取消，按 Delete 清除绑定。「恢复默认」会恢复区域截图和剪贴板贴图的默认快捷键，并清除其余绑定。

</details>

<details>
<summary><strong>如何在登录 Mac 时自动启动？</strong></summary>

打开「设置」，勾选「登录时自动启动」。如果需要批准，点击「在系统设置中允许」，在登录项中启用 OreoShot。关闭编辑器后，菜单栏和全局快捷键仍可使用。

</details>

<details>
<summary><strong>如何截取 OreoShot 自己的编辑器和设置窗口？</strong></summary>

默认情况下，截图和录屏不会隐藏 OreoShot 的编辑器、设置窗口和桌面贴图，可以直接框选或全屏截取它们。如需恢复为捕捉前自动收起这些窗口，在「设置」中勾选「捕捉时隐藏 OreoShot 自身窗口」。

</details>

<details>
<summary><strong>构建、签名与测试</strong></summary>

OreoShot 使用 SwiftUI、AppKit、ScreenCaptureKit 和 AVFoundation，无第三方运行时依赖。

- [签名脚本](Scripts/setup-signing.sh)首次运行时默认创建或复用本机证书 `OreoShot Local Code Signing`，私钥不可导出。后续运行会沿用 `~/Library/Application Support/OreoShot/signing-identity` 中保存的证书指纹。维护者也可以[选用与发布版相同的签名证书](docs/releasing.md#本地签名)。
- [构建脚本](Scripts/build.sh)验证签名后，在 `dist/` 生成适用于 Apple 芯片的应用和 ZIP 包。本机签名版本未经 Apple 公证。请运行打包后的应用，直接运行 Swift 编译产物会跳过应用打包和本机签名。
- 运行 [`./Scripts/test.sh`](Scripts/test.sh) 执行回归测试。测试使用模拟显示器、登录项和示例图片，会短暂显示测试窗口，无需录屏权限。
- [GitHub Actions 打包与发布](docs/releasing.md) 介绍如何为 arm64 安装包签名，以及如何通过版本标签自动发布到 GitHub Releases。

</details>

---

<p align="center">
  <sub>取景框里的奶牛猫叫 Oreo。<a href="Resources/Oreo.md">看看图标的演变</a></sub>
</p>
