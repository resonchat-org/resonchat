# 07 — 许可证与发布检查

ResonChat 自有代码使用 **AGPL-3.0-or-later**，见仓库根目录的 [LICENSE](../LICENSE)。第三方代码保留原许可证。

## 直接依赖与来源

以下清单用于定位许可文件。版本以 [pubspec.lock](../app/pubspec.lock)、Rust 锁文件和 Git 子模块提交为准。上游地址见[子模块说明](../vendor/README.md)。

| 组件 | 许可证 | 备注 |
|---|---|---|
| moxxmpp | **GPL-3.0** | 上游 MIT 声明见 `vendor/moxxmpp/LICENSE.upstream` |
| flutter_webrtc、webrtc_interface | MIT | 分发时同时保留平台 WebRTC 原生库及其第三方许可声明 |
| livekit_client | Apache-2.0 | MatrixRTC 媒体和 Web 加密 worker |
| FluffyChat MatrixRTC 适配代码 | AGPL-3.0-or-later | 保留原作者及贡献者声明，见 app/lib/protocols/matrix/rtc |
| omemo_dart | MIT | |
| Telegram for Android（输入栏等移植组件） | **GPL-2.0-or-later** | 来源标注见对应文件头 |
| moxlib | **GPL-3.0** | `vendor/moxxmpp/LICENSE` |
| `cryptography` (Dart) | Apache-2.0 | 以包内 LICENSE 为准 |
| `libsignal_protocol_dart` | GPL-3.0 | 经典 OMEMO 依赖 |
| `omemo_pq` | AGPL-3.0-only | `vendor/pq-omemo-2/LICENSE` |
| drift | MIT | |
| SQLCipher（经 sqlite3 hooks） | BSD-style | 使用 OpenSSL |
| flutter_secure_storage | BSD-3-Clause | |
| riverpod / flutter_riverpod | MIT | |
| `matrix-dart-sdk` | AGPL-3.0-or-later | `vendor/matrix-dart-sdk` |
| `materialyoucolor` | MIT | 品牌资源生成工具 |

## 发布检查

- 检查本次构建使用的子模块提交与源码，保留上游文件头、版权声明、NOTICE 和修改说明。
- 核对打包的原生库与 Web 资源，包括 SQLCipher、`omemo_pq`、vodozemac、Drift worker 和 SQLite Wasm，检查对应版本的许可文件。
- 在 Release 中提供对应源码、子模块版本与构建脚本。手动补发附件时记录实际构建提交。
- 使用[项目品牌资源](13-branding.md)。区分 Android 预览签名、未签名 macOS 构建与其他平台产物，发布流程见[开发指南](../README.dev.md)。
- 发布说明应标明 PQ 扩展的审计状态、备份边界和[已知限制](08-risks-open-questions.md)。
