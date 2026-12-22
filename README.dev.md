# ResonChat — 构建、测试与本地开发

## 首次准备

在仓库根目录执行以下命令。新克隆可直接使用 [README 中的递归克隆命令](README.zh.md)。

```bash
git submodule update --init --recursive
flutter doctor -v
./scripts/setup_rust.sh
```

- 使用 Flutter stable，Dart 版本满足 [app/pubspec.yaml](app/pubspec.yaml) 的 `^3.13.4`。先安装 rustup 和 `protoc`。`setup_rust.sh` 读取 `vendor/pq-omemo-2/rust-toolchain`，无参数时准备宿主平台。
- Android 使用 JDK 21、Android SDK（compileSdk 至少 36）及 NDK。先运行 `./scripts/setup_rust.sh --android all`。单 ABI 可指定 `arm` 或 `x86`。
- Linux 桌面需要 GTK、libsecret 和 GStreamer 开发包。Debian / Ubuntu 的安装命令见[平台打包](#linux-打包)。语音播放还需要运行时插件，打包依赖由 [linux_pkg_deps.sh](scripts/linux_pkg_deps.sh) 维护。
- Web 先运行 `./scripts/setup_rust.sh --web` 安装 Wasm 目标和 wasm-pack，再按下文准备浏览器资源。
- Windows 打包需要 Visual Studio C++ 工具链与 Inno Setup 6。macOS 和 iOS 使用 Xcode。各平台的工具安装与目标架构可对照 [CD](.github/workflows/cd.yml) 和 `scripts/build_*.sh`。

## 代码入口

Flutter 工程在 `app/`。四个 Dart 路径依赖和品牌工具的来源见 [vendor](vendor/README.md)。下面的路径相对 `app/lib/`。

- `account/` 管理账号启停、会话和数据库生命周期。`domain/` 定义跨协议数据与服务契约，`state/` 用 Riverpod 汇总账号、会话、未处理请求和消息流。
- `protocols/xmpp/` 和 `protocols/matrix/` 从各自的 `session.dart` 接入。连接、联系人、历史、发送和协议专属加密在这里实现。协议特有的 Provider 放在 `state/xmpp/` 或 `state/matrix/`。
- `persistence/` 管理全局偏好库和每账号的 Drift 库。Matrix SDK 通过 `protocols/matrix/store.dart` 写入同一账号库，消息只保留一份。`net/` 提供代理和连接工厂。
- `ui_core/` 管理布局、导航、桌面窗口和主题。
- `ui_features/` 按功能组织。复杂页面由 ViewModel 协调状态和动作，简单组件直接消费 Provider。房间权限、设备验证等专属视图放在对应功能的协议子目录。文案在 `l10n/` 维护。
- 排查跨账号问题时从 `ChatRef` 开始，检查本地账号 ID 和会话 ID 是否一起传递。详见[账号与协议适配](docs/14-accounts.md)。

## 常用命令

```bash
# 应用侧（在 app/ 下）
cd app
flutter pub get
python3 tool/generate_emoji.py  # Python 3.9+，Windows 下可用 python
dart run build_runner build          # 生成 drift 代码（database.g.dart）
dart format --output=none --set-exit-if-changed lib test integration_test tool
dart analyze lib test integration_test tool
flutter test                         # app/test/ 下的全部测试
flutter run -d linux                 # 或换成 flutter devices 中的目标
flutter gen-l10n                     # 修改 ARB 后更新本地化代码
```

### 格式化与打包

在仓库根目录运行。格式化脚本会改写导入和 Dart 源文件。默认只处理主库，指定子模块时每次仅处理一个。

```bash
./scripts/format.sh
./scripts/format.sh vendor/matrix-dart-sdk

./scripts/build_android.sh           # mipmap + flutter build apk
./scripts/build_ios.sh               # 1024 图标 + flutter build ios
./scripts/build_macos.sh             # 各档图标 + flutter build macos + 本机架构 DMG
./scripts/build_web.sh               # tool/prepare_web_assets + flutter build web --wasm
./scripts/build_appimage.sh          # Linux AppImage（需 GTK 3 等桌面依赖）
./scripts/build_deb_rpm.sh           # Linux deb / rpm
```

```powershell
.\scripts\build_windows.ps1          # Windows Inno Setup（需 VS C++ + Inno Setup 6）
```

### Linux 打包

Linux 发布包在 Ubuntu 22.04 容器中构建。CD 使用 `scripts/test_linux_launcher.sh` 检查主程序、插件和预编译库能否在该环境中加载。直接在较新的系统上打包可能提高 glibc 和 libstdc++ 版本要求。

Linux 构建需要 Flutter 桌面工具链和 GStreamer 开发包。AppImage 使用系统的 GStreamer 插件播放语音。Debian / Ubuntu 用户可安装以下依赖。

```bash
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libsecret-1-dev \
  libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev \
  gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-libav

./scripts/build_appimage.sh
# → app/build/resonchat-<version>-x86_64.AppImage
chmod +x app/build/resonchat-*-x86_64.AppImage
./app/build/resonchat-*-x86_64.AppImage
```

Debian / RPM（同一 release bundle；打包工具会扫描链接库，命令行工具和播放插件依赖见 `scripts/linux_pkg_deps.sh`）：

```bash
sudo apt install dpkg-dev rpm
./scripts/build_deb_rpm.sh          # 或 --skip-build 复用已有 bundle
# → app/build/resonchat_<version>_x86_64.deb
#   app/build/resonchat-<version>-1.x86_64.rpm
```

### 底层测试放在哪里

| 目录 | 验证的行为 |
|---|---|
| `vendor/moxxmpp/test` | TCP 字节流、XML 分片、连接、收发队列、IQ 应答和写失败清理 |
| `vendor/moxxmpp/test/xeps` | 按 XEP 编号验证协议行为，包括流恢复、历史分页、消息副本、OMEMO 报文和回复标记 |
| `vendor/omemo_dart/test` | 经典 OMEMO 的密钥、会话、设备快照、收件设备去重和加解密，不依赖 XMPP 连接 |
| `app/test` | 双协议适配、设备信任、消息展示、持久化和账号生命周期 |
| `app/integration_test` | 需要真实账号或服务端的互通验证，单独运行 |

在负责该行为的包中保留回归测试。跨包测试检查交接结果，例如流恢复时比较首次发送和重发的 XML，算法测试则在加密库中验证密文能否解开。

在仓库根目录执行以下命令，分别解析依赖并运行底层测试。

```bash
for package in omemo_dart moxxmpp; do
  (cd "vendor/$package" && dart pub get && dart test) || exit 1
done
```

[应用测试目录](app/test/README.md)按行为划分。`flutter test` 不运行 `tool/` 或 `integration_test/` 下的测试。Matrix 模拟服务器测试需要先构建 vodozemac，见[冒烟测试步骤](docs/14-accounts.md#验证)。

在 Linux 单独运行 `omemo_pq` 的 Dart 测试时，先按 [CI](.github/workflows/ci.yml) 构建并指定动态库。在仓库根目录执行以下命令。

```bash
(
  set -e
  cd vendor/pq-omemo-2/dart
  dart pub get
  host=$(rustc --print host-tuple)
  cargo build --manifest-path rust/Cargo.toml --locked --release --target "$host" --target-dir rust/target
  export OMEMO_PQ_LIBRARY="$PWD/rust/target/$host/release/libomemo_pq_frb.so"
  test -s "$OMEMO_PQ_LIBRARY"
  dart test
)
```

CI 和 CD 共用 [prepare-app](.github/actions/prepare-app/action.yml) 安装 Flutter、生成源码。
传入 `rust-cache-key` 后还会准备 Rust 工具链和缓存。Web 构建和校验共用
[build-web](.github/actions/build-web/action.yml)。单文件发布包由
[upload-package](.github/actions/upload-package/action.yml) 统一命名并上传，Linux 各格式独立校验后一起上传。

### 发布（CD）

GitHub 上 **Publish a release**（或 `gh release create vX.Y.Z`）会触发
`.github/workflows/cd.yml`：打两份 release APK（arm64 / x86_64）+ x86_64
AppImage / .deb / .rpm + Windows setup + 未签名的 macOS DMG（arm64 与 x86_64）+
Web（`--wasm`）tar.gz，并挂到该 Release 的 Assets。iOS 不打：未签名的真机包
不能安装也不能运行。产物名形如
`resonchat-<tag>-arm64.apk` /
`resonchat-<tag>-x86_64.apk` /
`resonchat-<tag>-x86_64.AppImage` /
`resonchat-<tag>-x86_64.deb` /
`resonchat-<tag>-x86_64.rpm` /
`resonchat-<tag>-x86_64-setup.exe` /
`resonchat-<tag>-arm64.dmg` /
`resonchat-<tag>-x86_64.dmg` /
`resonchat-<tag>-wasm.tar.gz`。

部分构建失败时，CD 仍会上传通过检查的产物，工作流保留失败状态。Linux 三种包共用一次编译，分别打包和检查。取消工作流会跳过尚未开始的发布。

手动触发 `gh workflow run CD -f tag=0.0.4` 时，工作流构建所选分支的代码，将附件上传到指定 Release。排查补发产物时要核对构建运行对应的提交。

本地单 ABI：`./scripts/build_android.sh --release --abi arm` 或 `--abi x86`。

> 当前 release APK 仍用 debug 签名（`app/android/app/build.gradle.kts`）；上架
> 商店前需换成正式 keystore。

### opencode 自动化

三个入口共用 [run-opencode.yml](.github/workflows/run-opencode.yml)。
工作流先校验触发者的组织成员身份，再检出代码，通过 OpenCode GitHub App 和 OIDC 认证。
模型由 runner 内的 `commandcode-proxy` 经 `opencode.json` 的 `ccproxy` provider 提供。

| 工作流 | 触发 | 作用 |
|---|---|---|
| `.github/workflows/opencode.yml` | issue / PR 评论里包含 `/oc` 或 `/opencode` | 在该评论下按指令执行任务（回复、建分支、提 PR） |
| `.github/workflows/opencode-triage.yml` | 新 issue（`opened`，未带 `opencode` 标签） | 自动分类、补充文档链接与处理建议 |
| `.github/workflows/opencode-solve.yml` | issue 带上 `opencode` 标签 | 自动实现修复，跑 `dart analyze` / `flutter test` 后提 PR 并引用该 issue |

### 应用图标

单一源：`assets/icons/app_icon.png`，正式图用 **1024×1024**。web / Linux
窗口直接读 `assets/icons/`；AppImage 打包时生成 hicolor；Windows 用
`app_icon.ico`（`Runner.rc` / Inno Setup）。其余平台在打包脚本里从这张图缩放，
生成物不进仓库：Android mipmap 在 `./scripts/build_android.sh`；iOS 只放这一张
1024（`./scripts/build_ios.sh`，Xcode 再缩小图标）；macOS 各档尺寸在
`./scripts/build_macos.sh`。Xcode 工程引用 `assets/icons/ios` 与
`assets/icons/macos` 下的 `AppIcon.xcassets`，不在 `ios/`、`macos/` 里再放一份。

### Web 存储

同一套 Drift `AppDatabase`（表结构与查询）在两端复用：

| 平台 | 连接 | 物理存储 |
|---|---|---|
| 原生 | `database_connection_io.dart` → SQLCipher 加密文件 | 本地文件 |
| Web | `database_connection_web.dart` → `WasmDatabase.open` | OPFS，否则 IndexedDB |

条件导入入口：`lib/persistence/database_connection.dart`。

运行 `flutter pub get` 后，在仓库根目录执行 `./scripts/build_web.sh`。脚本按
`app/pubspec.lock` 准备 Drift 的 `sqlite3.wasm`、`drift_worker.js`，以及
Matrix 的 `web/vodozemac/`。这些资源都不进仓库。首次下载需要 curl 或 wget、
unzip 和 sha256sum 或 shasum。本地使用 `flutter run -d chrome` 前可执行
`./scripts/build_web.sh --prepare-only`。默认的 Wasm 构建可用
`./scripts/check_web_build.sh` 检查打包结果。

`omemo_pq` 在 web 上同样由构建钩子产出：`wasm-pack` 把 Rust crate 编成
`web/pkg/omemo_pq_frb{.js,_bg.wasm}`（不进仓库），dart2wasm（`--wasm`）与
dart2js 都能加载。

XMPP 传输同样条件导入（`lib/protocols/xmpp/connection/socket/xmpp_socket.dart`）：

| 平台 | 实现 |
|---|---|
| 原生 | TCP + SOCKS5（`package:moxxmpp/socket_tcp.dart`） |
| Web | `moxxmpp` RFC 7395 WebSocket + XEP-0156 host-meta |

RFC 7395 framing / `WebSocketXmppSocket` 与 XEP-0156 在 `vendor/moxxmpp`（`rfcs/rfc_7395`、`xeps/xep_0156`），主库只做平台工厂。
登录页「主机」可填 `wss://…` 覆盖自动发现；SOCKS5 UI 在 web 上隐藏。

Matrix 原生连接使用应用注入的 HTTP 客户端，Web 使用浏览器网络栈。Web 站点需要允许访问目标 homeserver 的跨域请求。原生代理切换行为见[网络与代理](docs/14-accounts.md#网络与代理)。

## XMPP 调试注意事项

| 坑 | 现象 | 正确做法 |
|---|---|---|
| PubSub item id | 真实客户端把 bundle 挂在 `current` 上，moxxmpp 用设备号 | 取整节点，谁的 item 能解析就用谁 |
| `ShouldEncrypt` 回调 | moxxmpp 对**每个**出站 stanza 都问一次「要不要加密」 | 只对 `message` 回答；否则能力解析会为每个 PubSub IQ 再发 IQ，形成无界级联把登录饿死 |

## 验证工具

以下路径从仓库根目录计算。真实互通测试请使用专门的测试账号，避免在日志中暴露凭据。

| 工具 | 用途 |
|---|---|
| `scripts/smoke_test.sh <jid> <pass>` | 无人值守登录冒烟（`--dart-define` 注入凭据，仅 debug 生效） |
| `app/tool/m2_verify_conversations.sh <jid> <pass> <peer>` | **M2 验收**：发一条带唯一标记的加密消息，再抓第三方客户端的界面确认它解出来了 |
| `app/tool/send_text.dart <jid> <pass> <peer> <text>` | 绕开本客户端的明文发送工具，用来判定「服务器不路由」还是「客户端处理错」 |
| `app/tool/peek_pep.dart <jid> <pass> <peer>` | 直读对端 PEP 节点与自身 roster，并打印服务器原始 IQ 回复 |
| `app/integration_test/a_track_interop_test.dart` | 两个独立客户端实例跨服务器交换真实 OMEMO 消息（可复现回归） |
| `app/integration_test/m2_interop_test.dart` | 与真实客户端的能力协商全流程：读它的 bundle、判定轨道、发消息、等入站 |
| `app/tool/interop_probe.dart <jid> <pass> [peer]` | A 轨 bundle 线格式与 PEP 发布校验 |
| `app/integration_test/b_track_interop_test.dart` | **B 轨双账号真实互测**：PQ 加解密 + PEP 能力发现 |
| `app/tool/prepare_web_assets.sh` | 准备 Drift、vodozemac 的 Web 运行资源 |
| `app/tool/previews/` | 把 UI 渲染成 PNG 供设计评审 |
| `app/tool/matrix_smoke_test.dart` | 模拟 Matrix 登录、同步、加密发送、回显解密和设备恢复 |

## 语音和视频通话

参见[通话架构与验证](docs/16-voice-calls.md)。Linux 和 Windows 首次构建时 flutter_webrtc 的 CMake 脚本从 GitHub Releases 下载对应架构的 libwebrtc。Android 使用 Gradle 提供的 WebRTC 和 AudioSwitch。Web 需要 HTTPS 或 localhost 才能使用麦克风和摄像头。
