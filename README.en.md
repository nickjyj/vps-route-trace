# vps-route-trace

English | [中文](README.md)

Tests the return route from a Linux VPS to mainland China and names the
backbone each route takes: China Telecom CN2 GIA, CN2 GT or 163, China Unicom
9929 or 4837, China Mobile CMIN2 or CMI. It traces to Telecom, Unicom, Mobile
and CERNET (education network) endpoints in Beijing, Shanghai and Guangzhou,
then prints a summary table. The output is in Chinese.

## Usage

```sh
curl -fsSLO https://raw.githubusercontent.com/nickjyj/vps-route-trace/main/route-trace.sh
sudo bash route-trace.sh          # asks what to test
sudo bash route-trace.sh all      # every target
sudo bash route-trace.sh ct       # one carrier: ct, cu, cm or edu
sudo bash route-trace.sh 1.2.3.4  # one address; its carrier is read from the trace
```

Needs root, `curl`, `jq` and `sha256sum`. On first run it installs
[NextTrace](https://github.com/nxtrace/NTrace-core) from its GitHub release to
`/usr/local/bin/nexttrace` after checking the SHA-256 checksum.

## How the route is named

The route is the first known backbone on the path. Later hops, including the
target's own network, do not change it. CN2 GIA and CN2 GT both use AS4809; the
path is CN2 GT when it also enters 163 (`202.97.0.0/17`). A path through
China Unicom Global (AS10099, AS19174) is named by the backbone it enters next:
9929 or 4837. A path with no known backbone shows as unrecognised; running it
again often helps.

Treat the result as a guide. The real route and speed can differ.

The targets are NextTrace's own endpoint hosts (`*.endpoint.nxtrace.org`), so
they stay current when an IP changes.

## Credits

Inspired by [BestTrace.sh](https://besttrace.sh) by 搬瓦工中文网
([bwg.net](https://bwg.net)).

## License

[MIT](LICENSE)
