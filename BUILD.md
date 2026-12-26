# 从源码构建

[v0.3.0](https://github.com/CatFairy114514/RoomAir-G2/tree/v0.3.0) 包含 Mac 应用 0.3.0（构建 15）与通用固件 `1.0.0-8778fd-air2.2`。通用固件沿用 `air2.1` 的配对格式。早期定制 `air2` 使用不同的配对记录和所有者校验方式，请勿混刷。

使用下面的命令从对应标签开始，或下载 [GitHub 源码归档](https://github.com/CatFairy114514/RoomAir-G2/archive/refs/tags/v0.3.0.zip) 并进入解压目录。所有构建均在本地执行，无需设备、密钥或 Cloudflare 账户。

```sh
git clone --depth 1 --branch v0.3.0 https://github.com/CatFairy114514/RoomAir-G2.git
cd RoomAir-G2
```

## macOS 应用

在 Mac 上安装带有 Swift 6 的 Xcode 或命令行工具。此版本使用 Apple Swift 6.4.4 构建。需要 `swift`、`strip`、`lipo`、`otool`、`install_name_tool`、`iconutil` 和 `codesign`。

```sh
./Scripts/build-local.sh
codesign --verify --strict --deep "dist/室内空气.app"
lipo -archs "dist/室内空气.app/Contents/MacOS/RoomAir"
```

该脚本编译 arm64 和 x86_64 两个架构、合并程序、生成图标并执行 ad hoc 签名。若输出目录已有同名应用，请指定新的 `ROOMAIR_OUTPUT_DIR`。不同 SDK 或编译器可能产生不同的可执行文件。

## G2 固件

使用 macOS 或 Linux、Git 和 Python 3.11 或 3.12。首次构建需要访问 GitHub、Python 软件包索引和 PlatformIO。

```sh
python3.11 -m venv .venv
.venv/bin/python -m pip install -r Scripts/firmware-requirements.txt
.venv/bin/python Scripts/build-firmware.py
```

脚本在临时目录取得 [OpenIoT v1.0.0 源码](https://github.com/phicomm-io/iotcloud-community-firmware/tree/8778fd38aedb47e7e524261c806d0dd0097afdbf) 并校验完整提交。`CloudAir/tools/overlay.py` 将 `CloudAir/firmware` 的代码接入 G2 固件，生成 HTTPS 公共根证书列表，注册局域网配置接口，接入采集、升级互斥和恢复出厂流程。`CloudAir/tools/build_paths.py` 将编译器和工具链诊断中的绝对路径改为可移植名称。

构建只使用 PlatformIO 环境 `bry88ab` 和 `full`，前端由上游锁文件按提交和 SHA-256 校验。构建脚本检查型号、分区容量、应用摘要和文件路径，再调用原厂发送器离线验证。输出为 `dist/RoomAir-BRY88AB151K.ota.bin.raw`。使用 `--output` 可指定其他空目录。构建命令不会向设备发送文件。

若下载受限，可预先取得[固定版本的前端文件](https://github.com/phicomm-io/iotcloud-community-frontend/releases/download/frontend-a582ed4d0fa055cdb809311dec4a2ec20daccbac/frontend.tar.gz)，在运行构建前将 `PHICOMM_FRONTEND_ARCHIVE` 设为该文件路径。仍会校验摘要并只嵌入 G2 设备页面。

## 生成发布文件

在 Mac 上完成两个构建后执行以下命令。

```sh
.venv/bin/python Scripts/release.py --artifacts dist --output dist
```

发布工具按固定清单装入应用、固件、安装说明、原厂发送器、可选云端工具和许可。它会核对公布的固件摘要、签名和架构，再解压验证每个文件。输出 ZIP 和外部 `SHA256SUMS`。若改动了固件或版本，需独立复核镜像和文档后再更新版本号、摘要和下载链接。

[对应源码与依赖](THIRD_PARTY.md) · [安装](INSTALL.md) · [可选接收端](CloudAir/SETUP.md)
