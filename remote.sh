#!/bin/bash
# remote.sh -- the watchman: builds, tests and drives the simulator on the Mac
# for an agent that edits this checkout from a Linux container with no Xcode.
#
#   On the Mac, from the checkout:   ./remote.sh serve
#   In the container:                ./remote.sh [@18|@26|@27] <verb> [args...]
#
# The two sides share this directory (the container mounts the checkout) and
# talk through .remote/ (git-ignored): the client writes a job, one argument a
# line, to .remote/queue/<id>.job; the watchman runs it and leaves
# .remote/out/<id>.log, .remote/out/<id>.status (the exit code) and, for
# `shot`, .remote/out/<id>.png. Jobs run one at a time, oldest first, each
# under a time limit. The watchman touches .remote/alive every second; a
# client that finds it stale says so instead of waiting.
#
# Only the verbs below run, with their arguments checked; nothing from a job
# reaches a shell as code. The builds do run this checkout's own Makefile,
# project and build scripts, which the agent edits: serving means trusting
# what is checked out here.
#
# Verbs:
#   ping                       Xcode, macOS, the simulator, the tools found
#   project                    make project (xcodegen)
#   backend                    make backend (hours, once per libtacky pin)
#   build [ios|mac]            make app-ios / app-macos, ad hoc signed so they run
#   analyze [ios|mac]          a clean build, then swiftlint analyze over its log (unused code and imports)
#   test [Target[/Class[/m]]...]  the unit tests on the simulator (make test), or what the filters name
#   uitest [Class[/m]...]      the UI scenarios (make uitest), slow; filters within AnotherIMUITests
#   e2e [Class[/m]...]         the end-to-end tests on the live server (make e2e); filters within AnotherIME2ETests
#   pkgtest <Package>          swift test --package-path Packages/<Package>
#   run [mac] [launch-args...] build, install and launch on the simulator, or on the Mac
#   launch [launch-args...]    relaunch what is installed
#   stop [mac] | uninstall     terminate the app (simulator or Mac) / remove it from the simulator
#   key <hid-code> [times]     press a key (42 Backspace, 40 Return)
#   profiles                   the installed provisioning profiles (name | platform | app id | expiry)
#   enter                      press Return (HID key 40)
#   faceid match|nomatch       answer the simulator's Face ID prompt
#   shutdown                   shut the chosen simulator down (the next verb boots another)
#   shot [ios|mac]             screenshot of the simulator / the Mac's screen -> <id>.png
#   ui                         the simulator's accessibility tree (axe describe-ui)
#   tap <x> <y> | tap-id <id> | tap-label <label>
#   press <x> <y> [seconds]    long press (context menus), 1 s by default
#   pbcopy <text>              put text on the simulator's pasteboard (AXe types by key, in the keyboard's layout)
#   type <text> | swipe <x1> <y1> <x2> <y2> [seconds] | button <home|lock|siri|side-button>
#   openurl <url>              xmpp:, anotherim: or https: link into the simulator
#   appearance <light|dark>
#   logs [mac] [minutes]       the app's unified log on the simulator or the Mac (default 5)
#   sample [ui] [mac] [seconds]  the app's call stacks (sample(1)), for a hang (default 3);
#                              ui: while AXe reads the accessibility tree
#
# `@<major>` before the verb picks the simulator's iOS (default: the newest
# installed). Every UI change is checked on @18, @26 and @27.
#
# Environment (Mac side): REMOTE_SIM, the simulator's name (default: a booted
# one, else "iPhone 17 Pro", else "iPhone 16 Pro", else the first iPhone); MAKE (default gmake, the
# backend wants GNU make 4.3). Client side: REMOTE_WAIT, seconds to wait for a
# job (default 10800); REMOTE_TAIL, log lines to print (default 200).
#
# The UI verbs need AXe (brew install cameroncooke/axe/axe). CHECK ON THE MAC:
# its flags as written here (tap -x/-y, --id, --label, swipe --start-x...,
# button, describe-ui, all with --udid).

set -u

