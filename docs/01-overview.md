# 01 — 架构与关键决策

## 1. 使用模型

ResonChat 允许同时启用多个 XMPP 和 Matrix 账号。用户可以在一个列表中查找聊天、处理邀请和切换会话。每个账号独立连接自己的服务器，拥有独立的联系人、消息历史和设备状态。

## 2. 一条消息如何进入界面

1. `AccountHub` 管理启用的账号。XMPP 接收 stanza 并可通过 MAM 补历史，Matrix SDK 同步房间和事件。
2. 协议适配器把各自的记录映射成 `Conversation` 和 `ChatMessage`。列表与时间线使用 `ChatRef` 定位账号和会话，Matrix 私聊也用房间 ID。
3. Riverpod 汇总跨账号状态。聊天页通过对应账号的 `Timeline` 读取消息，通过 `MessagingService` 发送消息和回执。搜索跳转、草稿和通知沿用同一会话标识。

## 3. 共享边界

- 共享会话列表、聊天页、联系人与书签、待处理请求、资料入口、自动回复和翻译设置。
- 按协议处理账号注册、历史分页、消息列关系、成员权限和设备信任。XMPP 通过 MUC 管理群聊，Matrix 使用房间事件和权限等级，另有 Space 层级。
- 本地数据由应用统一管理。全局偏好与各账号分库，协议在账号库中使用各自的表。详见[账号与协议适配](14-accounts.md)。

## 4. 关键决策记录

以下决策分别说明 XMPP 互通、加密依赖和 Matrix 集成的边界。

### ADR-001：双轨（经典 OMEMO + PQ-OMEMO）
- **决定**：同时实现标准 OMEMO 和 PQ-OMEMO 两条轨道；发送轨道由用户选择，可行性由 `resolveTrack` 判定（见 [10-track-selection.md](10-track-selection.md)）。
- 经典 OMEMO 用于与 Conversations 等客户端互通。PQ-OMEMO 需要对端支持相同的扩展。
- **后果**：实现与测试成本约翻倍；需要一套健壮的能力查询、提示与标签一致性规则。

### ADR-002：PQ 会话

B 轨的握手与后续棘轮交给 `omemo_pq` 使用的 libsignal 实现。互通取决于双方支持的报文与会话版本，见[协议说明](02-protocol-pqomemo.md)。

### ADR-003：能力发现复用 PEP 节点存在性，不新增 disco 特性
- **决定**：按裸 JID 读取 PQ 设备列表，为需要新建会话的设备读取 bundle。
- **理由**：避免新增 XEP；PEP 是既有标准。disco 只能反映「当前在线资源」，而 bundle 是持久化的，更适合离线设备。
- **后果**：需要处理 bundle 过期/清理（服务端 max_items 与 TTL）。

### ADR-004：Fork `moxxmpp` + `omemo_dart`
- **决定**：以 moxxmpp、omemo_dart 为基础，以 git 子模块置于 `vendor/`，`app` 用 path 依赖引用。
- **理由**：两者均为纯 Dart 跨平台库。使用本地路径依赖，无需访问上游私有包站。
- **要点**：
  - moxxmpp 上游：`codeberg.org/moxxy/moxxmpp`（MIT）。
  - omemo_dart 上游：`github.com/PapaTutuWawa/omemo_dart`（MIT）；A 轨走 axolotl（`omemo_dart`）；B 轨（monocles PQ-OMEMO2）走 `omemo_pq`（`vendor/pq-omemo-2/dart`）。
  - moxxmpp 内置的 `Result` 来自 moxlib，原许可证见 `vendor/moxxmpp/LICENSE`。上游：`codeberg.org/moxxy/moxlib`（GPL-3.0）。
  - MAM（XEP-0313）已从上游 `feat/mam` 并入 moxxmpp fork。
  - TCP 传输在 `package:moxxmpp/socket_tcp.dart`（`dart:io`，不进主库导出）。
  - 经典 OMEMO 由 `omemo_dart` 处理会话，`moxxmpp` 处理协议报文。应用层负责双轨选择和 PQ 报文封装。
- **后果**：需跟进上游变更；A 轨保持与上游最小差异，便于合并。

### ADR-006：PQ-OMEMO2 使用 `omemo_pq`
- **决定**：应用直接引用 `vendor/pq-omemo-2/dart`。Rust 构建钩子编译对应平台的库。
- **理由**：在同一实现中管理 PQXDH、设备身份与会话状态，避免在应用和经典 OMEMO 库中重复实现。
- **已定**：`pq-ik`/`pq-sig` 是 OMEMO2 会话的强制条件，缺失即拒绝建会话（never-downgrade），不做「只签经典部分」的降级。

### ADR-007：Matrix SDK 复用应用的网络与存储

SDK 负责 Matrix 协议同步、房间和加密。应用在创建客户端时提供 HTTP 客户端与 `DriftMatrixStore`，统一处理代理切换、数据库打开和关闭。界面直接读取适配后的事件，避免重复写入消息。

## 5. 代码入口

从 [account](../app/lib/account/) 进入 [XMPP](../app/lib/protocols/xmpp/session.dart) 或 [Matrix](../app/lib/protocols/matrix/session.dart) 会话。公共契约见 [domain](../app/lib/domain/)，状态聚合见 [state](../app/lib/state/)，视图按[功能组件](05-ui.md)组织。构建与测试见[开发指南](../README.dev.md)。

## 6. 回归检查

- 同名联系人、同一房间在不同账号下的草稿、历史和已读位置互不覆盖。
- 历史气泡的安全标记来自该条消息。切换 XMPP 发送方式或开启 Matrix 房间加密不改变旧消息的标记。
- 关闭某个账号后，其连接和订阅停止，其他账号仍可工作。重新启用后从本账号的持久化状态恢复。

[语音和视频通话](16-voice-calls.md)由账号服务接入协议，公共控制器协调通话状态、音频设备和跨账号互斥。
