<div align="center">

<img src="assets/logo/recoden.svg" width="112" alt="">

# Recoden

**任意格式进，所需格式出。**

[安装](#安装) · [赞助](https://github.com/sponsors/dbarobin) · [捐赠](https://ko-fi.com/robinwen) · [English](README.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/main-zh-Hans-dark.png">
  <img src="assets/screenshots/main-zh-Hans-light.png" width="760" alt="Recoden 主窗口：六个文件正在转换">
</picture>

</div>

Recoden 在你的 Mac 上转换视频、音频、图片和 PDF。拖入文件，选择预设，点「开始」。免费、开源、原生，没有账号，也没有任何追踪。

## 功能

| | |
|---|---|
| **视频** | H.264、HEVC、AV1、ProRes、WebM、GIF 与 DVD 文件，支持 Apple 硬件编码和 HDR 转 SDR |
| **音频** | AAC、MP3、FLAC、Apple 无损、Opus、WAV 与 iPhone 铃声 |
| **图片** | HEIF、WebP、JPEG、PNG 与 AVIF |
| **字幕** | 自动查找同名的 `.srt`、`.ass`、`.ssa`、`.vtt` 文件并识别编码，可内封或烧录 |
| **预设** | 内置 23 个，均可编辑，支持导入导出。用分组可一次输出多种格式 |
| **队列** | 暂停与继续，Dock 图标显示进度，历史记录可一键重做，全部完成后可执行指定动作 |

### 工坊

九个工具，处理普通转换之外的事：

**PDF 滤镜** · **音频转视频** · **颜色替换** · **文件切分**（章节、`.cue`、`.edl`、JSON）· **HLS 生成器** · **IP 摄像头 H.264 修复** · **MP4 网页优化** · **元数据编辑器** · **多预设输出**

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/workshop-zh-Hans-dark.png">
  <img src="assets/screenshots/workshop-zh-Hans-light.png" width="760" alt="列表模式与打开的工坊">
</picture>

## 安装

需要 macOS 14 或更高版本，支持 Apple 芯片与 Intel。转换视频和音频需要 FFmpeg，用 Homebrew 安装时会一并装好：

```sh
brew tap dbarobin/recoden https://github.com/dbarobin/recoden
brew install --cask dbarobin/recoden/recoden
```

也可以从[最新 Release](https://github.com/dbarobin/recoden/releases/latest) 下载 `Recoden-x.y.z.dmg`，首次打开时 Recoden 会帮你安装 FFmpeg。

**首次打开。** Recoden 尚未使用付费开发者证书签名，macOS 可能会拦截一次。请打开「系统设置 → 隐私与安全性」，点「仍要打开」。

## FFmpeg

Recoden 不附带 FFmpeg，会使用你指定的、由它下载的，或 Homebrew 安装的版本。

| 来源 | 说明 |
|---|---|
| `brew install ffmpeg` | 推荐，但不能烧录字幕 |
| `brew install ffmpeg-full` | 还可以烧录字幕 |
| 在 Recoden 中下载 | 第三方项目 [ffmpeg-static](https://github.com/eugeneware/ffmpeg-static) 的构建，经 SHA-256 校验，版本比 Homebrew 旧 |

如果你的 FFmpeg 不含 WebP 支持，还需要 `brew install webp`。缺少组件时 Recoden 会提示。除 WebP 外的图片以及 PDF 无需 FFmpeg。

## 与其他应用配合

```sh
recoden film.mkv --preset hevc
open "recoden://add?path=/Users/me/film.mkv&preset=hevc"
```

Homebrew 会安装 `recoden` 命令。在访达中，右键点按文件并选择「服务 → 使用 Recoden 转换」即可。

`recoden://` 链接只能指定本机文件和你的预设，不能设置 FFmpeg 参数或输出目录。可在「设置 → 高级」中关闭这类任务的自动开始。

## 隐私

所有转换都在本机完成。Recoden 没有统计、没有账号、没有服务器。只有两种情况会联网：向 GitHub 查询更新（默认关闭），以及你要求安装 FFmpeg 时。

| 权限 | 使用时机 |
|---|---|
| 通知 | 首次有转换在后台完成时 |
| 自动化（音乐、TV） | 开启「添加到 Apple 媒体应用」时 |

## 须知

- 除非你主动要求，否则不会改动原始文件，也不会覆盖已有文件，重名时自动编号。
- 取消、退出，或崩溃后重新打开时，都会清理未完成的文件。
- DVD 预设生成供 DVD 制作软件使用的 `.mpg` 文件，不会刻录光盘。
- 无法转换受 **DRM** 保护的文件。
- 目前在 macOS 27.3（Apple 芯片）上测试过，欢迎[反馈](https://github.com/dbarobin/recoden/issues)旧系统和 Intel Mac 上的情况。

## 参与贡献

发现问题请[提交 Issue](https://github.com/dbarobin/recoden/issues)。从源码构建请看 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 支持

如果 Recoden 帮到了你，欢迎[在 GitHub 上赞助我](https://github.com/sponsors/dbarobin)，或[在 Ko-fi 请我喝杯咖啡](https://ko-fi.com/robinwen)。

## 许可证

[MIT](LICENSE)。FFmpeg 是独立程序，遵循其自身的[许可证](https://ffmpeg.org/legal.html)。
