# 可选的 Cloudflare 分钟归档

只需 Mac 本地读数时，可以略过本页。下列操作会在**你自己的 Cloudflare 账户**中创建一个 Worker 和一个 D1 数据库。每套配置对应一台 G2。设备每分钟最多生成一条记录，全天最多 1,440 条。费用还取决于重试、读取、写入、索引和累计存储，使用前请核对 [Workers 计费](https://developers.cloudflare.com/workers/platform/pricing/) 和 [D1 计费](https://developers.cloudflare.com/d1/platform/pricing/)。

## 准备

- 完成[本地连接](../INSTALL.md#mac)。在设备页面核对 `1.0.0-8778fd-air2.2` 或上一版 `1.0.0-8778fd-air2.1` 与 `full`，设置独立的设备管理密码，再让 Mac 重新连接。仅在可信局域网中输入该密码。已配对且能读到云端的 Mac 可直接查看[云端健康](#health)，无需重新配对。
- 准备 Python 3.11 或更新版本、Node.js 24 和 npm、OpenSSL。登录 Cloudflare 控制台，确认目标账户已启用 Workers 和 `workers.dev` 子域名。
- 在解压后的主文件夹打开终端。命令均相对于该目录运行。凭据保存在当前 Mac 用户的专用应用支持目录中。不要将该目录上传到代码托管平台或发送给他人。

```sh
python3 --version
node --version
npm --version
openssl version
python3 -m venv .venv
.venv/bin/python -m pip install msgpack==1.1.2
```

<a id="upgrade"></a>
## 已有 0.2.1 接收端

只更新 Mac 应用可以跳过以下操作。要使用批量补发，先更新同一个 Worker，再更新设备。再次运行 `configure.py deploy` 只会核对已经登记的服务，不会替换现有代码。

1. 用原来的 Mac 账户运行 `.venv/bin/python CloudAir/tools/archive.py collect`，核对导出内容。单独加密备份本机 `RoomAirCloud` 目录，按 [D1 导出说明](https://developers.cloudflare.com/d1/best-practices/import-export-data/)保留数据库副本。在 Cloudflare 中核对原 Worker、域名和绑定，保存现有代码及正在服务的版本编号。
2. 在该 Worker 的代码编辑器里，用本包的 [worker.mjs](cloud/worker.mjs) 更新入口模块，保留原来的 `DB`、`AIR_RATE`、`PAIR_SHA`、`READ_SHA` 和路由。按[版本与部署说明](https://developers.cloudflare.com/workers/versions-and-deployments/)复核后发布。不要重新执行 `schema.sql`、创建新数据库或更换凭据。若修改过接收端或用其他方式管理部署，请先比对改动。
3. 先用 `.venv/bin/python CloudAir/tools/archive.py latest` 和 Mac 核对旧固件仍能写入、新样本能读取。异常时按[回退说明](https://developers.cloudflare.com/workers/versions-and-deployments/rollbacks/)恢复原 Worker 版本。回退 Worker 不会还原 D1 数据。
4. 按[已安装 OpenIoT 的设备](../INSTALL.md#openiot)核对型号、供电、配对格式和待发数。更新后确认本机和云端都能读到新样本。没有积压时「批量确认」为零属于正常现象。

## 1. 创建自己的接收端

```sh
.venv/bin/python CloudAir/tools/configure.py login
.venv/bin/python CloudAir/tools/configure.py deploy
```

第一条命令从锁文件安装 Wrangler，随后打开 Cloudflare 授权。第二条命令创建唯一命名的 Worker 和 D1，检查匿名访问、读写权限隔离和数据库来源。首次运行会生成本地控制密钥。账户有多个组织时，在当前终端用 `CLOUDFLARE_ACCOUNT_ID` 明确选定目标账户再部署。重复运行会核对既有资源，不会主动重建已登记的数据库。

**有自定义域名的用户**可以在首次配对前选择专用子域名。这一步可选。请在传感器使用的网络中确认接收端可达。若资源已创建而 `workers.dev` 无法直连，可按 [Cloudflare 自定义域名说明](https://developers.cloudflare.com/workers/configuration/routing/custom-domains/) 给这个 Worker 新增一个未占用的专用子域名。最左侧标签必须等于部署时输出的完整 Worker 名称。等待证书生效后，输入自己配置的完整主机名，省略协议和路径。

```sh
printf '专用子域名 '
IFS= read -r DOMAIN
.venv/bin/python CloudAir/tools/configure.py domain "$DOMAIN"
```

这条命令只验证和记录已绑定的地址，不修改 DNS。首次绑定后，设备将固定接收端和控制身份。请在启用前选好长期可用的主机名，配对后不支持直接切换。

## 2. 启用并确认收到数据

设备正常启动至少 90 秒并完成校时后执行。密码只在终端隐藏提示处输入，勿把密码写进命令。

```sh
.venv/bin/python CloudAir/tools/configure.py on
.venv/bin/python CloudAir/tools/configure.py status
```

过两三分钟再次运行 `status`，检查「已确认」是否增加、「待发」是否回落。也可以查看云端最后一条真实记录。

```sh
.venv/bin/python CloudAir/tools/archive.py latest
```

回到 Mac 应用的设置，点「检查配置」或「立即同步」。确认本地显示了同步时间和云端记录时间。设备确认启用只代表写入开关已开启，**以云端收到分钟记录为准**。

## 3. 同步、备份与停用

- Mac 按本地日历每天增量同步，错过时在启动或唤醒后检查。一次同步可能分成多个请求，每页最多 500 条。
- 若云端尚未到达同步时上一个完整分钟，会根据落后量等待约 5 至 30 分钟，再补读一次。跨日由新一天的正常同步接手。迟到的数据按写入顺序下载，按采样时间显示。手动同步随时可用。
- 温度、湿度、CO₂、PM2.5、PM10、TVOC 会随采样时间和读数时效通过 HTTPS 发送。甲醛扩展只在本地记录。无效读数留空。每个月可以用下面的命令增量归档，并另存 CSV 和 SQLite 备份。

```sh
.venv/bin/python CloudAir/tools/archive.py collect
```

归档工具输出保存位置，独立于 Mac 应用的曲线数据库。此操作不会删除 D1 中的历史。请定期检查账户用量，并将本机的 `RoomAirCloud` 目录单独加密备份。该目录含控制密钥和读写授权信息，丢失后可能需要重新配对和建立新的接收端。

- 暂时停用时，先确认队列已经清空，再运行 `.venv/bin/python CloudAir/tools/configure.py off`。这会保留绑定和云端历史。重新开启用 `on`。
- 更换设备写入凭据时，依次运行 `off`、`rotate`、`on`。更换中断时，先用原有本机配置重试 `rotate`。请勿在未经备份的情况下删除绑定文件。
- 停用设备不会删除 Worker 或 D1。如果决定永久停用，请先下载并核实备份，再在 Cloudflare 控制台核对资源名称，自行清理对应资源。

<a id="health"></a>
## 健康检查与异常提醒

G2 通过家庭网络直接上传并自行补发。Mac 关机、退出应用或不开启系统通知，都不影响 G2 上报。Mac 负责本机直读、只读核对和历史下载。

从 Mac 0.3.0 起，点击菜单栏的云端状态或在主窗口按 `⌘U` 即可查看。正常情况下，应用约每 30 秒顺带检查一次已验证设备的上报状态，每 2 分钟独立查询一次云端最新记录。检测到滞后或读取异常后通常每分钟复查。没有只读配置时保留本地采集。按「刷新状态」可以提前核对，设备状态会随下一次成功直连更新。

| 显示项 | 如何理解 |
| --- | --- |
| 直连读取 | Mac 最近一次从局域网读到设备状态的时间 |
| 设备确认 | 设备最后收到成功回执的样本采集时间。回执延迟时，云端可能已经收到样本 |
| 云端采样 | 最近一次只读查询中，接收端最新记录的采集时间 |
| 本机下载 | 这台 Mac 完成历史下载或补读的时间。健康检查不会移动历史游标 |

应用运行时菜单栏会标出需要处理的故障。「云端健康」里的系统通知可以按需开启。关闭主窗口后仍会检查，Mac 休眠或退出应用时暂停检查。

- 自动重试、等回执和短暂的 Mac 读取超时只更新状态。队列达到 45/60、检测到新增丢弃或拒收、存储异常或保护启动时加急。连续 5 分钟未生成样本、连续 5 分钟因内存保护无法发起请求、授权被拒等故障会另外提示。
- 在没有直连队列信息或队列为空时，连续两次读到云端最新样本至少落后 45 分钟，或持续 45 分钟读到空记录，才提醒检查。只读网络中断不会被误判为设备停发。
- 同一故障同一级别只提醒一次。设备端故障需要看到新的回执、空队列和近期云端样本才能确认恢复。仅云端检查出现异常时，在外网也可以核对恢复情况。恢复后自动解除并在详情中留痕，不再弹出横幅。
- 「上报诊断」显示本次开机的失败尝试、队列丢弃、拒收及支持的内存指标。失败按请求计数，已确认按记录计数。同一条样本可以重试多次。「批量确认」和「复用连接」可能指同一条记录，两者都已计入总确认数。

## 积压时如何补发

`air2.2` 固件在创建 HTTPS 连接前检查 TLS 可用内存。在连续内存变小时，先检查实际可分配的缓冲区。资源不足时保留待发记录，待内存恢复后重试。

平时仍用 `/v1/sample` 每次确认一条。有积压时，固件会向同一主机的 `/v1/batch` 一次提交最多 10 条。接收端在同一事务中按分钟插入缺失记录，并核对每条记录的采样时间、数值和数据年龄。全部匹配才返回 204。设备每轮最多尝试 4 个请求，快连接一轮最多确认 40 条，慢连接可能只完成一批。

如果连接中断，设备会保留未确认的记录并重发。原数据相同的重复请求会得到回执。遇到同分钟内容冲突等问题时，设备先转回单条核对，仅对单独明确拒收的记录计数并继续。旧接收端没有批量接口时自动改用单条，之后重新尝试批量。更新现有接收端时保留原绑定、授权和 D1 表，无需重新配对。

## 读数没有到达时

先检查传感器是否接上 Wi-Fi、时钟是否正确、域名在该网络上是否可用，以及 TLS 证书链是否兼容。接收端应允许设备直接发起 HTTPS 请求，不能要求浏览器交互。若设备异常重启，云端发送会暂停，请先检查供电和设备状态。

传感器在内存里最多排队 60 条。队列满时挤出最早的记录，断电、重启或恢复出厂设置可能丢失待发记录。App 只能补回已送达云端或曾由本机采集的读数。请勿公开终端日志、密码、私钥、读取令牌、完整设备编号或家庭网络信息。
