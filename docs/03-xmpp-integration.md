# 03 — XMPP 集成层

应用入口为 [XMPP 会话](../app/lib/protocols/xmpp/session.dart)。账号启停、代理和 Matrix 网络配置见[账号文档](14-accounts.md)。

基础库为**moxxmpp**（本地 GPL-3.0，上游 MIT，git 子模块 `vendor/moxxmpp`，path 依赖 `vendor/moxxmpp`）。

## 1. 依赖能力（moxxmpp 已具备）

| 功能 | XEP | 用途 |
|---|---|---|
| 连接/SASL | XEP-0368, SASL SCRAM-SHA-256（及强度降级） | 认证 |
| 传输 | TCP + SOCKS5（原生）；RFC 7395 WebSocket + XEP-0156（Web，在 moxxmpp 内） | 建连 |
| Roster | RFC 6121 | 联系人（含版本控制；无变更时保留本地缓存） |
| Presence | RFC 6121 §4 | 在线状态（`<show/>`：online/chat/away/xa/dnd；`<status/>`、`<priority/>`） |
| 消息回执 | XEP-0184 | 送达状态 |
| 输入状态 | XEP-0085 | 「正在输入」 |
| 已读标记 | XEP-0333 | displayed |
| 消息更正 | XEP-0308 | 按原收件人、会话类型和加密轨道发送，更正先到时按作者和目标 ID 暂存 |
| 消息撤回和群管理 | XEP-0424、XEP-0425 | 核对原作者，群管理通知按房间分配的消息 ID 定位。已撤回消息不再接受编辑 |
| 历史归档 | XEP-0313 (MAM) | 历史同步（fork 已并入上游 `feat/mam`）；归档消息带 `MAMData` |
| 消息副本 | XEP-0280 (Carbons) | 多设备同步 |
| 实体能力 | XEP-0115 | 缓存能力（辅助） |
| 服务发现 | XEP-0030 (disco) | 能力查询（辅助） |
| PEP | XEP-0163 | 发布/订阅设备与 bundle |
| PubSub | XEP-0060 | PEP 底层 |
| 加密标记 | XEP-0380 (EME) | 加密方式声明（`EmeManager` 已注册） |
| 加密 | XEP-0384 / Conversations axolotl | A 轨 stanza 与规范 PEP |
| MUC | XEP-0045 | 群聊 |

B 轨 `urn:monocles:omemo-pq:1` 还不是 XEP，stanza / PEP XML 留在应用里（`lib/protocols/xmpp/encryption/pq_omemo/` 的 codec）。等 PQ OMEMO2 成为 XEP 后再迁进 moxxmpp。元素里的 `header`/`keys`/`key` 和 `spk`/`ik`/`prekeys` 外形接近 XEP-0384 0.9.1，但 xmlns 不是 `urn:xmpp:omemo:2`，经典公钥是 32 字节裸钥，并且同一元素里还有强制的 `<commit>` 与 `kem-*` / `pq-ik` / `pq-sig` / `ik-sig`。拆出半个解析器对不齐 moxxmpp 里现有的 0.9.1 / axolotl helper，所以整段 XML 先留在应用。moxxmpp 只认这个 xmlns，避免把已经是 OMEMO2 的 stanza 再按 axolotl 加密一次。

`chat/mam_prefs.dart` 描述 MAM 保留策略报文，`chat/history_sync.dart` 处理历史同步设置。

### 1.1 地址发现（SRV）—— 应用侧必须补的钩子

上表的 XEP-0368 是**底层类里的逻辑**，不是开箱可用的能力：`TCPSocketWrapper`
把 DNS 查询委托给 `srvQuery`，而它默认返回空列表。不实现该钩子，客户端就只
会拨 `<JID 域名>:5222`，C2S 端点不在该域 A 记录上的服务端一律连不上。

本应用补上了这个钩子，见 `app/lib/protocols/xmpp/connection/socket/xmpp_socket_io.dart`
（`SrvFallbackSocketWrapper`）与 `app/lib/protocols/xmpp/connection/srv_resolver.dart`
（`DohSrvResolver`，走 DNS-over-HTTPS）。

**查找顺序（与上游相反，原因是隐私）**

