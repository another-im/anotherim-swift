#!/usr/bin/env python3
"""Line coverage per target, from llvm-cov exports (`swift test
--enable-code-coverage`, Linux) and xccov reports (`xcrun xccov view --report
--json`, the Mac), merged: a file seen in several reports counts its best one.

    python3 coverage.py <report.json>... [--files N]

Generated code (`TackyWire.swift`), fixtures and tests are left out.
"""
import json, sys
from collections import defaultdict

DIRS = ("/Packages/", "/AnotherIM/", "/AnotherIMShared/", "/AnotherIMNotificationService/")
SKIP = ("Tests/", "Fixtures", "/Generated/")


def files(report):
    if "data" in report:  # llvm-cov export
        for d in report["data"]:
            for f in d["files"]:
                yield f["filename"], f["summary"]["lines"]["covered"], f["summary"]["lines"]["count"]
    else:  # xccov
        for t in report["targets"]:
            for f in t["files"]:
                yield f["path"], f["coveredLines"], f["executableLines"]


def target(rel):
    # Packages/<Package>/Sources/<Target>/... or AnotherIM/<Folder>/...
    p = rel.split("/")
    return f"{p[1]}/{p[3]}" if p[0] == "Packages" else "/".join(p[:2]) if len(p) > 2 else p[0]


def main(args):
    top = int(args[args.index("--files") + 1]) if "--files" in args else 15
    best = {}
    for path in (a for a in args if a.endswith(".json")):
        for name, covered, count in files(json.load(open(path))):
            # The Mac and the container mount the checkout at different paths.
            rel = next((name[name.find(d) + 1:] for d in DIRS if d in name), None)
            if not rel or any(s in rel for s in SKIP) or not count:
                continue
            if rel not in best or covered > best[rel][0]:
                best[rel] = (covered, count)
    totals = defaultdict(lambda: [0, 0])
    for rel, (covered, count) in best.items():
        totals[target(rel)][0] += covered
        totals[target(rel)][1] += count
    width = max((len(k) for k in totals), default=5)
    covered_all = count_all = 0
    for name, (covered, count) in sorted(totals.items()):
        covered_all += covered
        count_all += count
        print(f"{name:{width}}  {covered:6}/{count:<6} {100 * covered / count:5.1f}%")
    print(f"{'TOTAL':{width}}  {covered_all:6}/{count_all:<6} {100 * covered_all / max(count_all, 1):5.1f}%")
    print("\nuncovered lines, most first:")
    for rel, (covered, count) in sorted(best.items(), key=lambda x: x[1][0] - x[1][1])[:top]:
        print(f"{count - covered:6}  {100 * covered / count:5.1f}%  {rel}")


if __name__ == "__main__":
    main(sys.argv[1:])
