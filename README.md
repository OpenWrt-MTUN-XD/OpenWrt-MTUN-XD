<p align="center"><img src="https://cdn.jsdelivr.net/gh/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD@main/docs/assets/banner.jpg" alt="MTUN-XD"></p>

<h1 align="center">墨枢云境</h1>

<p align="center">
  OpenWrt / iStoreOS 的 Mihomo 管理套件
</p>

<p align="center">
  <strong>简体中文</strong> | <a href="README.en.md">English</a>
</p>

<p align="center">
  <a href="https://github.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD/ci.yml?branch=main&label=CI" alt="CI"></a>
  <a href="https://docs.mtun-xd.wxcircle.top/"><img src="https://img.shields.io/badge/docs-online-6366f1" alt="文档"></a>
</p>

---

## 项目介绍

套件把 Mihomo 核心、MetaCubeXD UI、配置生成器、维护功能，收进 LuCI 的「服务 → 墨枢云境」统一入口。

## 设计理念

MTUN-XD 不以功能堆叠为目标，而是优先保证稳定性、可控性与行为可预期。

- **配置可审计**：固定键序，支持 Diff，便于审查与回滚。
- **边界清晰**：除 WAN 地址集合修补失败兜底外，不擅自重启内核或删除文件，保留用户控制权。
- **默认克制**：广告拦截默认关闭，不引入不必要的运行变量。
- **部署可靠**：GEO 数据本地预置，降低首次启动对外网的依赖；内核每 24 小时检查 GEO 更新，仅内容变化时替换。
- **质量可验证**：完整打包自检与 Golden 基线，确保变更经过验证。
- **节点自主**：不提供机场订阅托管与自动拉取，节点来源由用户掌控。

> 让行为可预期，让变更可审计，让运行有保障。

### 质量验证

```sh
python tests/test_package.py --strict  # 严格打包自检（禁止 SKIP，含视图自愈、脚本约定）
sh tests/test_compat_env.sh       # 精简 BusyBox / 缺 applet 模拟回归
sh tests/test_apply_revision.sh   # 载入配置 revision 乐观锁 / 写锁回归
sh tests/test_apply_net.sh        # WAN 环境探针（GET ?net=1）回归
bun test generator/tests/unit     # 565 项单元测试（含 Golden 基线逐字节比对）
sh tools/check-shell.sh           # shell 语法检查
sh tools/check-test-env.sh        # 本机测试环境自检（缺 jq/openssl/pgrep 单独说明）
```

