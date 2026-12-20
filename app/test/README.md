# 测试目录

按测试要验证的行为选择目录，尽量对应 `lib/` 中负责该行为的模块。测试用到的模拟客户端、内存数据库或 Widget 不决定归属。

| 目录 | 覆盖范围 |
| --- | --- |
| `account/` | 账号生命周期、多账号隔离、双协议共用收件箱 |
| `domain/` | 跨协议的会话和消息规则，如通知策略、自动回复 |
| `protocols/matrix/` | Matrix 地址、注册、权限、Space、搜索和 SDK 存储适配 |
| `protocols/xmpp/` | XMPP 连接、消息、群聊、花名册、媒体和加密。两种 OMEMO 的专属测试分别放在 `encryption/omemo/` 和 `encryption/pq_omemo/` |
| `persistence/` | 应用数据库、账号存储、备份和本地数据读写 |
| `state/` | 应用状态和 Provider |
| `ui/` | 按组件组织的视图、ViewModel 和展示逻辑。协议专用测试放在组件下的协议目录 |

网络、平台、应用锁、日志、翻译等测试沿用对应的 `lib/` 目录名。应用启动测试放在根目录。共享测试数据和模拟对象放在使用它们的模块附近，采用 `*_fixture.dart` 命名。

在 `app/` 下可以运行全部测试或指定目录。

```sh
flutter test --no-pub
flutter test --no-pub test/account test/protocols/matrix
flutter test --no-pub test/protocols/xmpp/encryption
flutter test --no-pub test/ui/chat
```

需要原生动态库的 Matrix 冒烟测试在 `tool/matrix_smoke_test.dart`，运行步骤见[账号文档](../../docs/14-accounts.md#验证)。需要设备和服务器的互操作测试在 `integration_test/`。
