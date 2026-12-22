# 04 — 加密实现与存储

## 1. 三种加密实现

- **XMPP 经典 OMEMO** 由 `moxxmpp` 处理协议，`omemo_dart` 维护会话，应用侧适配见 [omemo](../app/lib/protocols/xmpp/encryption/omemo/)。
- **XMPP PQ-OMEMO** 由 [pq_omemo](../app/lib/protocols/xmpp/encryption/pq_omemo/) 调用 `omemo_pq`，两种 OMEMO 独立维护身份、设备与会话。报文见 [02](02-protocol-pqomemo.md)，发送条件见 [10](10-track-selection.md)。
- **Matrix** 由 Matrix SDK 和 vodozemac 处理设备与加密会话。房间加密使用 Megolm。[Matrix 加密适配器](../app/lib/protocols/matrix/encryption/)检查发送条件并从事件读取加密状态。

历史消息的标记通过 [MessageSecurity](../app/lib/domain/messaging/security.dart) 映射，显示逻辑见 [message_security.dart](../app/lib/ui_features/chat/message_security.dart)。

## 2. 平台构建

安装 rustup、`protoc` 和平台工具链后，按[开发指南](../README.dev.md)初始化依赖。Android 示例从仓库根目录运行。

```bash
./scripts/setup_rust.sh --android all
./scripts/build_android.sh --release --abi arm
```

