# ResonChat 文档

[安装与首次登录](../README.zh.md) · [开发指南](../README.dev.md) · [测试目录](../app/test/README.md) · [子模块](../vendor/README.md)

## 应用与账号

- [01 架构总览](01-overview.md)介绍公共模型、协议适配边界和主要设计决策。
- [14 账号与协议适配](14-accounts.md)说明双协议登录、Matrix 房间与设备、存储、代理和冒烟测试。
- [04 加密实现与存储](04-crypto-android.md)区分 XMPP、Matrix、原生数据库和 Web 存储。
- [08 已知限制](08-risks-open-questions.md)记录互通、恢复、隐私和部署风险。

## 界面与交互

- [05 界面规范](05-ui.md)与 [15 Expressive 重构清单](15-ui-refactor.md)
- [09 Briar 设计笔记](09-briar-lessons.md)与 [13 品牌资源](13-branding.md)

## XMPP 专题

以下文档中的 A 轨指经典 OMEMO，B 轨指 PQ-OMEMO。Matrix 房间加密由 Matrix SDK 处理。

- [03 XMPP 集成](03-xmpp-integration.md)与 [10 发送方式选择](10-track-selection.md)
- [02 PQ-OMEMO 报文](02-protocol-pqomemo.md)与 [11 PQ 发送路径](11-pq-send-path.md)
- [12 Peer Message Translation](12-peertrans.md) 是 XMPP 对端翻译扩展草案，正文为英文。

## 验收与发布

- [06 Android 早期里程碑与双协议回归检查](06-android-milestones.md)
- [07 许可证、来源与发布检查](07-licensing-compliance.md)
