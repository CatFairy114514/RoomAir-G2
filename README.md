# RoomAir G2

在 Mac 菜单栏查看大金二代空气传感器的实时读数，打开主窗口回看房间里的空气变化。连接家庭局域网即可使用。需要在 Mac 休眠或外出时继续记录，可选择让传感器每分钟向自己的 Cloudflare 账户上报一次。

**[下载 RoomAir G2 0.2.1](https://github.com/CatFairy114514/RoomAir-G2/releases/download/v0.2.1/RoomAir-G2-0.2.1.zip)** · [SHA-256 校验清单](https://github.com/CatFairy114514/RoomAir-G2/releases/download/v0.2.1/SHA256SUMS) · [安装指南](INSTALL.md) · [云端配置](CloudAir/SETUP.md)

适用于 **macOS 14 及以上**，支持 Apple 芯片和 Intel。随附的无线安装镜像仅供机身铭牌为 **BRY88AB151K** 的 G2 使用。项目由社区维护，与设备厂商无隶属关系。

## 第一次使用

| 设备当前状态 | 从哪里开始 |
| --- | --- |
| 已运行兼容的 OpenIoT G2 `full`，只需要在 Mac 查看和记录 | 直接[连接 Mac](INSTALL.md#mac)，无需刷机 |
| 仍运行大金原厂程序 | 核实机身型号，再按[原厂无线安装](INSTALL.md#stock)操作 |
| 已运行 OpenIoT G2 `full`，希望让传感器独立上报 | [核对固件和更新方式](INSTALL.md#openiot)，完成本地连接后再[配置 Cloudflare](CloudAir/SETUP.md) |

1. 下载上面的 ZIP 并[核对文件](INSTALL.md#verify)。GitHub 自动生成的 Source code 压缩包供开发者编译使用。
2. 将 `室内空气.app` 拖到「应用程序」并打开，允许本地网络访问。此构建采用本机签名，未通过 Apple 公证。[首次打开指引](INSTALL.md#mac)
3. 在路由器的客户端列表中找到传感器，输入它的局域网 IPv4 地址。点「读取设备信息」，核对编号末六位，再点「确认并连接」。

## 可以看到什么

- 温度、相对湿度、CO₂、PM2.5、PM10 和 TVOC。仅在设备报告甲醛扩展时显示本地甲醛读数。
- 历史曲线支持拖动、缩放、自选时段和按时间查看读数。数据不足时保留空缺。
- 外观可跟随系统，或固定为浅色、深色。动效和动态背景可分别关闭。
- 关闭主窗口后，菜单栏仍可记录。可选登录启动。

## 记录如何保存

| 条件 | 记录方式 |
| --- | --- |
| Mac 醒着、应用运行且可直连设备 | 约每 5 秒读取一次，最近 24 小时保留明细。各传感器的实际更新间隔可能不同 |
| 明细超过 24 小时 | 逐项保留分钟记录。有云端读数时优先采用，否则保留该分钟最早的有效本地读数 |
| Mac 离线，未启用云端 | 暂停采集。重连后从当前读数继续 |
| 已启用独立上报 | 传感器通过 HTTPS 上报六项分钟数据。Mac 每天增量下载，支持手动同步。发现尾部延迟时会安排一次补读 |

本机历史保存在当前用户的应用支持目录中。云端默认关闭，启用需自行创建 Worker 和 D1。每次安装独立生成凭据，设备管理接口使用局域网 HTTP，请只在可信网络中使用。传感器断网时最多暂存 60 条分钟记录，掉电会丢失尚未送达的记录。

## 开发与许可

[从源码构建](BUILD.md) · [对应版本源码](https://github.com/CatFairy114514/RoomAir-G2/tree/v0.2.1) · [固件基线与第三方许可](THIRD_PARTY.md)

本项目代码按 [GPL-3.0](LICENSE) 开源。G2 固件基于 [phicomm-io 的 OpenIoT 固件](https://github.com/phicomm-io/iotcloud-community-firmware/tree/8778fd38aedb47e7e524261c806d0dd0097afdbf)。第三方组件保留原许可和版权声明。