1. 用户手填的 host/port —— 直接采用，不做任何发现；
2. `域名:5222` 直连；
3. 仅当第 2 步失败：`_xmpps-client._tcp`（XEP-0368，直连 TLS）；
4. 仍未成功：`_xmpp-client._tcp`（RFC 6120，STARTTLS）。

上游（及 RFC 6120）是 SRV 优先。这里反过来，因为本应用的 SRV 走 DoH：**每次
建连都会把 JID 域名告诉第三方解析器**，而绝大多数服务端在自己的地址上就能应答、
根本不需要 SRV。先试直连，就把这次泄露限制在「本来就连不上」的那一小撮域名上。
这是**单调**改动：原先能连的照旧能连，且不产生任何 DoH 查询。

**不是降级**：明文 5222 排在直连 TLS 之前不会泄露口令 —— SCRAM 与 PLAIN 协商器
在 socket 未加密时直接拒绝匹配（`sasl/scram.dart`、`sasl/plain.dart`），没有
STARTTLS 的服务端会登录失败，而不是明文认证。

**契约**：`srvQuery` 返回的列表必须是**可变**的，基类会原地做 RFC 2782 排序；
返回 `const []` 会在建连路径里抛 `Unsupported operation`。解析失败、超时、
DNS 非 0 状态码一律降级为「无记录」，绝不抛异常。


## 2. PEP 节点清单

| 节点 | 轨道 | 内容 | max_items | 访问模型 |
|---|---|---|---|---|
| `eu.siacs.conversations.axolotl.devicelist` | A（主） | `<list><device id=…/></list>` 方言 | 1 | open |
| `eu.siacs.conversations.axolotl.bundles:<id>` | A（主） | 每设备一个 bundle | 依设备数 | open |
| `urn:xmpp:omemo:2:devices` | A（辅） | 规范设备列表 | 1 | open |
| `urn:xmpp:omemo:2:bundles` | A（辅） | 规范 bundle | 依设备数 | open |
| `urn:monocles:omemo-pq:1:devices` | B | PQ 设备列表 | 1 | open |
| `urn:monocles:omemo-pq:1:bundles` | B | 含经典 + PQ 字段的 bundle | 依设备数 | open |

**要点**

- 访问模型设为 `open`（`presence` 会导致离线设备取不到 bundle）。
- 设备列表节点用「单 item 覆盖」方式更新（真实客户端常见 item id `current`；解析时谁能读就用谁）。
- Bundle 节点的 item id = 设备 id（或 `current`，按对端实际）。
- 服务端 `max_items` 默认可能不足；若不支持足够 item 数，退化为「设备列表 + 独立 bundle 节点」方案。
- A 轨公钥线格式为 libsignal 33 字节（`0x05` 前缀）；读写时剥/加前缀，见 `defacto.dart`。

## 3. 上线流程（序列）

```
1. 连接并完成 SASL
2. 绑定资源，发送初始 presence
3. 加载/生成本地设备密钥（A 轨 axolotl + B 轨 IK/SPK/OPK/kem-spk/kem-prekeys）
4. 发布 A 轨设备列表与 bundle（axolotl 主节点 + 规范辅节点）
5. 发布 B 轨设备列表与 bundle（含 PQ 字段）
6. 订阅联系人的相关 PEP 节点，接收变更通知
7. 拉取 roster，并对账户 MAM 归档做 catch-up（XEP-0313，受设置约束：可关闭；按条数默认 500、最多 5000；按天数最长 365 天且不另设条数上限。会话内滑到顶部再按 50 条翻旧页）
8. 初始化数据库中的会话状态

经典 A 轨 bundle 的 one-time prekey 发布数量有硬上限 **100**。A 轨补池只补到目标数量，不再每次连接追加；若 PEP 上残留旧版超大 bundle，下一次对账会以有界 bundle 覆盖，避免 `XML stanza is too big` 触发断线重连循环。
```

**设备 id**：随机 31 位正整数（与 OMEMO 一致），持久化，不随重装保留（重装即新设备）。

## 4. 发送一条加密消息

