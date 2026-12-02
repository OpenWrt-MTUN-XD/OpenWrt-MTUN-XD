# 80 端口

MTUN-XD 把面板和 API 统一挂到 80 端口：

```text
/            LuCI
/ui/         MetaCubeXD
/version     mihomo API
```

## 适配顺序

```text
1. uhttpd 支持 Proxy raw stream → 原生 proxy_prefix
2. nginx 占用 80 → nginx locations
3. 否则 → 独立 HAProxy 实例
4. 都不可用 → 明确提示直接访问 :9090
```

## 检查

```sh
mtun-xd expose status
uci show uhttpd.main.proxy_prefix
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1/ui/
```

## nginx / HAProxy 注意

- nginx 方案会生成 `/etc/nginx/conf.d/mtun-xd.locations`
- HAProxy 使用独立配置、PID 和 init
- 不覆盖外部 `/etc/haproxy.cfg`
- 卸载或 `expose off` 会还原 uhttpd 监听

如果 80 被其他服务占用，不要强行覆盖；使用面板的 9090 地址，或先调整端口占用。
