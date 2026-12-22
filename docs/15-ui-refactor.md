# 15 — 全界面 Expressive 重构长期目标

这份清单记录界面改造目标。实现入口为 [expressive.dart](../app/lib/ui_features/expressive.dart)、[motion.dart](../app/lib/ui_core/theme/motion.dart) 和 [theme.dart](../app/lib/ui_core/theme/theme.dart)。页面职责与双协议验收见[界面规范](05-ui.md)。

## 统一标准

- 页面：`ExpressiveScaffold` / `ExpressiveBackdrop`（纯色 tonal 画布，**不加渐变/光斑/模糊背景**），表面色 AppBar，取消旧式纯色通栏。
- 容器：`ExpressiveCard` / `ExpressiveGroup`（22–28dp 圆角、surfaceContainerLow、细描边、轻阴影）。
- 行：`ExpressiveTile` / `ExpressiveIconBadge`，全局 ListTileTheme 圆角 + 统一字重/次级文字色。
- 输入：全局 filled 圆角 16dp，聚焦主题色描边；登录/注册使用 `authInputDecoration`。
- 动效：全部迁移到 **MD3 Expressive 弹簧物理**（`Md3Motion`：空间弹簧 stiffness 800/380/200、阻尼 0.6/0.8；效果弹簧 3800/1600/800、阻尼 1.0），`ExpressiveEntrance` 空间+效果双曲线、页面转场 default spatial 500ms / 返回 350ms、Dock 使用原生 `SpringDescription`，尊重减少动画。
- 空状态：`ExpressiveEmptyState`（主题色圆形图标 + 标题/副标题）。

## 进度

- [x] 登录页 / 注册页重构（auth_chrome）
- [x] 会话列表卡片化 + 空状态 + 搜索栏
- [x] 联系人列表卡片化 + 分组标签 + 背景
- [x] 我的 / 账号管理 / 空聊天面板 / 归档页 / 待处理请求 / 安全页 / 资料页 / 群资料背景
- [x] 全局 ThemeData：输入框、ListTile、卡片 24、AppBar 表面色、底部面板/对话框
- [x] 共享 Expressive 组件与测试
- [x] 联系人搜索结果卡片化、会话筛选条 MD3 色调、黑名单/禁言列表卡片化
- [x] 移动端底部 Dock 徽标/胶囊样式与 390dp 宽度布局测试
- [x] 设置页按分组卡片化（背景、标签、分组卡片）
- [x] 账号资料页卡片化（头像/二维码、资料表单、设置分组、指纹卡）
- [ ] 群资料头部卡片化
- [x] 所有动画迁移到 MD3E 弹簧标准（motion.dart 统一 token + 测试）
- [ ] 会话页顶栏、输入栏、菜单、面板细节统一
- [ ] 所有弹窗、底部面板、选择器统一 Expressive 样式
- [ ] 逐页截图验收（Linux 桌面版）并修正溢出/对比度
- [ ] 对照验收 XMPP 与 Matrix 的登录、注册、账号资料、待处理请求和房间成员页，单独检查 Matrix Space 与设备验证布局。
