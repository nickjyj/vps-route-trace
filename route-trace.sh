#!/bin/bash
# route-trace: return-route test from a VPS to mainland China, using NextTrace.
# Inspired by BestTrace.sh (https://besttrace.sh).

# sudo on RHEL-family systems drops /usr/local/bin from PATH.
PATH=$PATH:/usr/local/bin

if [ -t 1 ]; then
    c_red=$'\e[31m' c_green=$'\e[32m' c_yellow=$'\e[33m' c_cyan=$'\e[36m' c_bold=$'\e[1m' c_off=$'\e[0m'
else
    c_red='' c_green='' c_yellow='' c_cyan='' c_bold='' c_off=''
fi

usage() {
    cat <<'EOF'
Usage: sudo bash route-trace.sh [all | ct | cu | cm | edu | <IP or host>]

Traces the return route from this server to mainland China and names the
backbone it takes. Without an argument it asks what to test.

  all   every target (the default)
  ct    China Telecom      cu   China Unicom
  cm    China Mobile       edu  CERNET (education network)
  <IP>  one address; its carrier is read from the trace
EOF
}

say()   { printf '%s\n' "$*"; }
paint() { printf '%s%s%s\n' "$1" "$2" "$c_off"; }
die()   { paint "$c_red" "$*" >&2; exit 1; }
rule()  { say '------------------------------------------------------------'; }

CARRIERS=(CT CU CM EDU OTHER)
declare -A CARRIER_NAME=([CT]=电信 [CU]=联通 [CM]=移动 [EDU]=教育网 [OTHER]=其他)

# City|carrier|host. The nxtrace.org hosts come from NextTrace's fast_trace list; NextTrace updates their DNS when an IP retires.
TARGETS=(
    "北京|CT|ipv4.pek-4134.endpoint.nxtrace.org"
    "北京|CU|ipv4.pek-4837.endpoint.nxtrace.org"
    "北京|CM|ipv4.pek-9808.endpoint.nxtrace.org"
    "北京|EDU|ipv4.pek-4538.endpoint.nxtrace.org"
    "上海|CT|ipv4.sha-4134.endpoint.nxtrace.org"
    "上海|CU|ipv4.sha-4837.endpoint.nxtrace.org"
    "上海|CM|ipv4.sha-9808.endpoint.nxtrace.org"
    "上海|EDU|ipv4.sha-4538.endpoint.nxtrace.org"
    "广州|CT|ipv4.can-4134.endpoint.nxtrace.org"
    "广州|CU|ipv4.can-4837.endpoint.nxtrace.org"
    "广州|CM|ipv4.can-9808.endpoint.nxtrace.org"
    "广州|EDU|ipv4.can-4538.endpoint.nxtrace.org"
)

declare -A ROUTE_COLOR ROUTE_LABEL ROUTE_NOTE
route() { ROUTE_COLOR[$1]=$2; ROUTE_LABEL[$1]=$3; ROUTE_NOTE[$1]=$4; }
route CN2   "$c_green"  "电信 CN2 GIA" "走 AS4809，没有经过 163 (202.97.0.0/17)"
route CN2GT "$c_yellow" "电信 CN2 GT"  "出境段走 AS4809，入境后转到 163 (202.97.0.0/17)"
route 163   "$c_red"    "电信 163"     "电信普通骨干 AS4134 (202.97.0.0/17)"
route CUG   ""          "联通 CUG"     "走联通国际 AS10099 / AS19174，入境后的骨干没有识别出来"
route 9929  "$c_green"  "联通 9929"    "联通精品网 AS9929"
route 4837  "$c_cyan"   "联通 4837"    "联通普通骨干 AS4837"
route CMIN2 "$c_green"  "移动 CMIN2"   "移动精品网 AS58807"
route CMI   "$c_cyan"   "移动 CMI"     "移动国际 AS58453"
route NONE  ""          "未识别"       "路径上没有可识别的骨干网，可以再测一次"

