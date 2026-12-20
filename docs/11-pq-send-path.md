# 11 — XMPP PQ 发送路径与设备列表缓存

用户选定 PQ-OMEMO 后，[发送方式检查](10-track-selection.md)先判断对端是否公布了 PQ 设备。实际加密前还需要为具体设备建立会话并检查信任。以下路径相对 [XMPP 加密目录](../app/lib/protocols/xmpp/encryption/)。

## 1. 设备列表

`capabilities.dart` 的 `CapabilityService.pqSnapshotFor` 统一读取和缓存设备列表。`pq_omemo/device_list_snapshot.dart` 的 `PqDeviceListSnapshot` 包含设备 ID、可靠性和查询开始时的版本。缓存默认有效期为 5 分钟。

- 可靠的空列表表示对方没有公布 PQ 设备。读取失败表示结果未知，两者给出的失败原因不同。
- 只复用有效期内的可靠快照。设备变更时使对应缓存失效，旧请求完成后不能覆盖新版本。
- 经典 OMEMO 和 PQ 设备列表分开。新设备可以复用经典设备编号，两套身份密钥仍然独立。

## 2. 从设备列表到发送

[BTrackManager.encrypt](../app/lib/protocols/xmpp/encryption/pq_omemo/b_track_manager.dart) 负责以下步骤。

1. 将收件地址转换为裸 JID，去重并排除自己。无效地址返回 `invalidTarget`。自己的其他设备单独处理。
2. 依次读取各收件人与本账号的快照。对端列表读取失败或为空会阻断发送。本账号列表不可读时允许继续处理对端。
3. `_syncDevices` 将已公布的设备交给 `registerDevices`。只为需要建立会话的设备拉取 bundle，使用 `forEachBounded` 限制并发。已存在的会话可复用。
4. 检查已建会话的设备信任。活跃设备仍待决定时返回 `undecidedDevice`，同时指出 JID 和设备编号。
5. 调用 [omemo_pq 管理器](../vendor/pq-omemo-2/dart/lib/src/manager.dart) 加密。没有可信收件设备时返回 `noTrustedDevice`。应用用 `pq_omemo/pq_stanza.dart` 处理 XMPP 报文。

**群聊排障**先区分房间地址、参与加密的成员 JID 和每个成员的设备列表。设备已经公布、已建立会话、可以作为可信收件人是三个不同条件。检查失败原因时保留对应的成员与设备信息。

## 3. 接收与恢复

入站处理见 `pq_omemo/pq_incoming.dart` 与 `BTrackManager.decrypt`。区分实时消息和归档副本，历史副本解密失败不会触发实时会话修复。设备、固定身份与会话的持久化分别见 `device_store.dart`、`pin_store.dart` 和 `store.dart`。

## 4. 验证与性能排查

在 `app/` 下执行以下测试。

```sh
flutter test --no-pub test/protocols/xmpp/encryption/capability_cache_test.dart test/protocols/xmpp/encryption/pq_omemo
```

跨服务器互通见 [b_track_interop_test.dart](../app/integration_test/b_track_interop_test.dart)。对比首次发送和复用会话的后续发送，分别记录设备列表、bundle 请求与加密耗时。优先检查重复查询、缓存失效和会话是否持久化。

以下是早期实现重复读取设备列表、串行拉取 bundle 时的样本，仅用于说明优化动机。

| 发送 | 设备列表 | Bundle 拉取 | 加密/提交 |
|---|---:|---:|---:|
| `...-7` | 754 ms | 2.85 s | 145 ms |
| `...-8` | 778 ms | 2.93 s | 139 ms |
| `...-9` | 930 ms | 2.71 s | 140 ms |
