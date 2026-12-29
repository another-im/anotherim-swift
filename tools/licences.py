#!/usr/bin/env python3
"""AnotherIM/Resources/Licences/third-party.txt: the licence texts of the
third-party code in the app, for Settings > About > Licenses (`make licences`).
libtacky's part is libtacky's own tools/release/notices.py over the tarballs
and crates the backend was built from; the packages' texts come from their
checkouts; what those lack is kept in tools/licences/. No network.

It stops when what is built is not what is written here: on a move of a package
or of libtacky, look at the new licences, then change the versions below.
"""

import argparse
import glob
import json
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KEPT = os.path.join(ROOT, "tools", "licences")
OUT = os.path.join(ROOT, "AnotherIM", "Resources", "Licences", "third-party.txt")

# Each package Xcode resolved: its version and its licence, in its checkout or in KEPT.
PACKAGES = {
    "SwiftfulRouting": ("5.3.6", "LICENSE"),
    "SwiftfulRecursiveUI": ("1.0.2", os.path.join(KEPT, "SwiftfulRecursiveUI-1.0.2.txt")),
    "swift-collections": ("1.7.8", "LICENSE.txt"),
    "WebRTC": ("140.0.0", "LICENSE.md"),
}
WEBRTC_CHECKSUM = "0d61faf67dd145545bf8a0017bdcdbe7a9a1f3a96cce0d501e526655711d98d2"
RUSTC = "1.98.1 (48a229cea 2026-09-01)"
CRATES = {"core", "crypto", "livekit", "mtproto", "olm", "omemo", "otr"}
SLICES = {"iphoneos": "aarch64-apple-ios", "maccatalyst": "aarch64-apple-ios-macabi"}

NOTICES_INTRO = """The third-party code in these files, and its licences. A number in brackets
is the text of that number below; libtacky's own licence is LICENSE.
"""
INTRO = """The third-party code in the app, and its licences.
A number in brackets is the text of that number below.
"""


def fail(message):
    sys.exit(f"licences.py: {message}")


def expect(what, found, expected):
    if found != expected:
        fail(f"{what} is {found}, tools/licences.py expects {expected}")


def package_parts(source_packages):
    with open(os.path.join(source_packages, "workspace-state.json"), encoding="utf-8") as f:
        state = json.load(f)["object"]
    checkouts, versions = {}, {}
    for d in state["dependencies"]:
        if d["packageRef"]["kind"] == "remoteSourceControl":
            name = d["packageRef"]["name"]
            versions[name] = d["state"]["checkoutState"].get("version")
            checkouts[name] = os.path.join(source_packages, "checkouts", d["subpath"])
    expect("the set of packages", versions, {name: version for name, (version, _) in PACKAGES.items()})
    checksums = [a["source"].get("checksum") for a in state["artifacts"] if a["targetName"] == "WebRTC"]
    expect("WebRTC.xcframework's checksum", checksums, [WEBRTC_CHECKSUM])
    return [f"{name}{' (its Swift package)' if name == 'WebRTC' else ''}|{version}|{os.path.join(checkouts[name], text)}"
            for name, (version, text) in PACKAGES.items()]


def webrtc_parts(scratch):
    version = PACKAGES["WebRTC"][0]
    with open(os.path.join(KEPT, f"webrtc-{version}.txt"), encoding="utf-8") as f:
        sections = re.split(r"^=== (.+?) \| (.+)\n", f.read(), flags=re.M)[1:]
    parts = []
    for i, (name, revision, text) in enumerate(zip(sections[::3], sections[1::3], sections[2::3])):
        path = os.path.join(scratch, f"webrtc-{i}")
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
        inside = "" if name == "WebRTC" else " (in WebRTC)"
        parts.append(f"{name}{inside}|{version if name == 'WebRTC' else revision.split()[-1][:12]}|{path}")
    return parts


def pin(tacky, makefile, name):
    with open(os.path.join(tacky, makefile), encoding="utf-8") as f:
        found = re.search(rf"^{name} *[:?]?= *(\S+)", f.read(), re.M)
    return found[1] if found else fail(f"no {name} in {makefile}")


