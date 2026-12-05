# Nimpo 日语（iPhone 和 Mac 版）

给中文母语者的日语口语和听力 App：每天几个 3 分钟的小单元，按 FSRS-5 排复习，场景从便利店、车站到闲聊。iPhone 和 Mac 共用一套代码，登录后进度同步。

- **下载**：https://mingshanhe.github.io/Nimpo/ （Mac 版 .dmg、iPhone 网页安装；装好后在 设置 → 更新 里检查更新）
- **装和设置**：[docs/SETUP.md](docs/SETUP.md)（Mac 版打包、GitHub 编译 iPhone 版、同步服务器、AI）
- **课程内容格式**：[Content/README.md](Content/README.md)

## 目录

| 路径 | 内容 |
|---|---|
| `Sources/NimpoCore` | 学习引擎：课程模型、FSRS-5、出题、一节课的流程、定位测试、统计、本机存储（SQLite）、同步、备份、AI 请求。不依赖界面，Mac 和 iPhone 共用 |
| `Sources/NimpoKit` | SwiftUI 界面和系统服务（音频、语音识别、提醒、钥匙串、登录），以及打包进 App 的课程和音频 |
| `Sources/NimpoMac` | Mac 版入口 |
| `Sources/NimpoChecks` | 自检：`swift run NimpoChecks` |
| `App/` | Xcode 工程定义（XcodeGen）：iPhone App、主屏小组件、Mac App |
| `Content/` | 课程源文件（12 个场景单元、假名表） |
| `tools/` | 课程校验、合并、合成音频 |
| `supabase/schema.sql` | 同步服务器的表、合并规则和权限 |
| `scripts/` | 打包 Mac 版、生成图标 |

## 常用命令

```bash
swift run NimpoChecks
```

```bash
scripts/build-mac-app.sh && scripts/make-dmg.sh
```

```bash
python3 tools/course.py validate && python3 tools/course.py build
```
