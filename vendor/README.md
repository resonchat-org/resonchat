# vendor/ — 上游 fork（git 子模块）

本目录内的代码是上游库的**本地 fork**，以 **git 子模块** 纳入本仓库（见根目录 `.gitmodules`）。克隆时使用 `git clone --recurse-submodules`，或之后 `git submodule update --init --recursive`。

`app/pubspec.yaml` 通过本地路径引用 `moxxmpp`、`omemo_dart` 和 `pq-omemo-2/dart`。其中 `moxxmpp` 只依赖经典 OMEMO 库 `omemo_dart`，由应用层协调两条加密轨道。

## XMPP 和经典 OMEMO 的上游来源

| 目录 | 上游 | 许可证 |
|---|---|---|
| `moxxmpp` | https://codeberg.org/moxxy/moxxmpp | GPL-3.0（上游 MIT） |
| `omemo_dart` | https://github.com/PapaTutuWawa/omemo_dart | MIT |
| `moxxmpp/lib/src/util/result.dart` | https://codeberg.org/moxxy/moxlib | **GPL-3.0** |

## 模块分工

- `moxxmpp` 负责 XMPP 连接、TCP 和 WebSocket 传输、host-meta 发现、MAM 和经典 OMEMO 的协议处理。MAM 来自上游的 `feat/mam` 分支。合入的 `Result` 来自 moxlib，许可证见 `moxxmpp/LICENSE`，上游 moxxmpp 的 MIT 原文见 `moxxmpp/LICENSE.upstream`。
- `omemo_dart` 通过 `libsignal_protocol_dart` 管理经典 OMEMO 的设备、会话和加解密。应用侧的 Conversations 方言适配位于 `app/lib/crypto/axolotl/`。
- `pq-omemo-2/dart` 提供 `omemo_pq`。其构建钩子会编译 Rust 库，构建需要 `protoc`。
- `app/lib/crypto/dual/` 负责双轨设备发现、信任状态和选轨。

应用构建仅需在 `app/` 中运行 Drift 代码生成。子模块中的示例和独立集成测试不参与应用构建。
