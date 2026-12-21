# 设计档案 · 首个开源版

这里记录 Neko 0.3.0 采用的 2.1 设计及 TokenScope 迁移背景。首版计划已经完成。当前行为和验证方法见[工程说明](ARCHITECTURE.md)，安装与版本差异见[软件更新](UPDATES.md)和[英文更新记录](../CHANGELOG.md)。

## 产品取舍

首版把入口分成两层。常驻菜单栏回答“这一周还剩多少额度、网络有多忙”，弹层展示今日用量、账户和整机读数。需要解释某天的用量、核对费用、管理服务或调整显示时，进入主窗口。系统监控只读整机数据，不建立进程级流量或长期监控数据库。

用量和账户从一开始就分开建模。客户端日志能说明哪个模型产生了用量，无法证明当前登录的是哪个订阅账号。一个账户的套餐和周期取自同一次观测。缺价、实报、免费和按公开费率估算分别记录。这些规则的现行定义集中在[数据口径](SOURCES.md)。

## 历史设计稿

以下均为合成数据设计稿。实际开发版画面见[项目首页](../README.zh.md)。后续版本已经调整了缺失读数、菜单栏操作、连接授权和刷新方式。

[用量总览](images/design/review-overview.jpg) · [额度与详情](images/design/review-quota.jpg) · [连接服务](images/design/review-add.jpg) · [菜单栏弹层](images/design/review-menu.jpg) · [Codex 套餐对照](images/design/review-tiers.png)

<img src="images/design/icon.png" width="128" alt="靛蓝底色上的歪头黑猫，黄色眼睛看向左上方">

黑猫采用一高一低的双耳和偏向左上的视线。[菜单栏单色稿](images/design/menu.svg)按 20 × 16 pt 设计，Dock [图标源文件](../App/Resources/AppIcon.icon/icon.json)以靛蓝铺满系统蒙版。保留[菜单栏比例](images/design/menu.png)、[带用量的组合](images/design/menu-usage.png)和 [Dock 比例](images/design/dock.png)供比对。

## 改名与兼容

TokenScope 改名时采用了新的应用标识和更新通道。0.3.0 曾用 `Neko Monitor.app` 避免与[同名桌面宠物](https://github.com/seanyeoh23/neko)重名。0.3.1 起新安装包统一使用 `Neko.app`，应用内更新可能保留旧文件名。迁移代码、历史快照和签名身份中的旧名称有兼容用途，改动前先核对[存储与回退](ARCHITECTURE.md#身份存储与回退)。

首版分五阶段完成基线核对、品牌和数据迁移、用量与额度、系统监控、开源发布。阶段测试数量只代表当时的代码。历史预算以仅常驻相对关闭监控新增 CPU 低于 0.5 个百分点、内存低于 10 MiB 为复核目标。评估当前性能需看[现行测量方法](ARCHITECTURE.md#如何解读结果)，注明场景、时长和架构。