CI 结果：[Actions](https://github.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD/actions/workflows/ci.yml) · 发布验收：[RELEASE-CHECKLIST](docs/RELEASE-CHECKLIST.md)

### 界面预览

<p align="center">
  <img src="https://cdn.jsdelivr.net/gh/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD@main/docs/panel-2026.png" alt="控制面板（MetaCubeXD）" width="100%">
</p>

<p align="center"><sub>控制面板：流量、内存、连接数实时视图，支持代理 / 规则 / 连接管理</sub></p>

### 功能特性

- **控制面板**：内嵌 MetaCubeXD，跟随 LuCI 明暗主题。
- **连接检测**：由路由器主机侧探测百度 / 谷歌 / GitHub 延迟（远程管理时看到的也是路由器自身出网），进入控制面板 / 配置工具 / 维护中心时自动检测一次；三页统一为 36px 高胶囊延迟卡，可点击复测；同一连接 2 次 HTTP HEAD 取最低值。
- **一键载入**：写盘前 `mihomo -t` 校验，失败回滚并保留备份。
- **配置备份与恢复**：下载当前生效的 `config.yaml`（含节点与凭据，请妥善保管）；本地修改后可恢复，复用写盘校验、失败回滚与 revision 保护。
- **统一入口**：LuCI、面板、配置工具同走 80 端口，无需记端口。
- **维护中心**：顶部一个 30px 高胶囊启停按钮按内核状态切换启动 / 停止，按钮底色表示运行态（绿=运行中、灰=已停止），圆点表示动作色（红=停止、蓝=启动）；核心 / 面板 / 套件分别更新，后台执行，日志可查。
- **分流与分组**：精准分流、按设备 IP 分配出口、多节点自动负载均衡。
- **配置生成器**：导入节点（分享链接 / 一次性订阅 URL / Clash YAML / SIP008 / sing-box JSON），生成可用的 `config.yaml`；订阅只手动拉取，不托管、不自动更新。
- **MTU / IPv6 建议**：按 WAN 实际接口 MTU、TUN 栈和实际写入的节点类型给出只读建议并说明依据；未导入节点或生成失败时不计算

### 系统要求

- root 权限，安装过程需要联网
- 磁盘空间足够放下对应架构的 Mihomo 核心
- OpenWrt / iStoreOS，包管理器为 APK 或 OPKG

### 推荐环境

- **主题：[Argon](https://github.com/jerrykuku/luci-theme-argon)** —— 推荐使用，界面已适配 Argon，支持明暗主题切换。
- **系统：[iStoreOS](https://fw.koolcenter.com/)** —— 主要测试平台，已实测 24.10.8 和 25.12.6。其他 OpenWrt 系固件也可使用。

## 安装与配置

### 方式一：路由器直接安装（推荐）

SSH 登录路由器，以 root 执行：

```sh
# GitHub（备用地址）
curl -fsSL https://raw.githubusercontent.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD/main/install.sh -o /tmp/mtun-xd-install.sh && sh /tmp/mtun-xd-install.sh
```

国内访问 GitHub 不稳时用 CF 镜像（推荐，也是 install.sh、核心和面板的首选源）：

```sh
curl -fsSL https://mtun-xd.wxcircle.top/install.sh -o /tmp/mtun-xd-install.sh && sh /tmp/mtun-xd-install.sh
```

安装成功后安装器会自动删除 `/tmp/mtun-xd-install.sh`；若安装失败则保留，方便原样重试和排查。后台模式（`install.sh bg`）下入口脚本在父进程退出时即删除，实际安装脚本副本为 `/tmp/mtun-xd.install.sh`，失败时保留。

安装器执行 apk / opkg 软件源索引更新时最多等待 30 秒；源不可达、数据库被占用或超时会明确告警并跳过本次更新，继续使用本机已有缓存索引安装套件包，不会卡在第 1 步。

安装完成后进入 **LuCI → 服务 → MTUN-XD**（中文界面显示「墨枢云境」）。

### 方式二：编进固件

把套件作为软件包编进 OpenWrt / iStoreOS 镜像：首次开机联网后自动拉取核心与面板，与上面的独立安装共用同一套 `setup` 实现。

步骤见 [openwrt/README.md](openwrt/README.md)。

### 离线安装

Release 里的 `.apk` / `.ipk` 可以离线装套件本体（不含核心与面板，约 73 KB）：

```sh
# APK 固件（OpenWrt 25.12 / iStoreOS 25.12）
apk add --allow-untrusted /tmp/luci-app-mtun-xd-*.apk
# OPKG 固件（OpenWrt 24.10 及更早）
opkg install /tmp/luci-app-mtun-xd_*.ipk
```

注意：首次 `mtun-xd setup` 仍需联网拉取核心、面板与 GEO 数据；完全离线时，可把另一台已装好的 `/etc/mihomo` 整目录拷过来再执行 `mtun-xd setup`，已有的核心、面板与 GEO 会被复用，缺的部分仍需网络补齐。`config.yaml` 不会被覆盖。

### 初始配置

安装后会得到一份最小可用配置：

| 配置项 | 默认值 |
| --- | :---: |
| External UI | `ui` |
| 面板密码 | `123456` |
| External Controller | `127.0.0.1:9090` |

> 首次登录后建议立即修改默认密码。

首次使用在「配置工具」里导入节点、生成配置，再点「载入配置文件」。如需手动改 YAML，可先点「备份当前配置」，修改后再点「恢复备份配置」。

### 安全说明

默认监听（`127.0.0.1:9090`）。如需开放访问，请设置 `secret` 并限制防火墙访问范围，切勿将控制端口暴露到公网。

## 使用与维护

### 开机启动

重启后，Mihomo 核心延迟 40 秒启动。

此延迟用于等待 USB 存储、PPPoE 拨号及网络链路等底层环境完成初始化。

### 组件更新

「维护中心」的按钮等价于下面这些命令，顺序与页面一致（核心 → 面板 → 套件）：

| 维护中心按钮 | SSH 命令 | 实际更新范围 |
| --- | --- | --- |
| 更新核心 | `/usr/sbin/mtun-xd core` | 只更新核心二进制 |
| 更新面板 | `/usr/sbin/mtun-xd ui` | 只换面板静态文件 |
| 更新套件 | `/usr/sbin/mtun-xd console` | 仅更新套件包（ipk/apk 内文件）并做收尾对齐：重写面板接入配置 `.config.js`（seed-panel）、按需恢复 80 端口映射（expose ensure）、对齐最新配置工具（tool）；**不更新核心、不更新 MetaCubeXD 面板静态文件、不补装 GEO**，不动 `config.yaml` |

顶部是一个 30px 高胶囊启停按钮，带状态小圆点：运行中时绿色按钮显示「停止 ● 服务」（红点），已停止时灰色按钮显示「启动 ● 服务」（蓝点）；升级期间会锁定，结束后按实际状态恢复。

### 卸载

```sh
mtun-xd uninstall --purge   # 全部删除
mtun-xd uninstall           # 保留 config.yaml 和 GEO
```

## 项目资料

**项目声明**

其他渠道发布的「同款版」「定制版」与本项目无关。

套件正式发布渠道仅限 GitHub 仓库及 Releases，以及 CF 镜像。

`MTUN-XD`、`墨枢云境`、`墨樞雲境` 及 Logo 未授权第三方使用。**代码授权不代表品牌授权。**

安装脚本内置摘要校验，套件安装包仅从上述渠道获取；核心与面板则从各自上游官方渠道获取。

**版本规范**

版本号采用 SemVer：正式版本 `vMAJOR.MINOR.PATCH`，开发测试可用 `-alpha.N` / `-beta.N` / `-rc.N`；MTUN-XD 套件与配置工具共用同一个版本号。已发布的 Git tag 不覆盖、不修改。详见[版本规范与发布](https://docs.mtun-xd.wxcircle.top/reference/release)。

**项目链接**

[GitHub 仓库](https://github.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD) · [版本发布](https://github.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD/releases) · [Telegram 群组](https://t.me/mtunxd) · [安全报告](https://github.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD/blob/main/SECURITY.md) · [参与开发](https://github.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD/blob/main/CONTRIBUTING.md) · [发布验收清单](https://github.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD/blob/main/docs/RELEASE-CHECKLIST.md) · [项目架构](https://github.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD/blob/main/docs/ARCHITECTURE.md) · [品牌与商标声明](https://github.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD/blob/main/TRADEMARK.md)
