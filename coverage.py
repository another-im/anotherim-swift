#!/usr/bin/env python3
"""Line coverage per target, from llvm-cov exports (`swift test
--enable-code-coverage`, Linux) and xccov reports (`xcrun xccov view --report
--json`, the Mac), merged: llvm-cov's lines are joined across reports, and a file xccov
covers better counts xccov's numbers.

    python3 coverage.py <report.json>... [--files N]

Generated code (`TackyWire.swift`), fixtures and tests are left out.
"""
import json, sys
from collections import defaultdict

DIRS = ("/Packages/", "/AnotherIM/", "/AnotherIMShared/", "/AnotherIMNotificationService/")
SKIP = ("Tests/", "Fixtures", "/Generated/", "/.build/")


def files(report):
    """(path, {line: hits}) per file; xccov's report has counts only, given as (covered, count)."""
    if "data" in report:  # llvm-cov export: the lines its segments cover
        for d in report["data"]:
            for f in d["files"]:
                hits, segments = {}, f["segments"]
                for i, (line, _col, count, has_count, *rest) in enumerate(segments):
                    if not has_count or (len(rest) > 1 and rest[1]):  # no count, or a gap region
                        continue
                    end = segments[i + 1][0] if i + 1 < len(segments) else line
                    for number in range(line, end + 1):
                        hits[number] = max(hits.get(number, 0), count)
                yield f["filename"], hits
    else:  # xccov
        for t in report["targets"]:
            for f in t["files"]:
                yield f["path"], (f["coveredLines"], f["executableLines"])


def target(rel):
    # Packages/<Package>/Sources/<Target>/... or AnotherIM/<Folder>/...
    p = rel.split("/")
    return f"{p[1]}/{p[3]}" if p[0] == "Packages" else "/".join(p[:2]) if len(p) > 2 else p[0]


def main(args):
    top = int(args[args.index("--files") + 1]) if "--files" in args else 15
    lines, counts = defaultdict(dict), {}
    for path in (a for a in args if a.endswith(".json")):
        for name, data in files(json.load(open(path))):
            # The Mac and the container mount the checkout at different paths.
            rel = next((name[name.find(d) + 1:] for d in DIRS if d in name), None)
            if not rel or any(s in rel for s in SKIP):
                continue
            if isinstance(data, dict):
                for number, hits in data.items():
                    lines[rel][number] = max(lines[rel].get(number, 0), hits)
            elif data[1] and (rel not in counts or data[0] > counts[rel][0]):
                counts[rel] = data
    # Line by line where llvm-cov said; xccov's counts where they say more.
    best = {rel: (sum(1 for h in hits.values() if h), len(hits)) for rel, hits in lines.items() if hits}
    for rel, (covered, count) in counts.items():
        if rel not in best or covered / count > best[rel][0] / best[rel][1]:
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
