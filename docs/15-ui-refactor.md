# 15 — 全界面 Expressive 重构长期目标

目标：把 ResonChat 的**每个界面**统一到本次登录/注册页确立的 MD3 Expressive 视觉与动效标准，不再保留“临时骨架”观感。

## 统一标准

- 页面：`ExpressiveScaffold` / `ExpressiveBackdrop`（纯色 tonal 画布，**不加渐变/光斑/模糊背景**），表面色 AppBar，取消旧式纯色通栏。
- 容器：`ExpressiveCard` / `ExpressiveGroup`（22–28dp 圆角、surfaceContainerLow、细描边、轻阴影）。
- 行：`ExpressiveTile` / `ExpressiveIconBadge`，全局 ListTileTheme 圆角 + 统一字重/次级文字色。
- 输入：全局 filled 圆角 16dp，聚焦主题色描边；登录/注册使用 `authInputDecoration`。
- 动效：`ExpressiveEntrance` 列表交错淡入上移、`PressScale` 按压缩放、统一 `Md3PageTransitionsBuilder` 转场、尊重减少动画。
- 空状态：`ExpressiveEmptyState`（主题色圆形图标 + 标题/副标题）。

## 进度

- [x] 登录页 / 注册页重构（auth_chrome）
- [x] 会话列表卡片化 + 空状态 + 搜索栏
- [x] 联系人列表卡片化 + 分组标签 + 背景
- [x] 我的 / 账号管理 / 空聊天面板 / 归档页 / 待处理请求 / 安全页 / 资料页 / 群资料背景
- [x] 全局 ThemeData：输入框、ListTile、卡片 24、AppBar 表面色、底部面板/对话框
- [x] 共享 Expressive 组件与测试
- [x] 移动端底部 Dock 徽标/胶囊样式与 390dp 宽度布局测试
- [x] 设置页按分组卡片化（背景、标签、分组卡片）
- [ ] 账号资料页 / 群资料头部卡片化
- [ ] 会话页顶栏、输入栏、菜单、面板统一动效
- [ ] 所有弹窗、底部面板、选择器统一 Expressive 样式
- [ ] 逐页截图验收（Linux 桌面版）并修正溢出/对比度