ROOT=$(cd "$(dirname "$0")" && pwd)
Q=$ROOT/.remote
BUNDLE_ID=im.narayana.anotherim.ios
APP=$ROOT/build/DerivedData/Build/Products/Debug-iphonesimulator/AnotherIM.app
MAC_APP=$ROOT/build/DerivedData/Build/Products/Debug/AnotherIM.app
# Ad hoc, as the Makefile's TEST_SIGNING: an unsigned app has no keychain
# entitlements on the simulator and the device key fails with -34018.
ADHOC='CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER='

mkdir -p "$Q/queue" "$Q/out"

die() { echo "remote.sh: $*" >&2; exit 2; }

# ---------------------------------------------------------------------------
# Mac side.

make_() { "${MAKE:-$(command -v gmake || echo make)}" "$@"; }

# The UDID of an iPhone simulator on the iOS of SIM_MAJOR (`@18`, `@26`, `@27`
# before the verb), or else on the newest iOS there is: a booted one, else
# REMOTE_SIM by name, else "iPhone 17 Pro", else "iPhone 16 Pro", else the first.
sims() {
    # "<major> <booted 0|1> <udid> <name>" per iPhone on iOS 18 or later.
    xcrun simctl list devices available | awk '
        /^-- iOS / { split($3, v, "."); major = v[1] + 0; next }
        /^-- / { major = 0; next }
        major >= 18 && /iPhone/ && match($0, /\([0-9A-F-]+\)/) && RLENGTH == 38 {
            udid = substr($0, RSTART + 1, 36)
            name = substr($0, 1, RSTART - 2); sub(/^ +/, "", name)
            print major, (index($0, "(Booted)") ? 1 : 0), udid, name
        }'
}

sim() {
    local all major udid name
    if [ -n "${SIM:-}" ]; then echo "$SIM"; return; fi
    all=$(sims)
    major=${SIM_MAJOR:-$(printf '%s\n' "$all" | awk '$1 > m { m = $1 } END { print m + 0 }')}
    all=$(printf '%s\n' "$all" | awk -v m="$major" '$1 == m')
    [ -n "$all" ] || die "no iPhone simulator on iOS $major (xcrun simctl list runtimes)"
    udid=$(printf '%s\n' "$all" | awk '$2 == 1 { print $3; exit }')
    if [ -z "$udid" ]; then
        # The Mac's own per-version simulators ("iPhone 16 iOS18 mySim") first.
        udid=$(printf '%s\n' "$all" | awk '/mySim$/ { print $3; exit }')
        [ -z "$udid" ] && for name in "${REMOTE_SIM:-}" "iPhone 17 Pro" "iPhone 16 Pro"; do
            [ -n "$name" ] || continue
            udid=$(printf '%s\n' "$all" | awk -v n="$name" '{ u = $3; $1 = $2 = $3 = ""; sub(/^ +/, ""); if ($0 == n) { print u; exit } }')
            [ -n "$udid" ] && break
        done
        [ -n "$udid" ] || udid=$(printf '%s\n' "$all" | awk '{ print $3; exit }')
        xcrun simctl boot "$udid" >&2 || true
        xcrun simctl bootstatus "$udid" -b >/dev/null
        open -a Simulator --args -CurrentDeviceUDID "$udid" || true
    fi
    echo "$udid"
}

axe_() {
    command -v axe >/dev/null || die "axe not found: brew install cameroncooke/axe/axe"
    axe "$@" --udid "$(sim)"
}

int() { [[ $1 =~ ^[0-9]+(\.[0-9]+)?$ ]] || die "not a number: $1"; }
launch_args() { local a; for a in "$@"; do [[ $a =~ ^-?[A-Za-z0-9_.=:/,@()-]+$ ]] || die "bad launch argument: $a"; done; }

build_ios() { make_ app-ios BUILD_SIGNING="$ADHOC"; }
build_mac() { make_ app-macos BUILD_SIGNING="$ADHOC"; }

launch() {
    local udid; udid=$(sim)
    launch_args "$@"
    xcrun simctl terminate "$udid" "$BUNDLE_ID" 2>/dev/null || true
    xcrun simctl launch "$udid" "$BUNDLE_ID" "$@"
}