```
UI 提交明文 + 用户选定 Track（会话覆盖 ?: 全局默认）
   │
   ▼
resolveTrack(requested, capabilities)
   │
   ├─ canSend → 按 requested 加密（pq / standard / none）
   └─ blocked → 弹窗说明后果与可选替代轨，用户改选后再发
   │
   ▼
构造 <message type='chat'>
  <body>降级文案</body>
  <encryption xmlns='urn:xmpp:eme:0' .../>
  <encrypted xmlns='…'/>   <!-- axolotl 或 urn:monocles:omemo-pq:1 -->
  <store xmlns='urn:xmpp:hints'/>
   │
   ▼
moxxmpp 发送 → 服务端转发 → 各设备
   │
   ▼
本地写入数据库（enc_mode = 实际发出的轨道）
```

**注意 Carbons**：给「己方其他设备」也要各生成一份 `<key>`，否则多设备看不到自己的消息。moxxmpp 的 OMEMO 管理器已处理此逻辑，B 轨平行实现。

`ShouldEncrypt` 回调只对 `message` 回答，避免为每个 PubSub IQ 再发能力查询形成级联。

## 5. 接收一条加密消息

```
收到 <message>
   │
   ├─ 含 <encrypted xmlns='eu.siacs.conversations.axolotl'> → A 轨解密
   ├─ 含 <encrypted xmlns='urn:xmpp:omemo:2'>（若出现）→ A 轨辅路径
   ├─ 含 <encrypted xmlns='urn:monocles:omemo-pq:1'> → B 轨解密
   └─ 无 encrypted → 明文
   │
   ▼
moxxmpp managers → MessageEvent（extensions）
   │
   ▼
connection：MessageEvent → InboundMessage（入站 DTO）
   │
   ▼
XmppInbound → XmppMessageStore.storeInbound → AppDatabase（Drift）
   │
   ▼
推送 UI
```

账户库 `schemaVersion` 为 **1**（`onCreate` 即当前表结构）。

解密失败时显示占位提示。排查时区分实时消息和历史副本，检查收到的加密类型和本机设备状态。

## 6. 能力协商的具体实现

```
Future<PqDeviceListSnapshot> _getPqSnapshot(Jid jid) {
  // CapabilityService 是唯一 owner；Resolver 不直接读 PEP。
  return _capabilities.pqSnapshotFor(jid);
}
```

缓存策略：订阅 PEP 通知，收到变更立即失效对应 peer；内存快照 TTL **5 分钟**，过期统一由 `CapabilityService` 刷新。快照带并发去重、per-peer generation 与 `reliable` 标记：查询失败不得当作「可发明文」。

发送路径不再为每个设备无条件拉 bundle：有 session 的设备直接复用；只有无 session 的设备才拉取 bundle，并受并发上限与超时约束。完整契约见 [11-pq-send-path.md](11-pq-send-path.md)。

## 7. 与标准 OMEMO 的差异处理

| 场景 | 处理 |
|---|---|
| 用户选 OM，对方有 A 轨 | 走 A 轨；气泡标 `OM` |
| 用户选 O2，有 PQ 设备且加密成功 | 走 B 轨；气泡标 `O2` |
| 用户选 O2，对方 PQ 设备列表可靠但为空 | `TrackBlocked.pqUnavailable`：阻断发送，提示改用 OM |
| 用户选 OM，存在无 OMEMO bundle 的设备 | `TrackBlocked.standardUnavailable`：阻断，检查设备能力或手动改选 |
| 能力快照不可靠 | `TrackBlocked.unknownPeers`：阻断，直至可读 |
| 收到未知设备的 A 轨消息 | 按 A 轨处理，检查会话和设备信任 |
| 收到 B 轨消息但己方无对应私钥 | 「无法解密」占位，标签仍反映 EME |

## 8. 服务端兼容性测试清单

| 服务端 | 必测项 |
|---|---|
| Prosody (mod_pep) | PEP 节点创建/覆盖、bundle item 数、stanza 大小上限 |
| ejabberd | 同上 + Carbons + MAM |
| Openfire | 同上 |
| 自建（可选） | 同上 |

关键指标：单条 `<message>` 的字节数不得超过服务端限制（一般为 64KB 以上，但需实测）；B 轨首条消息在有 N 个设备时约为 `N × 1.6KB + 明文`，N=10 时约 16KB，需重点验证。
