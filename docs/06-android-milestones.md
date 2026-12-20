# 06 — Android 里程碑与回归验收

M0 至 M4 记录早期 XMPP 实现，保留编号便于查找互通脚本。当前开发环境与构建命令见[开发指南](../README.dev.md)。

## M0 — 工程骨架 ✅

**任务**
- [x] Flutter 稳定版 + Android SDK/NDK 环境
- [x] 建立 mono-repo 结构（见 01 文档 §6）
- [x] fork `moxxmpp`、`omemo_dart` 至 `vendor/`（git 子模块）
- [x] 添加 AGPLv3 LICENSE、各文件来源标注规范
- [x] GitHub Actions：analyze + test + `./scripts/build_android.sh`；CD 挂 arm64 / x86_64 APK + AppImage

**验收**
- Android debug APK 可构建；CI 全绿

## M1 — XMPP 通信基线 ✅

**任务**
- [x] 连接、SASL SCRAM-SHA-256（及降级）、资源绑定、断线重连
- [x] roster 获取与展示（drift + RFC 6121 版本控制）
- [x] 1:1 明文消息收发
- [x] XEP-0184 送达回执、XEP-0085 输入状态、XEP-0333 已读回执
- [x] MAM（XEP-0313）历史拉取（上线 catch-up + 会话内翻页）
- [x] Carbons（XEP-0280）
- [x] 消息持久化（后续由 M5 加密）
- [x] 最小可用 UI：会话列表 + 聊天页

**验收**
- 两账号互发明文；重启后历史仍在
- 与标准 XMPP 客户端互发明文

## M2 — 标准 OMEMO 互通 ✅

**任务**
- [x] omemo_dart axolotl 集成：设备 ID、device list、bundle 发布/获取
- [x] X3DH 会话建立 + Double Ratchet（libsignal 路径）
- [x] OPK 消耗与补充、指纹、信任（TOFU + BTBV）
- [x] EME（XEP-0380）声明与 `<body>` 降级
- [x] 线格式对齐 Conversations：`eu.siacs.conversations.axolotl`、bundle 元素名、公钥 `0x05` 前缀

**验收**
- ✅ 与 **Conversations 2.20.4** 互通：本客户端加密的消息被对方解密显示（`app/tool/m2_verify_conversations.sh`）
- ⚠️ 反向互通（Conversations → 本客户端）待两台真实设备补齐（非双向订阅时服务端拒投递）
- 己方多设备 / Carbons 路径已接线

## M3 — PQ 内核 ✅

**任务**
- [x] `omemo_pq` 构建钩子编译 Rust 库
- [x] PQXDH / SessionCipher / SPQR 经 `libsignal`（native）
- [x] PQXDH + B 轨设备列表/bundle 发布
- [x] 双账号跨服务器真实互测（`app/integration_test/b_track_interop_test.dart`）

**验收**
- 两本客户端建立 B 轨会话并加解密；PQ bundle 已发布到服务器

## M4 — 双轨能力与发送策略 ✅

**任务**
- [x] `decideEncMode` / `CapabilityService`（最高可达轨道、缓存、PEP 订阅失效）
- [x] 用户轨道选择 + `resolveTrack`（见 [10-track-selection.md](10-track-selection.md)）
- [x] UI：EncBadge、气泡 `O2`/`OM`/`NO`、阻断对话框
- [x] 加密信息页与能力变化提示

**验收**
- 选定轨道与实际发出一致；不可行时阻断并说明
- 能力查询失败不得当作可发明文（`reliable`）

## M5 — 本地存储

以新安装的 schema 1 验收。确认账号与偏好分库，原生库启用 SQLCipher，密钥不可用时打开失败。检查 JSON 历史备份的允许列表，单独测试 Matrix 设备验证和密钥恢复。

## M6 — 界面

按[界面规范](05-ui.md)检查横竖屏、导航、草稿、媒体与语音。切换账号后检查书签与未处理请求，核对不同协议的群成员操作。

## M7 — 发布

[CD](../.github/workflows/cd.yml) 已构建 Android、Linux、Windows、macOS 和 Web 产物。Android 仍使用 debug 签名。发布前按[许可清单](07-licensing-compliance.md)检查源码和附件，另在真机上验证后台收信、恢复连接和通知。

## 双协议回归

- 同时登录 XMPP 和 Matrix，分别发送文本、图片与语音，重启后检查历史和未读数。
- 停用再启用一个账号，检查另一个账号的连接和待发送消息。检查 Matrix 恢复同步后没有重复事件。
- 先运行[模拟服务器测试](14-accounts.md#验证)，再用两个真实设备验证 Matrix 加密收发、SAS 比对、恢复已有密钥备份和房间权限。
- 分别验证 XMPP 经典 OMEMO 与 PQ-OMEMO，确认某个设备的加密故障不会改变其他会话的发送方式。