# The time limit of a verb, in seconds.
limit() {
    case $1 in
        backend) echo 10800 ;;
        uitest) echo 7200 ;;
        e2e) echo 3600 ;;
        project|build|analyze|test|pkgtest|run) echo 3600 ;;
        *) echo 300 ;;
    esac
}

dispatch() {
    if [[ ${1:-} =~ ^@([0-9]+)$ ]]; then export SIM_MAJOR=${BASH_REMATCH[1]}; shift; fi
    local verb=${1:-}; shift || true
    # The simulator, once and before anything runs, so a missing one stops the job.
    case $verb:${1:-} in
        ping:*|project:*|backend:*|build:*|analyze:*|pkgtest:*|*:mac) ;;
        *) SIM=$(sim) || exit 2; export SIM ;;
    esac
    case $verb in
        ping)
            sw_vers; xcodebuild -version; make_ --version | head -1
            for t in xcodegen axe swiftlint; do printf '%s: %s\n' "$t" "$(command -v $t || echo missing)"; done
            ls -d /Applications/Xcode*.app
            xcrun simctl list runtimes
            echo "iPhones (iOS major, booted, udid, name):"; sims
            echo "simulator: $(sim)" ;;
        project) make_ project ;;
        backend) make_ backend ;;
        build)
            case ${1:-ios} in
                ios) build_ios ;;
                mac) build_mac ;;
                *) die "build ios|mac" ;;
            esac ;;
        analyze)
            # A build of its own from nothing, so the log has every file's compiler call.
            local log=build/analyze.log
            rm -rf build/Analyze
            case ${1:-ios} in
                ios) make_ app-ios BUILD_SIGNING="$ADHOC" DERIVED=build/Analyze >"$log" 2>&1 ;;
                mac) make_ app-macos BUILD_SIGNING="$ADHOC" DERIVED=build/Analyze >"$log" 2>&1 ;;
                *) die "analyze ios|mac" ;;
            esac || { tail -50 "$log"; exit 1; }
            # SourceKit can hang on a file edited while it reads; a stuck run ends after 20 minutes.
            swiftlint analyze --compiler-log-path "$log" &
            local lint=$!
            ( trap 'kill $! 2>/dev/null' TERM; sleep 1200 & wait; kill "$lint" ) >/dev/null 2>&1 &
            local guard=$!
            wait "$lint"; local status=$?
            kill "$guard" 2>/dev/null
            exit "$status" ;;
        test)
            local f flags=""
            for f in "$@"; do
                [[ $f =~ ^[A-Za-z0-9_]+(/[A-Za-z0-9_]+){0,2}$ ]] || die "bad test filter: $f"
                flags="$flags -only-testing:$f"
            done
            if [ -n "$flags" ]; then
                make_ test TEST_DESTINATION="platform=iOS Simulator,id=$(sim)" ONLY="$flags"
            else
                make_ test TEST_DESTINATION="platform=iOS Simulator,id=$(sim)"
            fi ;;
        uitest)
            local u uflags=""
            for u in "$@"; do
                [[ $u =~ ^[A-Za-z0-9_]+(/[A-Za-z0-9_]+)?$ ]] || die "bad UI test filter: $u"
                uflags="$uflags -only-testing:AnotherIMUITests/$u"
            done
            if [ -n "$uflags" ]; then
                make_ uitest TEST_DESTINATION="platform=iOS Simulator,id=$(sim)" UI_ONLY="$uflags"
            else
                make_ uitest TEST_DESTINATION="platform=iOS Simulator,id=$(sim)"
            fi ;;
        e2e)
            local e eflags=""
            for e in "$@"; do
                [[ $e =~ ^[A-Za-z0-9_]+(/[A-Za-z0-9_]+)?$ ]] || die "bad E2E test filter: $e"
                eflags="$eflags -only-testing:AnotherIME2ETests/$e"
            done
            if [ -n "$eflags" ]; then
                make_ e2e TEST_DESTINATION="platform=iOS Simulator,id=$(sim)" E2E_ONLY="$eflags"
            else
                make_ e2e TEST_DESTINATION="platform=iOS Simulator,id=$(sim)"
            fi ;;
        pkgtest)
            [[ ${1:-} =~ ^[A-Za-z0-9_-]+$ ]] || die "pkgtest <Package>"
            swift test --package-path "Packages/$1" ;;
        run)
            if [ "${1:-}" = mac ]; then
                shift; launch_args "$@"
                build_mac || exit
                pkill -x AnotherIM 2>/dev/null; sleep 1
                open -n "$MAC_APP" --args "$@"
                exit
            fi
            launch_args "$@"
            build_ios || exit
            xcrun simctl install "$(sim)" "$APP" || exit
            launch "$@" ;;
        launch) launch "$@" ;;
        stop)
            if [ "${1:-}" = mac ]; then pkill -x AnotherIM; else xcrun simctl terminate "$(sim)" "$BUNDLE_ID"; fi ;;
        uninstall) xcrun simctl uninstall "$(sim)" "$BUNDLE_ID" ;;
        shutdown) xcrun simctl shutdown "$(sim)" ;;
        shot)
            case ${1:-ios} in
                ios) xcrun simctl io "$(sim)" screenshot "$SHOT" ;;
                mac)
                    pgrep -lx AnotherIM || echo "AnotherIM is not running"
                    # Needs Screen Recording for the terminal the watchman runs in
                    # (System Settings > Privacy & Security).
                    # The app's own window only, even under others: nothing else on the screen.
                    local wid
                    wid=$(swift - "$(pgrep -x AnotherIM | head -1)" 2>&1 <<'SWIFT'
import CoreGraphics
let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
let pid = Int(CommandLine.arguments.last ?? "") ?? -1
let mine = all.filter { $0["kCGWindowOwnerPID"] as? Int == pid && $0["kCGWindowLayer"] as? Int == 0 }
func area(_ window: [String: Any]) -> Double {
    let bounds = window["kCGWindowBounds"] as? [String: Double] ?? [:]
    return (bounds["Height"] ?? 0) > 100 ? (bounds["Width"] ?? 0) * (bounds["Height"] ?? 0) : 0
}
let big = mine.filter { area($0) > 0 }.max { area($0) < area($1) }
if let number = big?["kCGWindowNumber"] as? Int { print(number) } else { print("none", pid, mine.count, all.count) }
SWIFT
)
                    [[ $wid =~ ^[0-9]+$ ]] || die "no AnotherIM window: $wid"
                    screencapture -x -o -l "$wid" "$SHOT" ;;
                *) die "shot ios|mac" ;;
            esac && echo "screenshot: $SHOT" ;;
        ui) axe_ describe-ui ;;
        tap) int "${1:-x}"; int "${2:-x}"; axe_ tap -x "$1" -y "$2" ;;
        press) int "${1:-x}"; int "${2:-x}"; int "${3:-1}"; axe_ touch -x "$1" -y "$2" --down --up --delay "${3:-1}" ;;
        tap-id)
            # The centre of the first element with that identifier: AXe's own
            # --id refuses a toolbar's text buttons, which come as a Group and
            # a Button with the same identifier.
            [ -n "${1:-}" ] || die "tap-id <id>"
            local xy
            xy=$(axe_ describe-ui | ID="$1" python3 -c '
import json, os, sys
def walk(n):
    if isinstance(n, dict):
        if n.get("AXUniqueId") == os.environ["ID"] and n.get("frame"):
            yield n["frame"]
        n = list(n.values())
    if isinstance(n, list):
        for v in n:
            yield from walk(v)
for f in walk(json.load(sys.stdin)):
    print(f["x"] + f["width"] / 2, f["y"] + f["height"] / 2)
    break
') || exit
            [ -n "$xy" ] || die "no element with identifier $1 on screen"
            echo "tap-id $1 at $xy"
            axe_ tap -x "${xy% *}" -y "${xy#* }" ;;
        tap-label) [ -n "${1:-}" ] || die "tap-label <label>"; axe_ tap --label "$1" ;;
        type) [ -n "${1:-}" ] || die "type <text>"; axe_ type "$1" ;;
        enter) axe_ key 40 ;;
        pbcopy) [ -n "${1:-}" ] || die "pbcopy <text>"; printf '%s' "$1" | xcrun simctl pbcopy "$(sim)" ;;
        profiles)
            # The provisioning profiles installed here: name, platform, app id, expiry.
            for f in "$HOME"/Library/Developer/Xcode/UserData/Provisioning\ Profiles/* "$HOME"/Library/MobileDevice/Provisioning\ Profiles/* "$HOME"/Downloads/*.provisionprofile "$HOME"/Downloads/*.mobileprovision; do
                [ -f "$f" ] || continue
                security cms -D -i "$f" 2>/dev/null > /tmp/aim-profile.plist || continue
                printf '%s | %s | %s | %s | %s\n' "${f##*/}" \
                    "$(plutil -extract Name raw /tmp/aim-profile.plist 2>/dev/null)" \
                    "$(plutil -extract Platform.0 raw /tmp/aim-profile.plist 2>/dev/null)" \
                    "$(plutil -extract Entitlements.com\\.apple\\.application-identifier raw /tmp/aim-profile.plist 2>/dev/null || plutil -extract Entitlements.application-identifier raw /tmp/aim-profile.plist 2>/dev/null)" \
                    "$(plutil -extract ExpirationDate raw /tmp/aim-profile.plist 2>/dev/null)"
            done ;;
        key) int "${1:-x}"; int "${2:-1}"; for _ in $(seq "${2:-1}"); do axe_ key "$1"; done ;;
        swipe)
            int "${1:-x}"; int "${2:-x}"; int "${3:-x}"; int "${4:-x}"
            if [ -n "${5:-}" ]; then
                [[ $5 =~ ^[0-9]*\.?[0-9]+$ ]] || die "swipe x1 y1 x2 y2 [seconds]"
                axe_ swipe --start-x "$1" --start-y "$2" --end-x "$3" --end-y "$4" --duration "$5"
            else
                axe_ swipe --start-x "$1" --start-y "$2" --end-x "$3" --end-y "$4"
            fi ;;
        button)
            case ${1:-} in home|lock|siri|side-button) axe_ button "$1" ;; *) die "button home|lock|siri|side-button" ;; esac ;;
        openurl)
            [[ ${1:-} =~ ^(xmpp|anotherim|https): ]] || die "openurl takes xmpp:, anotherim: or https:"
            xcrun simctl openurl "$(sim)" "$1" ;;
        faceid)
            # Answers a Face ID prompt on the simulator (Features > Face ID > Matching / Non-matching Face).
            case ${1:-} in match|nomatch) xcrun simctl spawn "$(sim)" notifyutil -p "com.apple.BiometricKit_Sim.pearl.$1" ;; *) die "faceid match|nomatch" ;; esac ;;
        appearance)
            case ${1:-} in light|dark) xcrun simctl ui "$(sim)" appearance "$1" ;; *) die "appearance light|dark" ;; esac ;;
        logs)
            if [ "${1:-}" = mac ]; then
                shift; local mm=${1:-5}; [[ $mm =~ ^[0-9]+$ ]] || die "logs mac [minutes]"
                log show --last "${mm}m" --style compact --info --predicate "subsystem == \"$BUNDLE_ID\""
                exit
            fi
            local m=${1:-5}; [[ $m =~ ^[0-9]+$ ]] || die "logs [minutes]"
            xcrun simctl spawn "$(sim)" log show --last "${m}m" --style compact --info \
                --predicate "subsystem == \"$BUNDLE_ID\"" ;;
        sample)
            # Where a hung main thread spends its time. A simulator app is a Mac
            # process under its device's directory.
            # `sample ui`: while AXe reads the accessibility tree, as a UI test's query does.
            local pid ui=
            if [ "${1:-}" = ui ]; then shift; ui=1; fi
            if [ "${1:-}" = mac ]; then shift; pid=$(pgrep -x AnotherIM | head -1)
            else pid=$(pgrep -f "Devices/$(sim)/.*/AnotherIM.app/AnotherIM( |$)" | head -1); fi
            [ -n "$pid" ] || die "AnotherIM is not running"
            int "${1:-3}"
            [ -n "$ui" ] && { axe_ describe-ui > /dev/null & }
            sample "$pid" "${1:-3}"; wait ;;
        *) die "unknown verb: $verb" ;;
    esac
}

