# vps-route-trace

[English](README.en.md) | 中文

测试 Linux VPS 到中国大陆的回程路由，并判断每条路由走的骨干网：电信 CN2 GIA、
CN2 GT 或 163，联通 9929 或 4837，移动 CMIN2 或 CMI。测试目标是北京、上海、
广州三地的电信、联通、移动和教育网节点。全部测完后输出一张汇总表。

## 使用方法

```sh
curl -fsSLO https://raw.githubusercontent.com/nickjyj/vps-route-trace/main/route-trace.sh
sudo bash route-trace.sh          # 运行后选择要测试的目标
sudo bash route-trace.sh all      # 测试全部目标
sudo bash route-trace.sh ct       # 只测一个运营商：ct、cu、cm 或 edu
sudo bash route-trace.sh 1.2.3.4  # 只测一个地址，运营商从路由结果中识别
```

需要 root 权限，以及 `curl`、`jq` 和 `sha256sum`。首次运行时会从 GitHub
Releases 下载 [NextTrace](https://github.com/nxtrace/NTrace-core)，校验 SHA-256
后安装到 `/usr/local/bin/nexttrace`。

## 线路如何判断

线路按路径上第一个能识别的骨干网来定，之后的跳点（包括目标自己的网络）不影响结果。
CN2 GIA 和 CN2 GT 都走 AS4809；如果路径还进入了 163（`202.97.0.0/17`），就判为 CN2 GT。
联通国际（AS10099、AS19174）之后进入 9929 的判为 9929，进入 4837 的判为 4837。
路径上没有可识别骨干网时显示“未识别”，重新测一次通常就能识别。

结果仅供参考，实际路由和速度可能不同。

测试目标使用 NextTrace 官方的节点域名（`*.endpoint.nxtrace.org`），节点 IP
变化时会自动跟上。

## 致谢

参考了搬瓦工中文网（[bwg.net](https://bwg.net)）的
[BestTrace.sh](https://besttrace.sh)。

## 许可证

[MIT](LICENSE)