install_nexttrace() {
    local arch asset json url digest sum bin=$WORK/nexttrace
    case "$(uname -m)" in
        x86_64|amd64)  arch=amd64 ;;
        aarch64|arm64) arch=arm64 ;;
        armv7*)        arch=armv7 ;;
        i?86)          arch=386 ;;
        *) paint "$c_red" "不支持的架构：$(uname -m)" >&2; return 1 ;;
    esac
    command -v curl >/dev/null && command -v jq >/dev/null && command -v sha256sum >/dev/null \
        || { paint "$c_red" "安装 NextTrace 需要 curl、jq 和 sha256sum。" >&2; return 1; }

    asset="nexttrace_linux_${arch}"
    paint "$c_yellow" "从 GitHub Releases 下载并校验 NextTrace (${asset})..."
    json=$(curl -fsSL --max-time 30 -H 'Accept: application/vnd.github+json' \
        'https://api.github.com/repos/nxtrace/NTrace-core/releases/latest') || return 1
    url=$(printf '%s' "$json" | jq -r --arg a "$asset" '.assets[]? | select(.name == $a) | .browser_download_url' | head -n 1)
    digest=$(printf '%s' "$json" | jq -r --arg a "$asset" '.assets[]? | select(.name == $a) | .digest // empty' | head -n 1)
    sum=${digest#sha256:}
    [[ "$url" == https://github.com/* ]] && [[ "$sum" =~ ^[0-9a-fA-F]{64}$ ]] \
        || { paint "$c_red" "拿不到 NextTrace 的下载地址或 SHA-256 校验值。" >&2; return 1; }

    curl -fsSL --max-time 120 -o "$bin" "$url" || return 1
    if [ "$(sha256sum "$bin" | awk '{print $1}')" != "${sum,,}" ]; then
        paint "$c_red" "NextTrace 的 SHA-256 校验不一致，已停止安装。" >&2
        return 1
    fi
    install -m 755 -o root -g root "$bin" /usr/local/bin/nexttrace
}

# Pads to a terminal width. Counts bytes in the C locale, which always exists: a CJK character is 3 bytes and 2 columns.
pad_to() {
    local LC_ALL=C
    local s=$1 wide=${1//[ -~]/} n
    n=$(( $2 - (${#s} - ${#wide}) - ${#wide} * 2 / 3 ))
    [ "$n" -gt 0 ] || n=1
    printf '%s%*s' "$s" "$n" ''
}

# Route|ASNs on the hop|IP blocks|the blocks' origin ASNs in BGP, checked in this order on each hop.
# 163 is matched by its block only: Telecom's US nodes such as 218.30.x are also AS4134, and CN2 GIA passes them.
# 202.97.128.0/17 is Unicom's. 59.43.0.0/16 is not announced in BGP, so it has no origin.
# .github/scripts/check_ip_blocks.py checks and rewrites this list every month: keep one rule per line in this format.
ROUTE_RULES=(
    "CMIN2|58807|223.120.128.0/17|58807"
    "CN2|4809|59.43.0.0/16|"
    "163||202.97.0.0/17|4134"
    "CUG|10099 19174||"
    "9929|9929|218.105.0.0/16|9929"
    "4837|4837|219.158.0.0/16|4837 4808"
    "CMI|58453|223.120.0.0/17|58453"
)

ip_num() {
    local IFS=. a b c d
    read -r a b c d <<<"$1"
    REPLY=$(( (10#$a << 24) | (10#$b << 16) | (10#$c << 8) | 10#$d ))
}

in_block() {
    local ip net bits=${2#*/}
    ip_num "$1"; ip=$REPLY
    ip_num "${2%/*}"; net=$REPLY
    (( ((ip ^ net) >> (32 - bits)) == 0 ))
}

# True if the hop line shows one of the route's ASNs or an IP in one of its blocks.
hop_on() {
    local code=$1 line=$2 rule c asns blocks owners asn block re=' ([0-9]+(\.[0-9]+){3})( |$)'
    for rule in "${ROUTE_RULES[@]}"; do
        IFS='|' read -r c asns blocks owners <<<"$rule"
        [ "$c" = "$code" ] && break
    done
    for asn in $asns; do
        [[ $line =~ AS${asn}([^0-9]|$) ]] && return 0
    done
    [[ $line =~ $re ]] || return 1
    for block in $blocks; do
        in_block "${BASH_REMATCH[1]}" "$block" && return 0
    done
    return 1
}

any_on() {
    local code=$1 line
    shift
    for line; do hop_on "$code" "$line" && return 0; done
    return 1
}

# The route is the first known backbone on the path; later hops, the target's own network included, do not count.
# Two need the hops after them: CN2 that enters 163 is CN2 GT, and Unicom's international network (CUG) leads into 9929 or 4837.
classify_route() {
    local hops i rule code rest
    mapfile -t hops <<<"$1"
    for i in "${!hops[@]}"; do
        for rule in "${ROUTE_RULES[@]}"; do
            code=${rule%%|*}
            hop_on "$code" "${hops[i]}" || continue
            rest=("${hops[@]:i+1}")
            case $code in
                CN2) any_on 163 "${rest[@]}" && code=CN2GT ;;
                CUG) if any_on 9929 "${rest[@]}"; then code=9929
                     elif any_on 4837 "${rest[@]}"; then code=4837; fi ;;
            esac
            echo "$code"
            return
        done
    done
    echo NONE
}

# The carrier is the network of the last hop that shows an ASN; backbones passed on the way do not count.
carrier_of() {
    local last asn=''
    last=$(grep -E 'AS[0-9]+' <<<"$1" | tail -n 1)
    [[ $last =~ AS([0-9]+) ]] && asn=${BASH_REMATCH[1]}
    case $asn in
        4538|23910) echo EDU; return ;;
        4134|4809|4812|23764) echo CT; return ;;
        4837|4808|9929|10099|17621|17816|19174) echo CU; return ;;
        9808|24400|56040|56041|56042|56044|56046|56047|56048|58453|58807) echo CM; return ;;
    esac
    case ${last,,} in
        *cernet*|*教育网*) echo EDU ;;
        *telecom*|*chinanet*|*电信*) echo CT ;;
        *unicom*|*china169*|*联通*) echo CU ;;
        *"china mobile"*|*chinamobile*|*cmnet*|*移动*) echo CM ;;
        *) echo OTHER ;;
    esac
}

