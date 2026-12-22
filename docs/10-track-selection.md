# 10 — XMPP 发送方式选择

## 1. 选择与可行性

用户选择 PQ-OMEMO、经典 OMEMO 或明文。客户端检查所选方式是否可用。加密条件不足会阻止本次发送，只有用户才能改变选择。Matrix 由房间加密状态决定发送方式，详见[账号文档](14-accounts.md)。

## 2. 轨道标识与显示

- `O2` 表示 PQ-OMEMO，需要双方设备支持相同的扩展。
- `OM` 表示经典 OMEMO，使用 Conversations 兼容格式。
- `NO` 表示明文。

消息旁的图标还会反映解密结果与指纹信任状态。明文使用开锁图标，已加密消息按信任状态展示锁或盾牌。

每条消息只使用一种发送方式。经典和 PQ 设备列表独立判断。

## 3. 选择的作用域

- **全局默认**为 `OM`（标准 OMEMO），所有 XMPP 账号共享。
- **会话覆盖**：`chats.track_override`（`TEXT`，`''` 表示继承全局）。优先级高于全局默认。

新会话继承全局默认。群聊遵循同一套规则。

## 4. 数据模型

### 4.1 全局默认

`PrefsDatabase` 在 `prefs` 表中以 `global_track` 为键，存储 `Track.stored` 的值（`OM`、`O2` 或 `NO`）。普通聊天和自动回复都通过 `globalTrack()` 读取，缺失或无效时使用 `OM`。

### 4.2 会话覆盖

`chats.track_override` 为空串时继承全局设置。设置或清除会话覆盖时，`setTrackOverride()` 在同一事务中重置该会话的明文确认状态。

### 4.3 消息的实际轨道

`messages.enc_mode` 通过 `EncModeToken` 记录实际轨道（`OM`、`O2` 或 `NO`）或错误状态（`error`）。加密消息可以附带当时的指纹信任状态，例如 `OM:verified`。

| 方向 | 规则 |
|---|---|
| 出站 | 写入实际发送使用的轨道 |
| 入站 | 从 EME `namespace` 与 `<encrypted>` 命名空间识别 |

## 5. EME：跨客户端传递轨道信息

「每条消息底下标出协议」依赖 EME（XEP-0380）。连接层注册 `EmeManager`；发送侧附带对应 namespace。

| EME `namespace` | 显示 |
|---|---|
| `eu.siacs.conversations.axolotl` | **OM**（Conversations 实际发送） |
| `urn:xmpp:omemo:1` / `urn:xmpp:omemo:2` | OM |
| `urn:monocles:omemo-pq:1` | **O2** |
| 无 `<encryption>` 元素 | NO |

`Track.fromEme` 对不支持的加密类型返回 `null`，与没有 EME 声明的情况分开处理。

## 6. `resolveTrack` 的判定条件

实现：`app/lib/protocols/xmpp/encryption/track_resolver.dart` 的 `resolveTrack`。

```
resolveTrack(requested, capabilities) -> TrackResolution {
  track:    始终等于 requested（从不改写选择）,
  blocked:  null | unknownPeers | unreachableDevices
            | standardUnavailable | pqUnavailable,
  canSend:  blocked == null,
  alternative: 弹窗可建议的替代轨（须用户确认）,
}
```

`desired` 与可行性分离：可行性只检查，**不修改**用户选择。

- `none` 不依赖对端设备列表，明文风险提示由界面负责。
- 加密需要可靠的能力快照。没有快照或所选设备列表不可读时，返回 `unknownPeers`。
- `standard` 检查经典设备列表。对方没有设备时返回 `unreachableDevices`，无法覆盖收件设备时返回 `standardUnavailable`。
- `pq` 检查 PQ 设备列表。可靠列表为空时返回 `pqUnavailable`。列表非空后还要在[发送阶段](11-pq-send-path.md)检查会话与信任。

## 7. 发送与展示

能力变化时刷新提示，保留用户选择。区分设备能力不足与实际加密失败，后者需要检查 bundle 获取、会话和信任状态。两种失败都不会自动重发明文。

[XMPP 选择弹窗](../app/lib/ui_features/security/xmpp/track_dialogs.dart)处理发送偏好。[气泡标记](../app/lib/ui_features/chat/message_security.dart)使用历史消息的实际安全状态，切换偏好后旧消息的标记保持不变。

## 8. 验证

[协议测试](../app/test/protocols/xmpp/encryption/)覆盖偏好优先级、可行性、能力变化和明文发送。界面测试见 [track_presentation_test.dart](../app/test/ui_features/security/xmpp/track_presentation_test.dart) 与 [message_security_test.dart](../app/test/ui_features/chat/message_security_test.dart)。