run_job() {
    local job=$1 id args=() line pid rc t=0 max
    id=$(basename "$job" .job)
    mv "$job" "$Q/out/$id.job" || return
    while IFS= read -r line; do args+=("$line"); done < "$Q/out/$id.job"
    max=$("$ROOT/remote.sh" __limit "${args[@]+"${args[@]}"}")
    echo "$(date '+%H:%M:%S') $id: ${args[*]:-}"

    # Its own process group (set -m), so a time-out stops make, xcodebuild and
    # everything under them. The script as it is on disk now runs the job, so
    # an edit to a verb needs no restart of the watchman.
    set -m
    ( cd "$ROOT" && SHOT="$Q/out/$id.png" exec "$ROOT/remote.sh" __job "${args[@]+"${args[@]}"}" ) > "$Q/out/$id.log" 2>&1 &
    pid=$!
    set +m
    while kill -0 "$pid" 2>/dev/null; do
        touch "$Q/alive"
        sleep 1
        t=$((t + 1))
        if [ "$t" -ge "$max" ]; then
            echo "remote.sh: timed out after ${max}s" >> "$Q/out/$id.log"
            kill -TERM -- "-$pid" 2>/dev/null
            sleep 5
            kill -KILL -- "-$pid" 2>/dev/null
            break
        fi
    done
    wait "$pid"; rc=$?
    echo "$rc" > "$Q/out/$id.status"
    echo "$(date '+%H:%M:%S') $id: exit $rc (${t}s)"
}

