<div align="center">

<img src="app/assets/icons/app_icon_192.png" width="96" height="96" alt="ResonChat logo">

# ResonChat

[![License: AGPL v3](https://img.shields.io/badge/license-GNU/AGPLv3-blue.svg)](https://www.gnu.org/licenses/agpl-3.0)
[![Build Status](https://github.com/resonchat-org/resonchat/actions/workflows/ci.yml/badge.svg)](https://github.com/resonchat-org/resonchat/actions)

[English](README.md) | 中文

</div>

ResonChat 是用 Flutter 开发的多账号聊天客户端。你可以同时登录 **XMPP 和 Matrix**，在同一个聊天列表里处理私聊和群聊。每条消息都通过所属账号发送，两种网络之间没有自动转发。

![ResonChat 桌面端和移动端的聊天列表与对话界面](app/assets/screenshots/overview.png)

**开发者预览版**可能引入不兼容的本地数据变更。[monocles](https://codeberg.org/monocles/monocles_chat) 设计的实验性 XMPP 扩展 PQ-OMEMO2 尚未经过独立审计，请勿用于高度敏感的通信。

> [!CAUTION]
> **请勿使用 conversations.im 等启用了反垃圾机制的 XMPP 服务器登录。** 部分服务器会将开发版的流量误判为垃圾消息，可能导致账号被封禁。

## 特性

- **聊天** · 搜索消息、按需翻译单条消息、保存草稿、回复、转发、查看消息串，发送图片、文件和语音。
- **[语音和视频通话](docs/src/content/docs/getting-started/user-guide.mdx#make-a-call)** · 支持 XMPP 私聊语音，以及 Matrix 私聊和群聊的语音、视频通话。在设置的隐私栏开启，默认关闭。WebRTC 可能绕过代理并暴露 IP。
- **联系人与群聊** · 在书签中查找群聊，集中处理邀请和验证请求，按协议管理成员与权限。
- **XMPP** · 支持花名册、MUC 群聊、MAM 历史同步、兼容 Conversations 的经典 OMEMO，以及供兼容设备使用的 PQ-OMEMO。
- **Matrix** · 支持加密房间、设备验证、密钥恢复、公开房间目录、加入申请和 Space 层级管理。
- **自动化与网络** · 可设置私聊自动回复。原生应用支持全局 SOCKS5 代理。

## 安装

从 [GitHub Releases](https://github.com/resonchat-org/resonchat/releases) 选择对应平台的附件。

- **Android** · 按设备架构选择 arm64 或 x86_64 APK，也可使用下方的 Obtainium 配置。
- **Linux x86_64** · 选择 `.deb`、`.rpm` 或 AppImage。AppImage 需要可执行权限，语音播放依赖系统的 GStreamer 插件。
- **Windows x86_64** · 运行 `*-setup.exe` 安装，或运行 `*-portable.exe` 选择解压目录，之后直接打开目录中的 `resonchat.exe`。两种方式共用当前 Windows 用户的应用数据。
- **macOS** · Apple 芯片选 arm64，Intel 选 x86_64。DMG 中的应用未经签名。
- **Web** · 将 `*-wasm.tar.gz` 解压到 HTTPS 静态站点，保留目录结构。
- **iOS** · 暂无预编译安装包，需使用 Xcode 从源码构建。

### Android 自动更新

[Obtainium](https://github.com/ImranR98/Obtainium) 可以从 GitHub Releases 安装应用并自动检查更新。

[![Get it on Obtainium](https://img.shields.io/badge/Get_it_on-Obtainium-3DDC84?logo=android&logoColor=white)](https://apps.obtainium.imranr.dev/redirect?r=obtainium://app/%7B%22id%22%3A%22org.resonchat.resonchat%22%2C%22url%22%3A%22https%3A%2F%2Fgithub.com%2Fresonchat-org%2Fresonchat%22%2C%22author%22%3A%22resonchat-org%22%2C%22name%22%3A%22ResonChat%22%2C%22additionalSettings%22%3A%22%7B%5C%22includePrereleases%5C%22%3Atrue%2C%5C%22fallbackToOlderReleases%5C%22%3Atrue%2C%5C%22autoApkFilterByArch%5C%22%3Atrue%2C%5C%22filterReleaseTitlesByRegEx%5C%22%3A%5C%22%5E%28Nightly%20%7Cnightly-%29%5C%22%2C%5C%22invertReleaseTitlesFilter%5C%22%3Atrue%7D%22%7D)

此配置包含预发布版本，但排除每夜测试版。Obtainium 会自动选择适合设备的 APK。

<details>
<summary>链接内置的配置，以及手动添加方式</summary>

```json
{"id":"org.resonchat.resonchat","url":"https://github.com/resonchat-org/resonchat","author":"resonchat-org","name":"ResonChat","additionalSettings":"{\"includePrereleases\":true,\"fallbackToOlderReleases\":true,\"autoApkFilterByArch\":true,\"filterReleaseTitlesByRegEx\":\"^(Nightly |nightly-)\",\"invertReleaseTitlesFilter\":true}"}
```

在 Obtainium 中手动添加源 `https://github.com/resonchat-org/resonchat`，打开 **含预发布（Include pre-releases）** 与 **按架构自动选择（Auto-select by architecture）**，并排除匹配 `^(Nightly |nightly-)` 的发布标题，效果相同。

</details>

每夜测试版使用 `nightly-YYYYMMDD` 预发布标签，同日重打时追加 `.2`、`.3` 等序号。Android 仅提供 arm64 APK。它与稳定版使用相同的应用 ID（`org.resonchat.resonchat`），因此这个按钮会把已有的 ResonChat Obtainium 条目切换到每夜测试版，而不是创建一个没有图标的重复条目：

[![Get nightly ResonChat on Obtainium](https://img.shields.io/badge/Get_Nightly_on-Obtainium-3DDC84?logo=android&logoColor=white)](https://apps.obtainium.imranr.dev/redirect?r=obtainium://app/%7B%22id%22%3A%22org.resonchat.resonchat%22%2C%22url%22%3A%22https%3A%2F%2Fgithub.com%2Fresonchat-org%2Fresonchat%22%2C%22author%22%3A%22resonchat-org%22%2C%22name%22%3A%22ResonChat%20Nightly%22%2C%22additionalSettings%22%3A%22%7B%5C%22includePrereleases%5C%22%3Atrue%2C%5C%22fallbackToOlderReleases%5C%22%3Atrue%2C%5C%22autoApkFilterByArch%5C%22%3Atrue%2C%5C%22filterReleaseTitlesByRegEx%5C%22%3A%5C%22%5E%28Nightly%20%7Cnightly-%29%5C%22%2C%5C%22sortMethodChoice%5C%22%3A%5C%22date%5C%22%7D%22%7D)

<details>
<summary>链接内置的每夜版配置，以及手动添加方式</summary>

```json
{"id":"org.resonchat.resonchat","url":"https://github.com/resonchat-org/resonchat","author":"resonchat-org","name":"ResonChat Nightly","additionalSettings":"{\"includePrereleases\":true,\"fallbackToOlderReleases\":true,\"autoApkFilterByArch\":true,\"filterReleaseTitlesByRegEx\":\"^(Nightly |nightly-)\",\"sortMethodChoice\":\"date\"}"}
```

手动方式是在已有的 Obtainium 条目中，将 **按发布标题正则表达式筛选**（Filter release titles by regular expression）设为 `^(Nightly |nightly-)`，并打开 **含预发布（Include pre-releases）** 与 **按架构自动选择（Auto-select by architecture）**。点击上方的稳定版按钮可将同一条目切回稳定版。

</details>

预览版 APK 使用 debug 密钥签名。签名不一致时 Android 会拒绝覆盖安装。**卸载会删除本地数据**，请先确认能恢复所需的密钥和记录。

## 开始使用

1. 在登录页选择协议。XMPP 填写完整 JID（`alice@example.org`），Matrix 填写完整用户 ID（`@alice:example.org`）。通常可留空主机。服务器开放注册时，也可以选择“创建账号”。
2. 从联系人发起私聊，或用群聊地址加入房间。要同时使用另一个账号，在账号列表中添加并启用它。
3. 在会话详情中检查加密设置。Matrix 换设备后可在账号页验证设备、恢复已有密钥备份。XMPP 请检查对方设备支持的加密方式。

在线翻译服务会收到你选择翻译的消息原文。如果为某个会话开启自动翻译，服务商还会收到你在该会话中看到的、符合翻译条件的外文来信，包括已解密的消息和翻看的历史消息。

## 开发

首次构建请先安装[目标平台的依赖](docs/src/content/docs/development/index.mdx#prerequisites)，并在克隆时包含子模块。

### 环境要求

- [Flutter](https://docs.flutter.dev/get-started/install) stable（与 [`app/pubspec.yaml`](app/pubspec.yaml) 一致：Dart 3.13.4+）
- Android 开发：JDK 21、Android SDK（运行/打包 APK 时需要）
- Rust（rustup）和 `protoc`。Android 和 Web 构建前分别运行 `./scripts/setup_rust.sh --android all` 和 `./scripts/setup_rust.sh --web`。

### 1. 克隆仓库与子模块

```bash
git clone --recurse-submodules https://github.com/resonchat-org/resonchat
cd resonchat
./scripts/setup_rust.sh
```

### 2. 构建并运行应用

```bash
cd app
flutter pub get
python3 tool/generate_emoji.py  # Python 3.9+，Windows 下可用 python
dart run build_runner build   # 生成 drift：database.g.dart 等
flutter run                   # 连接设备或模拟器
```

## 进一步阅读

- [开发指南](README.dev.md) · 工具链、测试、打包与发布
- [架构总览](docs/src/content/docs/development/architecture.mdx) · [账号、代理与 Matrix 验证](docs/src/content/docs/getting-started/user-guide.mdx) · [XMPP 加密选择](docs/src/content/docs/development/encryption.mdx)
- [英文文档](docs/README.md) · [已知限制](docs/src/content/docs/index.mdx#preview-limitations)

## 许可证

ResonChat 自有代码采用 [AGPL-3.0-or-later](LICENSE)。第三方来源与许可见[依赖与许可清单](docs/src/content/docs/reference/licensing.mdx#dependency-notices)。
