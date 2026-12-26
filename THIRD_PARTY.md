# 代码来源与许可

Copyright © 2026 RoomAir G2 contributors

RoomAir 的 Mac 应用、G2 固件修改、部署工具和云端代码按 GNU General Public License version 3（GPL-3.0-only）发布。许可全文见 [LICENSE](LICENSE)。本项目按许可条款提供，不另作担保。第三方代码、工具与 SDK 保留各自版权和许可。

## 对应源码

- [RoomAir G2 v0.3.0 源码](https://github.com/CatFairy114514/RoomAir-G2/tree/v0.3.0) 收录应用、接收端、固件修改和[构建步骤](BUILD.md)。
- 固件基于 [phicomm-io/iotcloud-community-firmware 8778fd38](https://github.com/phicomm-io/iotcloud-community-firmware/tree/8778fd38aedb47e7e524261c806d0dd0097afdbf)，版本 v1.0.0，GPL-3.0。[原厂 OTA 发送器](https://github.com/phicomm-io/iotcloud-community-firmware/blob/8778fd38aedb47e7e524261c806d0dd0097afdbf/docs/public/assets/tools/daikin-stock-ota/daikin_stock_ota.py) 保留上游原文。
- 2026-12-20，RoomAir 贡献者为 G2 `full` 添加了分钟队列、HTTPS 上报、独立接收端绑定和控制命令，修改了启动、复位、固件升级互斥和构建路径处理。[完整集成脚本](https://github.com/CatFairy114514/RoomAir-G2/blob/v0.3.0/CloudAir/tools/overlay.py) 对固定提交应用修改，新增源文件位于 [CloudAir/firmware](https://github.com/CatFairy114514/RoomAir-G2/tree/v0.3.0/CloudAir/firmware)。
- 2026-12-27，RoomAir 贡献者更新了 G2 的 TLS 内存检查、断线重试、批量传输及只读诊断，配套更新了接收端和 Mac 端云端健康检查。
- 设备页面由该提交的 [frontend.lock.json](https://github.com/phicomm-io/iotcloud-community-firmware/blob/8778fd38aedb47e7e524261c806d0dd0097afdbf/frontend.lock.json) 指定，源自 [iotcloud-community-frontend a582ed4d](https://github.com/phicomm-io/iotcloud-community-frontend/tree/a582ed4d0fa055cdb809311dec4a2ec20daccbac)。仅将 `devices/daikin/index.html.gz` 嵌入 G2。
- [上游第三方声明](https://github.com/phicomm-io/iotcloud-community-firmware/blob/8778fd38aedb47e7e524261c806d0dd0097afdbf/THIRD_PARTY_NOTICES.md) 和 [PlatformIO 配置](https://github.com/phicomm-io/iotcloud-community-firmware/blob/8778fd38aedb47e7e524261c806d0dd0097afdbf/DAIKIN/platformio.ini) 列出各平台来源。

## 组件

| 组件 | 来源与声明 |
| --- | --- |
| micro-ecc | [源代码](https://github.com/phicomm-io/iotcloud-community-firmware/tree/8778fd38aedb47e7e524261c806d0dd0097afdbf/common/ota/vendor) · [BSD-2-Clause](Licenses/micro-ecc.txt) |
| newlib 数字转换 | [源代码](https://github.com/phicomm-io/iotcloud-community-firmware/tree/8778fd38aedb47e7e524261c806d0dd0097afdbf/common/json_numeric) · [许可汇集](Licenses/newlib-numeric.txt) |
| ArduinoJson 6.21.5 | [源代码](https://github.com/bblanchon/ArduinoJson/tree/v6.21.5) · [MIT](Licenses/ArduinoJson.txt) |
| Arduino-ESP32 2.0.17 | [源代码](https://github.com/espressif/arduino-esp32/tree/2.0.17) · [LGPL-2.1-or-later](Licenses/Arduino-ESP32.txt) · [libb64 声明](Licenses/libb64.txt) |
| ESP-IDF 4.4.7 | [源代码](https://github.com/espressif/esp-idf/tree/v4.4.7) · [Apache-2.0](Licenses/ESP-IDF.txt)，其余组件以各自源文件声明为准 |
| PlatformIO Espressif 32 6.12.0 | [平台及工具链配置](https://github.com/platformio/platform-espressif32/tree/v6.12.0)，使用 Xtensa GCC 8.4.0 2021r2-patch5 |
| certifi 2026.11.20 | [Mozilla 根证书来源](https://github.com/certifi/python-certifi/tree/2026.11.20) · [MPL-2.0 声明](Licenses/certifi.txt) · 固件按集成脚本选取公共根证书 |

This product includes software developed by the University of California, Berkeley.

可选部署工具按 `CloudAir/cloud/package-lock.json` 获取 Wrangler 及相关依赖，其许可随对应软件包提供。
