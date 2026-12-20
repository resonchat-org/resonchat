# 04 — 加密实现与存储

## 1. 三种加密实现

- **XMPP 经典 OMEMO** 由 `moxxmpp` 处理协议，`omemo_dart` 维护会话，应用侧适配见 [omemo](../app/lib/protocols/xmpp/encryption/omemo/)。
- **XMPP PQ-OMEMO** 由 [pq_omemo](../app/lib/protocols/xmpp/encryption/pq_omemo/) 调用 `omemo_pq`，两种 OMEMO 独立维护身份、设备与会话。报文见 [02](02-protocol-pqomemo.md)，发送条件见 [10](10-track-selection.md)。
- **Matrix** 由 Matrix SDK 和 vodozemac 处理设备与加密会话。房间加密使用 Megolm。[Matrix 加密适配器](../app/lib/protocols/matrix/encryption/)检查发送条件并从事件读取加密状态。

历史消息的标记通过 [MessageSecurity](../app/lib/domain/messaging/security.dart) 映射，显示逻辑见 [message_security.dart](../app/lib/ui/chat/message_security.dart)。

## 2. 平台构建

安装 rustup、`protoc` 和平台工具链后，按[开发指南](../README.dev.md)初始化依赖。Android 示例从仓库根目录运行。

```bash
./scripts/setup_rust.sh --android all
./scripts/build_android.sh --release --abi arm
```

`vendor/pq-omemo-2/dart` 的构建钩子通过 Cargo 编译 `omemo_pq_frb`。Matrix 原生库由 `flutter_vodozemac` 提供。Web 构建还需要 wasm-pack，`scripts/build_web.sh` 会准备 Drift 与 vodozemac 资源。下载与校验方式见[账号文档](14-accounts.md#验证)。

## 3. 数据库与本地备份

- [原生连接](../app/lib/persistence/database_connection_io.dart)将全局偏好与每个账号保存在不同的 SQLCipher 文件中。数据库口令由 `FlutterSecureStorage` 保存。打开时检查 `cipher_version` 并读表验证密钥，安全存储不可用时拒绝创建或打开明文库。
- [Web 连接](../app/lib/persistence/database_connection_web.dart)使用浏览器站点存储。清除站点数据会清除本地状态。原生 SQLCipher 文件的保护方式不适用于此处。
- [本地备份](../app/lib/persistence/backup_format.dart)按允许列表导出 JSON，包含明文消息。妥善保存导出文件。备份不含设备密钥、Matrix 事件或 SDK 状态。
- Matrix 恢复已有密钥备份与导入聊天记录是两条独立路径。换机验收应分别检查设备验证和历史事件解密。

## 4. 验证

应用层分别运行 [XMPP 加密测试](../app/test/protocols/xmpp/encryption/)、[Matrix 适配测试](../app/test/protocols/matrix/)与[持久化测试](../app/test/persistence/)。本机动态库加载与房间加密收发另见 [Matrix 冒烟测试](14-accounts.md#验证)。
