# vendor/ — Git 子模块

本目录包含应用依赖的本地 fork 和品牌资源生成工具，均以 Git 子模块纳入仓库（见根目录 `.gitmodules`）。克隆时使用 `git clone --recurse-submodules`，或之后 `git submodule update --init --recursive`。

`app/pubspec.yaml` 通过本地路径引用 `moxxmpp`、`omemo_dart`、`pq-omemo-2/dart` 和 `matrix-dart-sdk`。其中 `moxxmpp` 只依赖经典 OMEMO 库 `omemo_dart`，由应用层协调两条加密轨道。

## 上游来源

| 目录 | 上游 | 许可证 |
|---|---|---|
| `moxxmpp` | https://codeberg.org/moxxy/moxxmpp | GPL-3.0（上游 MIT） |
| `omemo_dart` | https://github.com/PapaTutuWawa/omemo_dart | MIT |
| `moxxmpp/lib/src/util/result.dart` | https://codeberg.org/moxxy/moxlib | **GPL-3.0** |
| `pq-omemo-2` | https://codeberg.org/monocles/pq-omemo-2 | AGPL-3.0-only |
| `matrix-dart-sdk` | https://github.com/famedly/matrix-dart-sdk | AGPL-3.0-or-later |
| `materialyoucolor` | https://github.com/T-Dynamos/materialyoucolor-python | MIT |

## 模块分工

- `matrix-dart-sdk` 负责同步、房间事件、设备验证和加密会话。应用注入 HTTP 客户端与 `DriftMatrixStore`，统一管理网络与账号库，详见[账号文档](../docs/14-accounts.md)。
- `materialyoucolor` 供 `scripts/m3_theme.py` 生成品牌颜色，独立于 Flutter 运行时。

- `moxxmpp` 负责 XMPP 连接、TCP 和 WebSocket 传输、host-meta 发现、MAM 和经典 OMEMO 的协议处理。MAM 来自上游的 `feat/mam` 分支。合入的 `Result` 来自 moxlib，许可证见 `moxxmpp/LICENSE`，上游 moxxmpp 的 MIT 原文见 `moxxmpp/LICENSE.upstream`。
- `omemo_dart` 通过 `libsignal_protocol_dart` 管理经典 OMEMO 的设备、会话和加解密。应用侧的 Conversations 方言适配位于 `app/lib/protocols/xmpp/encryption/omemo/`。
- `pq-omemo-2/dart` 提供 `omemo_pq`。其构建钩子会编译 Rust 库，构建需要 `protoc`。
- `app/lib/protocols/xmpp/encryption/` 负责双轨设备发现、信任状态和选轨。

构建前按[开发指南](../README.dev.md)准备 Rust、Drift 和相应平台资源。子模块中的示例和独立集成测试不参与应用构建。

- 语音和视频通话使用 moxxmpp 的 Jingle 与 SDP 转换，以及 matrix-dart-sdk 的成员状态与加密设备消息接口。MatrixRTC 媒体由 LiveKit 处理。Flutter 媒体和权限集成由主应用负责，见[通话说明](../docs/16-voice-calls.md)。
