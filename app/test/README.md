# 测试目录

按测试要验证的行为选择目录，尽量对应 `lib/` 中负责该行为的模块。测试用到的模拟客户端、内存数据库或 Widget 不决定归属。

| 目录 | 覆盖范围 |
| --- | --- |
| `account/` | 账号生命周期、多账号隔离、双协议共用的收件箱和发件箱 |
| `domain/` | 跨协议的会话、消息和通话规则，如通知策略、自动回复和通话状态转换 |
| `protocols/matrix/` | Matrix 地址、注册、权限、Space、搜索、投票、MatrixRTC 和 SDK 存储适配 |
| `protocols/xmpp/` | XMPP 连接、消息、群聊、花名册、媒体和加密。两种 OMEMO 的专属测试分别放在 `encryption/omemo/` 和 `encryption/pq_omemo/` |
| `persistence/` | 应用数据库、账号存储、媒体文件和偏好设置的读写 |
| `migration/` | 迁移格式、流式加密、导入和导出 |
| `platform/` | 平台接口、WebRTC 媒体采集和连接 |
| `state/` | 应用状态和 Provider |
| `ui_core/` | 布局切换、导航、桌面窗口和主题 |
| `ui_features/` | 按组件组织的视图、ViewModel 和展示逻辑。协议专用测试放在组件下的协议目录 |

网络、平台、应用锁、日志、翻译等测试沿用对应的 `lib/` 目录名。应用启动测试放在根目录。共享测试数据和模拟对象放在使用它们的模块附近，采用 `*_fixture.dart` 命名。

同一条规则在负责它的模块里覆盖边界条件。其他层只验证各自增加的行为。例如，自动回复的匹配规则放在 `domain/`，规则保存后的顺序和损坏数据处理放在 `persistence/`。测试应能单独运行，使用平台通道的测试自行初始化 Flutter 绑定并清理模拟处理器。

在 `app/` 下可以运行全部测试或指定目录。最后一条命令用固定种子打乱测试顺序，便于复现顺序依赖并收集覆盖率。

```sh
flutter test --no-pub
flutter test --no-pub test/account test/protocols/matrix
flutter test --no-pub test/protocols/xmpp/encryption
flutter test --no-pub test/ui_features/chat
flutter test --no-pub --test-randomize-ordering-seed=727 --coverage
```

需要原生动态库的 Matrix 冒烟测试在 `tool/matrix_smoke_test.dart`，运行步骤见[账号文档](../../docs/14-accounts.md#验证)。需要设备和服务器的互操作测试在 `integration_test/`。
