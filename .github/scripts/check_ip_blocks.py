#!/usr/bin/env python3
"""Checks ROUTE_RULES' IP blocks in route-trace.sh against RIPEstat and narrows any that other networks now announce part of.

Writes a Markdown report to argv[1]. Exits 0 when every block matches, 2 when it changed the file or found a problem.
"""
import ipaddress
import json
import os
import re
import sys
import time
import urllib.request
from pathlib import Path

SCRIPT = Path("route-trace.sh")
RULE = re.compile(r'^(\s*)"([^"|]*)\|([^"|]*)\|([^"|]*)\|([^"|]*)"\s*$')


def ripe(endpoint, resource):
    url = f"https://stat.ripe.net/data/{endpoint}/data.json?resource={resource}"
    for attempt in range(3):
        try:
            with urllib.request.urlopen(url, timeout=60) as r:
                return json.load(r)["data"]
        except OSError:
            if attempt == 2:
                raise
            time.sleep(10)


def announcements(block):
    """(prefix, origin ASN) for the block itself and every prefix inside it."""
    pairs = []
    overview = ripe("prefix-overview", block)
    if overview["announced"] and not overview["is_less_specific"]:
        pairs += [(block, str(a["asn"])) for a in overview["asns"]]
    for p in ripe("related-prefixes", block)["prefixes"]:
        if p["relationship"] == "Overlap - More Specific":
            pairs.append((p["prefix"], str(p["origin_asn"])))
    return pairs


def without(block, others):
    keep = [block]
    for other in others:
        rest = []
        for net in keep:
            if other.subnet_of(net):
                rest += net.address_exclude(other)
            elif not net.subnet_of(other):
                rest.append(net)
        keep = rest
    return [str(n) for n in ipaddress.collapse_addresses(keep)]


def as_list(asns):
    return ", ".join(f"AS{a}" for a in sorted(asns, key=int)) or "nobody"


def main(report_path):
    lines = SCRIPT.read_text().splitlines(keepends=True)
    start = lines.index("ROUTE_RULES=(\n")
    narrowed, problems = [], []

    for i in range(start + 1, len(lines)):
        if lines[i].startswith(")"):
            break
        m = RULE.match(lines[i])
        if not m:
            sys.exit(f"route-trace.sh:{i + 1}: not a ROUTE_RULES line: {lines[i].rstrip()}")
        indent, code, asns, blocks, owners = m.groups()
        owner_set = set(owners.split())
        new_blocks = []

        for block in blocks.split():
            pairs = announcements(block)
            seen = {a for _, a in pairs}
            foreign = {a for a in seen if a not in owner_set}
            print(f"{code} {block}: {as_list(seen)} (expected {as_list(owner_set)})")
            keep = [block]

            if not owner_set:
                if seen:
                    problems.append(f"`{block}` ({code}): expected not announced in BGP, now announced by {as_list(seen)}")
            elif not seen:
                problems.append(f"`{block}` ({code}): expected {as_list(owner_set)}, now not announced in BGP")
            elif foreign:
                foreign_nets = [ipaddress.ip_network(p) for p, a in pairs if a in foreign]
                keep = without(ipaddress.ip_network(block), foreign_nets)
                if keep:
                    narrowed.append(f"`{block}` ({code}): part announced by {as_list(foreign)}; now `{' '.join(keep)}`")
                else:
                    keep = [block]
                    problems.append(f"`{block}` ({code}): expected {as_list(owner_set)}, now all announced by {as_list(foreign)}")
            new_blocks += keep

        if new_blocks != blocks.split():
            lines[i] = f'{indent}"{code}|{asns}|{" ".join(new_blocks)}|{owners}"\n'

    if not narrowed and not problems:
        return 0

    SCRIPT.write_text("".join(lines))
    report = ["The monthly check compared the IP blocks in `ROUTE_RULES` (route-trace.sh) with BGP data from RIPEstat.", ""]
    if narrowed:
        report += ["## Narrowed blocks", ""] + [f"- {n}" for n in narrowed] + [
            "",
            "Only the ranges other networks announce were taken out; addresses not announced at all stay in, "
            "since backbone routers often use them. Compare with a real trace before merging.",
            "",
        ]
    if problems:
        report += ["## Needs a manual fix", ""] + [f"- {p}" for p in problems] + [""]
    if os.environ.get("GITHUB_RUN_ID"):
        report.append(f"Run: {os.environ['GITHUB_SERVER_URL']}/{os.environ['GITHUB_REPOSITORY']}/actions/runs/{os.environ['GITHUB_RUN_ID']}")
    Path(report_path).write_text("\n".join(report) + "\n")
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