def backend_parts(tacky, backend):
    tcl, tcllib = pin(tacky, "tcl.mk", "TCL_VER"), pin(tacky, "tcl.mk", "TCLLIB_VER")
    sqlcipher, libressl = pin(tacky, "deps.mk", "SQLCIPHER_VER"), pin(tacky, "deps.mk", "LIBRESSL_VER")
    deps = os.path.join(backend, "tacky", "ios-iphoneos", "deps")
    tcl_tar, tcllib_tar = f"{deps}/tcl{tcl}-src.tar.gz", f"{deps}/tcllib-{tcllib}.tar.gz"
    sqlcipher_tar = f"{backend}/sqlcipher/sqlcipher-{sqlcipher}.tar.gz"
    return [
        f"Tcl|{tcl}|{tcl_tar}:license.terms",
        f"LibTomMath (in Tcl)|{tcl}|{tcl_tar}:libtommath/LICENSE",
        f"Tcllib|{tcllib}|{tcllib_tar}:license.terms",
        f"snit (in Tcllib)|{tcllib}|{tcllib_tar}:modules/snit/license.txt",
        f"SQLCipher|{sqlcipher}|{sqlcipher_tar}:LICENSE.txt",
        f"SQLite (in SQLCipher)|{sqlcipher}|{sqlcipher_tar}:SQLITE_LICENSE.md",
        f"LibreSSL|{libressl}|{backend}/dl/libressl-{libressl}.tar.gz:COPYING",
    ]


def crate_specs(tacky, backend):
    specs = []
    for sdk, target in SLICES.items():
        with open(os.path.join(backend, "lib", f"libtacky-{sdk}.a"), "rb") as f:
            compilers = {m.decode() for m in re.findall(rb"rustc version (\d[^)]*\))", f.read())}
        expect(f"libtacky-{sdk}.a's rustc", compilers, {RUSTC})
        built = glob.glob(os.path.join(backend, "ios", "target", target, "release", "libtacky_*.a"))
        expect(f"the set of {target} crates", {os.path.basename(p)[len("libtacky_"):-len(".a")] for p in built}, CRATES)
        specs += [f"{tacky}/tacky-{c}/Cargo.toml|{target}|{'--features bundled-roots' if c == 'core' else ''}" for c in sorted(CRATES)]
    return specs


def rust_doc():
    version = subprocess.run(["rustc", "--version"], capture_output=True, text=True, check=True).stdout
    expect("rustc on PATH", version.strip().removeprefix("rustc "), RUSTC)
    sysroot = subprocess.run(["rustc", "--print", "sysroot"], capture_output=True, text=True, check=True).stdout
    return os.path.join(sysroot.strip(), "share", "doc", "rust")


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n\n", maxsplit=1)[0])
    p.add_argument("--tacky", required=True)
    p.add_argument("--backend", required=True)
    p.add_argument("--source-packages", required=True)
    a = p.parse_args()
    tacky, backend = os.path.abspath(a.tacky), os.path.abspath(a.backend)

    with tempfile.TemporaryDirectory() as scratch:
        with open(os.path.join(ROOT, "AnotherIM", "Resources", "Emoji", "emoji.json"), encoding="utf-8") as f:
            expect("emoji.json", json.load(f)["version"], "15.1")
        emoji = f"Unicode emoji data and CLDR annotations|15.1, 44|{KEPT}/unicode-cldr-44.txt"
        parts = package_parts(os.path.abspath(a.source_packages)) + webrtc_parts(scratch) + [emoji] + backend_parts(tacky, backend)
        made = os.path.join(scratch, "made.txt")
        command = [sys.executable, "-B", f"{tacky}/tools/release/notices.py", "--out", made,
                   "--title", "another.im: third-party software", "--rust-doc", rust_doc()]
        command += [x for part in parts for x in ("--part", part)]
        command += [x for spec in crate_specs(tacky, backend) for x in ("--crates", spec)]
        if subprocess.run(command, check=False).returncode:
            fail("libtacky's notices.py failed")
        with open(made, encoding="utf-8") as f:
            text = f.read()
    if text.count(NOTICES_INTRO) != 1:
        fail("libtacky's notices.py has another introduction now")
    with open(OUT, "w", encoding="utf-8") as f:
        f.write(text.replace(NOTICES_INTRO, INTRO))
    print(os.path.relpath(OUT, ROOT))


main()