`vendor/pq-omemo-2/dart` 的构建钩子通过 Cargo 编译 `omemo_pq_frb`。Matrix 原生库由 `flutter_vodozemac` 提供。Web 构建还需要 wasm-pack，`scripts/build_web.sh` 会准备 Drift 与 vodozemac 资源。下载与校验方式见[账号文档](14-accounts.md#验证)。

## 3. 数据库与本地迁移

- [原生连接](../app/lib/persistence/database_connection_io.dart)将全局偏好与每个账号保存在不同的 SQLCipher 文件中。数据库口令由 `FlutterSecureStorage` 保存。打开时检查 `cipher_version` 并读表验证密钥，安全存储不可用时拒绝创建或打开明文库。
- [Web 连接](../app/lib/persistence/database_connection_web.dart)使用浏览器站点存储。清除站点数据会清除本地状态。原生 SQLCipher 文件的保护方式不适用于此处。
- [本地迁移](../app/lib/migration/migration.dart)默认勾选所有账号，包括已停用账号。用户可取消勾选，所选账号共用文件密码和导出选项，每个账号依次保存一份加密的 `.resonbackup` 文件。取消保存会停止后续导出，已保存的文件保留。已停用账号在导出过程中保持停用。Alpha 只读取当前文件格式、应用版本和数据库版本，旧版明文 JSON 不可导入。以前生成的本地文件不会自动删除。
- [历史数据格式](../app/lib/migration/history_format.dart)定义迁移文件内的表、字段和校验规则。[历史数据读写](../app/lib/migration/history_store.dart)负责从账号数据库收集数据和合并导入。
- [文件封装](../app/lib/migration/codec.dart)当前为 `ResonChat\x02`，每个文件用独立随机盐和用户密码派生密钥。Argon2id 使用 16 字节盐、64 MiB 内存、3 次迭代、4 路并行。请分开保存密码与文件。
- [分块读写](../app/lib/persistence/encrypted_stream.dart)按顺序使用 AES-256-GCM，每块明文最多 256 KiB。块序号编码为 12 字节 nonce，文件头和块长度参与认证。必须读到认证通过的空结束块并且没有多余数据，才能提交事务。导入出错会回滚数据库并清理本次写入的附件。
- 历史和 Matrix 数据每页最多 128 行。JSON 分片后分别用 GZIP 压缩，附件直接按二进制分块。应用不限制迁移文件总大小，实际容量取决于文件系统、可用空间和浏览器配额。内存还需容纳单页数据、设备快照、单条外部 JSON 记录和附件路径索引。本地大附件缓存使用 `rc2_` 分块加密，仍可读取 `rc1_` 缓存。
- Linux、Windows 在目标目录写入临时文件再改名。Android、iOS、macOS 和 Web 先暂存密文，再交给系统或浏览器保存，需要预留临时存储空间。Web 使用浏览器私有文件系统，用户确认下载完成后才停用导出了身份的源账号。
- 「设置 → 消息 → 共享缓存上限」默认 1 GB（1024 MB），所有账号共用，包括停用账号。按缓存内容的字节数计算，不含数据库索引、空闲页、聊天附件和消息。启动或写入后合并检查，调低上限立即清理。优先淘汰头像，其次清理用户资料、在线状态、群简介和成员等可重建数据。头像只缓存首帧 PNG，最长边 128 像素，小图不放大。XMPP 使用源图片的哈希匹配版本。
- 默认导出本地历史，包括 Matrix 房间状态和事件。头像图片、XMPP 群成员、群简介、服务端通讯录副本及 Matrix 成员、在线状态和用户资料缓存始终留在本机。Matrix 身份迁移后重新进行初始同步。两项附加内容均需主动勾选。附件仅包含仍在本地且能关联到消息的文件。身份包含已有的 OMEMO 和 PQ OMEMO2 设备快照、私钥、预密钥、会话和发布记录，或 Matrix 登录令牌、设备和密钥状态。导出身份成功后停用源账号。请勿同时使用两份身份。
- 目标设备先添加并启用同一账号。导入普通历史会保留已有记录。身份恢复会替换对应设备状态，Matrix 还会替换原会话和缓存。只导入可信文件。Web 上恢复的附件使用当前会话的内存缓存。
- Conversations 和 monocles 的 `.ceb` v2–v5 导入会话、消息和能匹配的内置附件，跳过外部设备私钥和登录密码。v5 需要原恢复密钥。FluffyChat 的 `.fluffybackup` 需要同一账号和 homeserver，原会话令牌仍需有效。Element 和 Cinny 的 Megolm 文件需要原文件密码，导入时手动选择 Matrix 账号。
- CEB 和 Megolm 的认证信息在文件尾部。导入时用一次性密钥加密暂存，验证完整文件后再逐条解析。CEB 仍受源格式单次 AES-GCM 的长度限制。FluffyChat 按 SDK 导出顺序读取，先校验 `box_client`，再逐条恢复各表。
- Matrix 恢复已有密钥备份与导入聊天记录是两条独立路径。换机验收应分别检查设备验证和历史事件解密。

### 为什么顺序写入

monocles 逐条写入 JSON，将附件拆成带序号的记录，再经 GZIP 和加密流输出。FluffyChat 用 SDK 生成完整 JSON，再转换成字节数组。ResonChat 采用顺序写入，并借鉴 ZIP 数据描述符允许先写内容、后写结束信息的做法。导出时无需预先计算总长度或回写文件头。附件后有独立结束记录，整个文件还有经过认证的结束块。文件仍使用 ResonChat 格式，不能用 ZIP 工具解压。

[单标签解密](../app/lib/persistence/legacy_gcm.dart)仅用于导入 CEB 和读取旧附件缓存。这里保留了 Pointy Castle 4.0.0 的实现和许可，按 64 位记录密文位长，避免大文件长度被截断。升级依赖时应检查上游实现能否替换本地副本。

## 4. 验证

应用层分别运行 [XMPP 加密测试](../app/test/protocols/xmpp/encryption/)、[Matrix 适配测试](../app/test/protocols/matrix/)与[持久化测试](../app/test/persistence/)。本机动态库加载与房间加密收发另见 [Matrix 冒烟测试](14-accounts.md#验证)。

[迁移测试](../app/test/migration/)覆盖分块、截断、篡改、回滚和第三方格式。在 `app/` 下运行 `flutter test --platform chrome test/migration/encrypted_stream_test.dart` 可检查浏览器暂存、解压和附件读写。另用 `flutter test tool/migration_smoke_test.dart` 验证 513 MiB 单附件通过加密磁盘缓存、迁移文件和目标数据库的完整流程。临时目录建议预留 1.6 GiB。