RESULTS=()

trace_one() {
    local name=$1 carrier=$2 target=$3 ip hops code
    if [[ $target =~ ^[0-9.]+$ || $target == *:* ]]; then
        ip=$target
    else
        ip=$(getent ahostsv4 "$target" | awk 'NR==1 {print $1}')
        if [ -z "$ip" ]; then
            paint "$c_red" "跳过 ${name}：${target} 无法解析"
            rule
            return
        fi
    fi
    paint "$c_bold" ">> ${name}  ${ip}"
    nexttrace "$ip" -q 3 -M | tee "$LOG"
    if [ "${PIPESTATUS[0]}" -ne 0 ]; then
        paint "$c_red" "跳过 ${name}：NextTrace 运行出错"
        rule
        return
    fi
    # NextTrace prints a hop's other replying IPs on indented lines under it.
    hops=$(sed 's/\x1b\[[0-9;]*m//g' "$LOG" | grep -E '^([0-9]+ | +[0-9]+(\.[0-9]+){3} )')
    [ "$carrier" = auto ] && carrier=$(carrier_of "$hops")
    code=$(classify_route "$hops")
    printf '%s线路：%s%s  %s\n' "${ROUTE_COLOR[$code]}" "${ROUTE_LABEL[$code]}" "$c_off" "${ROUTE_NOTE[$code]}"
    RESULTS+=("$carrier|$name|$ip|$code")
    rule
}

print_summary() {
    local carrier row c name ip code
    say ""
    paint "$c_bold" "$(pad_to 目标 16)$(pad_to IP 18)线路"
    rule
    for carrier in "${CARRIERS[@]}"; do
        for row in "${RESULTS[@]}"; do
            IFS='|' read -r c name ip code <<<"$row"
            [ "$c" = "$carrier" ] || continue
            say "$(pad_to "$name" 16)$(pad_to "$ip" 18)${ROUTE_COLOR[$code]}${ROUTE_LABEL[$code]}${c_off}"
        done
    done
    rule
    say "${c_green}绿色 精品网${c_off}  ${c_yellow}黄色 CN2 GT${c_off}  ${c_cyan}青色 主流骨干${c_off}  ${c_red}红色 普通骨干${c_off}"
    say "按路径上第一个可识别的骨干网判断，仅供参考，以实际速度为准。"
}

ask_scope() {
    say "测试哪些目标？"
    say "  回车   全部"
    say "  1-4    只测 电信 / 联通 / 移动 / 教育网"
    say "  IP     输入一个 IP 或域名，只测这个地址"
    if { exec 3</dev/tty; } 2>/dev/null; then
        read -r -p "> " scope <&3
        exec 3<&-
    fi
}

parse_scope() {
    filter='' custom=''
    case ${scope,,} in
        ''|0|all) filter=ALL ;;
        1|ct)     filter=CT ;;
        2|cu)     filter=CU ;;
        3|cm)     filter=CM ;;
        4|edu)    filter=EDU ;;
        *) [[ $scope =~ ^[A-Za-z0-9.:][A-Za-z0-9.:-]*$ ]] || die "无法识别的选项或地址：$scope"
           custom=$scope ;;
    esac
}

scope=${1:-}
case $scope in -h|--help|help) usage; exit 0 ;; esac
[ "$#" -le 1 ] || { usage >&2; exit 2; }
parse_scope
[ "$(id -u)" -eq 0 ] || die "需要 root 权限。请运行：sudo bash $0"

WORK=$(mktemp -d) || exit 1
trap 'rm -rf "$WORK"' EXIT
LOG=$WORK/trace.log

if ! command -v nexttrace >/dev/null; then
    install_nexttrace || die "NextTrace 安装失败。"
fi

paint "$c_bold" "route-trace：从这台服务器到中国大陆的回程路由"
if [ "$#" -eq 0 ]; then
    ask_scope
    parse_scope
fi
rule

if [ -n "$custom" ]; then
    trace_one "自定义" auto "$custom"
else
    for t in "${TARGETS[@]}"; do
        IFS='|' read -r city carrier host <<<"$t"
        [ "$filter" = ALL ] || [ "$filter" = "$carrier" ] || continue
        trace_one "$city ${CARRIER_NAME[$carrier]}" "$carrier" "$host"
        sleep 1
    done
fi

[ "${#RESULTS[@]}" -gt 0 ] || die "没有完成任何测试。"
print_summary