serve() {
    [ "$(uname -s)" = Darwin ] || die "serve runs on the Mac"
    echo "remote.sh: serving $ROOT (Ctrl-C to stop)"
    local job
    while :; do
        touch "$Q/alive"
        for job in "$Q"/queue/*.job; do
            [ -e "$job" ] && run_job "$job"
        done
        sleep 1
    done
}

# ---------------------------------------------------------------------------
# Container side.

stale() {
    # Seconds since the watchman's last heartbeat (large when it never ran).
    local now then
    now=$(date +%s)
    then=$(stat -c %Y "$Q/alive" 2>/dev/null || stat -f %m "$Q/alive" 2>/dev/null || echo 0)
    echo $((now - then))
}

submit() {
    local a id waited=0 rc
    for a in "$@"; do case $a in *$'\n'*) die "an argument may not hold a newline" ;; esac; done
    [ "$(stale)" -le 15 ] || die "the watchman is not running: on the Mac, ./remote.sh serve"
    id=$(date +%s)-$$
    printf '%s\n' "$@" > "$Q/queue/$id.tmp" && mv "$Q/queue/$id.tmp" "$Q/queue/$id.job"
    while [ ! -e "$Q/out/$id.status" ]; do
        sleep 2
        waited=$((waited + 2))
        if [ "$waited" -ge "${REMOTE_WAIT:-10800}" ]; then
            echo "remote.sh: gave up waiting for $id" >&2; exit 3
        fi
        if [ -e "$Q/queue/$id.job" ] && [ "$(stale)" -gt 15 ]; then
            rm -f "$Q/queue/$id.job"; die "the watchman stopped: on the Mac, ./remote.sh serve"
        fi
    done
    rc=$(cat "$Q/out/$id.status")
    tail -n "${REMOTE_TAIL:-200}" "$Q/out/$id.log"
    echo "--- job $id: exit $rc, log $Q/out/$id.log"
    [ -e "$Q/out/$id.png" ] && echo "--- screenshot $Q/out/$id.png"
    exit "$rc"
}

case ${1:-} in
    serve) serve ;;
    __job) shift; dispatch "$@" ;;
    __limit) shift; [[ ${1:-} =~ ^@ ]] && shift; limit "${1:-}" ;;
    ""|-h|--help) sed -n '2,/^$/s/^# \{0,1\}//p' "$0" ;;
    *) submit "$@" ;;
esac
