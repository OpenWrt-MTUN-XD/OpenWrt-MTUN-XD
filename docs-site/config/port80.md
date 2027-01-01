# 80 端口

本文说明 80 端口的挂载方案与适配顺序。

MTUN-XD 将面板与 API 统一挂载到 80 端口：

| 路径 | 服务 |
| --- | --- |
| `/` | LuCI |
| `/ui/` | MetaCubeXD |
| `/version` | mihomo API |

## 适配顺序

按以下顺序尝试，命中即停止：

1. uhttpd 支持 `Proxy raw stream`：使用原生 `proxy_prefix`
2. nginx 占用 80：写入 nginx locations
3. 以上均不适用：启动独立 HAProxy 实例
4. 全部不可用：提示直接访问 `:9090`

## 检查

```sh
mtun-xd expose status
uci show uhttpd.main.proxy_prefix
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1/ui/
```

## nginx 与 HAProxy 注意事项

- nginx 方案生成 `/etc/nginx/conf.d/mtun-xd.locations`
- HAProxy 使用独立配置、PID 与 init 脚本
- 不覆盖外部 `/etc/haproxy.cfg`
- 卸载或执行 `expose off` 时还原 uhttpd 监听

80 端口已被其他服务占用时不应强制覆盖，应改用面板 9090 地址，或先调整端口占用。

## 关闭自动挂载

`/etc/config/mtun-xd` 的 `main` 段中设置 `option expose '0'`，表示不要自动挂载或修复 80 端口：

- 已有 80 挂载且实际可访问时保持不动，`setup` 与正常路径一样显示 `✔ on`，不输出告警
- 尚未挂载或 80 当前不可访问时，`setup` 会提示 80 不可访问、面板仅本机可访问
- 需要时仍可手动执行 `mtun-xd expose on`；改回 `option expose '1'` 后，`setup` 和开机自检会恢复自动检查
