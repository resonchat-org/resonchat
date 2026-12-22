# 14 — 账号与协议适配

## 使用

登录页选择 XMPP 或 Matrix。XMPP 使用完整 JID（例如 `alice@example.org`），通常可留空主机。Matrix 使用完整的用户 ID（例如 `@alice:example.org`）和密码。服务器默认从用户 ID 取域名，也可以指定 HTTPS 地址。账号列表支持同时启用两种协议。

登录页的“创建账号”沿用所选协议。两种协议都可以填写服务器域名并预览完整地址。XMPP 通过 XEP-0077 注册，Matrix 使用支持密码登录的服务器，按要求完成条款、邮箱、注册令牌或浏览器验证。浏览器验证使用系统浏览器的网络设置。注册完成后应用通过原登录流程创建本地账号。仅支持委托登录的服务器暂时无法使用此流程。

在联系人页选择账号后输入 Matrix 用户 ID、房间 ID 或别名。Matrix 账号页提供设备验证、已有密钥备份恢复和创建加密群聊的入口。聊天页右上角的详情打开当前协议的设置页。Matrix 用户可以在那里邀请成员、修改名称和主题、开启加密或离开房间。权限由服务器校验。

XMPP 和 Matrix 都可以按会话开启发送前自动翻译，默认关闭。使用在线引擎时，翻译服务会在消息加密前收到原文。翻译失败会中止本次发送。发送成功后，聊天气泡下方的原文从当前账号的本地库读取。

## 联系人、房间与消息串

- 在联系人页切换账号，群聊可从书签进入。待处理页集中展示邀请、订阅或验证请求。Matrix 私聊的会话标识是房间 ID，同一用户可能出现在多个房间中。
- Matrix 支持浏览公开目录、加入或离开房间。房间设置中的成员管理、加入申请与权限等级由 Matrix 实现。Space 页面管理层级和房间顺序。XMPP 群聊使用 MUC 角色与隶属关系。
- Matrix 的消息串包含根事件，普通回复不会自动成为串内回复。XMPP 可以把非回复消息加入消息串，最早被回复的消息不会因此自动进入消息串。

## 设备与数据恢复

Matrix 设备验证和密钥恢复是两个操作。换机后分别检查设备信任状态和旧消息能否解密。本地迁移默认带有缓存事件，勾选身份后还会迁移 Matrix 登录会话和密钥。详见[加密实现与存储](04-crypto-android.md)。

## 代码边界

- `state/providers.dart` 提供跨协议的账号、会话和消息状态。协议专属状态放在 `state/xmpp/` 和 `state/matrix/`。`state/pending.dart` 汇总待处理事项，`state/conversation.dart` 提供联系人在线状态、输入状态与当前会话的发送加密方式。只服务于单个组件的展示逻辑留在对应的 UI 目录。

- `AccountHub` 按本地账号 ID 持有 Drift 库和 `AccountSession`。禁用账号先取消订阅、释放会话，最后关闭数据库。账号身份由协议和用户 ID 共同确定。XMPP 规范化裸 JID，Matrix 保留完整 ID。
- `ChatRef` 由本地账号 ID 与会话 ID 组成。Matrix 私聊也以房间 ID 定位。同一用户在多个账号中的消息、草稿、通知和搜索跳转都要携带所属账号。
- `ConversationService` 提供会话列表、搜索和会话操作。`Timeline` 提供消息、历史与附件读取。`MessagingService` 处理发送和已读。页面读取 `Conversation` 与 `ChatMessage`，由协议适配器解释原始事件和加密状态。
- `protocols/xmpp` 处理连接调度、入站消息、MAM、OMEMO 和花名册。`protocols/matrix` 使用 SDK 的同步、房间、设备和 Megolm。两者的房间权限和设置页分别位于 UI 适配层。
- 新安装使用 schema 1。`AppDatabase` 创建所有表和索引。`DriftMatrixStore` 将 SDK 逻辑存储映射为账号库里的 `matrix_state` 和 `matrix_events`，同步写入使用 Drift 事务。Matrix 消息不写入 XMPP 的 `messages`。Matrix 密码只用于注册和登录，SDK 在账号库中保存设备和会话状态。

## 目录分工

- `domain` 定义账号、会话、联系人、消息和服务契约。`account` 管理账号会话的生命周期。`persistence` 负责数据库结构和连接，协议专用的存储适配器跟随协议实现。
- `protocols/{xmpp,matrix}` 以 `session.dart` 为入口。`contacts.dart` 管理联系人、书签和邀请，`conversations.dart` 管理会话列表与搜索，`timeline.dart` 读取历史和附件，`messaging.dart` 处理发送、回执和互动。Matrix 两个列表服务通过 `rooms.dart` 共享房间订阅和显示名规则。
- `protocols/xmpp/encryption` 负责设备能力、加密方式选择、信任策略和设备快照封装。`omemo` 和 `pq_omemo` 分别处理各自的设备格式，按账号和加密方式隔离密钥。`protocols/matrix/encryption` 从 SDK 事件读取 Megolm 状态并在发送前检查加密是否可用。
- 消息气泡读取 `domain/messaging/security.dart` 中的 `MessageSecurity`，图标和提示在 `ui_features/chat/message_security.dart` 中生成。会话当前的加密设置只用于会话标记和后续发送，不能用它推断历史消息的加密状态。

## 网络与代理

原生平台在创建账号会话前加载全局 SOCKS5 设置。登录页和设置页编辑同一份配置。XMPP 的 TCP 连接通过 `appNetwork.openTcp` 建立，Matrix 会话把 `appNetwork.createHttpClient()` 注入 SDK。HTTP 文件传输、SRV 查询、在线翻译和短链接展开也使用这个工厂。每个调用方负责关闭自己的客户端。

切换代理时，应用关闭旧 HTTP 连接池，Matrix SDK 在下一轮同步时使用新连接，XMPP 连接控制器重新连接已启用的账号。进行中的请求可能中断，网络层不会自动重发消息或文件。代理只支持免认证 SOCKS5。Web 端跟随浏览器网络设置。

## 验证

[测试目录说明](../app/test/README.md)列出了各模块的测试范围。账号生命周期和双协议共存见 `app/test/account/account_hub_test.dart`。各协议的独立测试分别放在 `app/test/protocols/matrix/` 和 `app/test/protocols/xmpp/`。

在 `app` 下执行以下命令。最后一项需要 Linux 调试构建提供的 vodozemac 动态库。

```sh
flutter pub get
python3 tool/generate_emoji.py  # Python 3.9+，Windows 下可用 python
dart run build_runner build
dart analyze
flutter test --no-pub
flutter build linux --debug --no-pub
flutter test --no-pub tool/matrix_smoke_test.dart
```

冒烟测试使用 SDK 的模拟服务器。它检查密码登录、同步、加密发送的请求内容、回显解密和设备恢复。跨设备 SAS 比对、已有备份恢复、文件传输和房间权限需要两个测试设备与真实服务器做端到端验收。

Web 构建由 `scripts/build_web.sh` 调用 `app/tool/prepare_web_assets.sh`，按锁定的 vodozemac 版本从 dart-vodozemac 官方发布包提取 JS 和 WASM 到 `app/web/vodozemac/`。本地已有文件通过 SHA-256 校验后可离线复用。升级时用同版 `SHA256SUMS` 核验 `vodozemac-web.zip`，再更新准备脚本中的版本号和两个文件的摘要。CI 和 CD 在编译后检查这些文件是否完整进入发布目录。
