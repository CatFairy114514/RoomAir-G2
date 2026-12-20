# 可选的 Cloudflare 分钟归档

只需 Mac 本地读数时，可以略过本页。下列操作会在**你自己的 Cloudflare 账户**中创建一个 Worker 和一个 D1 数据库。每套配置对应一台 G2。设备每分钟最多生成一条记录，全天最多 1,440 条。费用还取决于重试、读取、写入、索引和累计存储，使用前请核对 [Workers 计费](https://developers.cloudflare.com/workers/platform/pricing/) 和 [D1 计费](https://developers.cloudflare.com/d1/platform/pricing/)。

## 准备

- 完成[本地连接](../INSTALL.md#mac)。在设备页面核对 `1.0.0-8778fd-air2.1` 与 `full`，设置独立的设备管理密码，再让 Mac 重新连接。仅在可信局域网中输入该密码。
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

## 读数没有到达时

先检查传感器是否接上 Wi-Fi、时钟是否正确、域名在该网络上是否可用，以及 TLS 证书链是否兼容。接收端应允许设备直接发起 HTTPS 请求，不能要求浏览器交互。若设备异常重启，云端发送会暂停，请先检查供电和设备状态。

传感器在内存里最多排队 60 条。队列满时挤出最早的记录，断电、重启或恢复出厂设置可能丢失待发记录。App 只能补回已送达云端或曾由本机采集的读数。请勿公开终端日志、密码、私钥、读取令牌、完整设备编号或家庭网络信息。
