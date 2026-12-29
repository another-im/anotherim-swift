# anotherim-swift -- the Swift client over the Tacky backend (the Tacky JSON
# protocol), built from a clone of this repository alone, on a Mac.
#
#   make help      what every target does
#
# The backend is the nested submodule libtacky/ (.gitmodules): today's
# libtacky, pinned by this repository. `make backend` builds its iOS
# archive -- one static libtacky per slice (device, simulator) folded into
# AnotherTacky.xcframework, with the Swift package around it -- through the
# backend's own platforms/ios.mk, with every build tree under build/backend.
# project.yml links that package at build/backend/AnotherTacky; xcodegen writes the
# Xcode project from it (`make project`) and xcodebuild builds, archives and
# tests the app (`make app`, `make archive`, `make test`).
#
# Everything but `help` and `deps` needs a Mac with Xcode (README.md, "Building
# from a clean clone"). Use GNU make 4.3 or later: `gmake` from Homebrew.

# The backend checkout: the nested one, or another named on the command line
# (TACKY=../another-tacky in the another-im workspace). Only read: every tree
# its make writes is named under build/backend below, the per-slice archives
# its ios-lib leaves included (IOS_LIB_OUT).
TACKY_ROOT ?=
TACKY      ?= $(or $(TACKY_ROOT),libtacky)
TACKY_ABS  := $(abspath $(TACKY))

XCODEGEN   ?= xcodegen
XCODEBUILD ?= xcodebuild

# Homebrew's rustup is keg-only: its cargo and rustc are not on PATH unless
# put there, and the backend's Rust archives need them (with the targets
# aarch64-apple-ios and aarch64-apple-ios-sim, README.md). Prepended when
# present; ~/.cargo/bin (the rustup.rs installer's) too.
RUSTUP_BIN ?= $(firstword $(wildcard /opt/homebrew/opt/rustup/bin /usr/local/opt/rustup/bin))
empty :=
space := $(empty) $(empty)
RUST_PATH := $(strip $(RUSTUP_BIN) $(wildcard $(HOME)/.cargo/bin))
ifneq ($(RUST_PATH),)
export PATH := $(subst $(space),:,$(RUST_PATH)):$(PATH)
endif

# ---------------------------------------------------------------------------
# The backend.
#
# Where it builds: build/backend. ios.mk's per-slice trees (LibreSSL and
# the cargo tree of the Rust archives: tacky-core, tacky-crypto, tacky-omemo) under ios/, the
# interpreter and the merged archive of each slice (the backend Makefile's
# ios-lib, tcl.mk's BASEDIR) under tacky/ios-<sdk>, with that slice's Tcl
# and tcllib sources and tarballs in tacky/ios-<sdk>/deps, each slice's
# libtacky-<sdk>.a under lib/, the SQLCipher tarball and amalgamation under
# sqlcipher/, the LibreSSL tarball under dl/, and the xcframework with its
# Package.swift under AnotherTacky/ -- the directory project.yml names.
# A host tclsh9.0, when the Mac has none on PATH, under host/.
BACKEND     ?= build/backend
BACKEND_ABS := $(abspath $(BACKEND))
PACKAGE_DIR := $(BACKEND_ABS)/AnotherTacky
PACKAGE     := $(PACKAGE_DIR)/Package.swift
XCFRAMEWORK := $(PACKAGE_DIR)/AnotherTacky.xcframework

# The slices and the deployment target. project.yml's deploymentTarget is the
# same 18.1; the simulator slice is arm64 only (project.yml's EXCLUDED_ARCHS).
# maccatalyst is the Mac Catalyst slice app-catalyst and run-catalyst link: the
# iOS ABI on the Mac, which the backend's platforms/ios.mk builds since the
# local patch on its 1.2.7 (tacky's local/catalyst-slice).
IOS_SDKS ?= iphoneos iphonesimulator maccatalyst
IOS_MIN  ?= 18.1

# What platforms/ios.mk is told, on the command line: its XC_DIR is assigned
# with := and only a command-line value outranks that, and command-line values
# reach every recursive make below it (the backend Makefile's ios-lib and
# tcl.mk's passes) through MAKEFLAGS. Three are left for the sub-makes to
# expand -- the quoted $$(...) -- because each is per slice or per pin:
# IOS_BUILD, the backend Makefile's tree for one slice; DEPSDIR, because
# tcl.mk configures and builds Tcl for iOS inside its source tree, so one
# DEPSDIR had the simulator link the device's tclAppInit.o ("building for
# 'iOS-simulator', but linking in object file ... built for 'iOS'"); and
# LIBRESSL_TAR, which keeps the backend's LibreSSL version. BUILDDIR is not
# passed: tcl.mk derives a tree per slice from BASEDIR, and one BUILDDIR
# would make the two slices share it.
# The tclsh that runs on the Mac (it bundles the script image and generates
# the SQLCipher amalgamation) is the backend's own Tcl, 9.0: a tclsh9.0 on
# PATH, or else one built from the backend's pinned Tcl source by its tcl.mk
# under build/backend/host (Homebrew's tcl-tk is 9.1 now, with no 9.0 formula).
HOST_TCL_DIR := $(BACKEND_ABS)/host
HOST_TCLSH   ?= $(or $(shell command -v tclsh9.0),$(HOST_TCL_DIR)/_build/local/bin/tclsh9.0)

IOS_MK = $(MAKE) -C $(TACKY_ABS) -f platforms/ios.mk \
    HOST_TCLSH=$(HOST_TCLSH) \
    IOS_OUT=$(BACKEND_ABS)/ios \
    IOS_LIB_OUT=$(BACKEND_ABS)/lib \
    XC_DIR=$(PACKAGE_DIR) \
    'IOS_BUILD=$(BACKEND_ABS)/tacky/ios-$$(IOS_SDK)' \
    'DEPSDIR=$(BACKEND_ABS)/tacky/ios-$$(IOS_SDK)/deps' SQLCIPHER_BUILD=$(BACKEND_ABS)/sqlcipher \
    'LIBRESSL_TAR=$(BACKEND_ABS)/dl/libressl-$$(LIBRESSL_VER).tar.gz' \
    IOS_SDKS='$(IOS_SDKS)' IOS_MIN=$(IOS_MIN) \
    WITH_OLM=1 WITH_OTR=1 WITH_MTPROTO=1 WITH_LIVEKIT=1 \
    $(if $(JOBS),JOBS=$(JOBS))

# ---------------------------------------------------------------------------
# The app. The destinations and the signing are variables: a build for the
# eye is unsigned, an archive signs the way the project says (automatic, the
# DEVELOPMENT_TEAM of project.yml) unless told otherwise.
PROJECT   := AnotherIM.xcodeproj
SCHEME    ?= AnotherIM
CONFIG    ?= Debug
# DerivedData, archives and test results under build/, beside the backend.
DERIVED   ?= build/DerivedData
ARCHIVE   ?= build/AnotherIM.xcarchive
RESULTS   ?= build/AnotherIM.xcresult

# iOS: any simulator, so no device or signing is needed.
IOS_DESTINATION   ?= generic/platform=iOS Simulator
# macOS: the iPhone/iPad app on an Apple-silicon Mac ("Designed for iPad"),
# which runs the device slice. `xcodebuild -project AnotherIM.xcodeproj
# -scheme AnotherIM -showdestinations` prints the spelling the installed
# Xcode takes.
MACOS_DESTINATION ?= platform=macOS,arch=arm64,variant=Designed for iPad
# Mac Catalyst: the app as a Mac app "Optimized for Mac" (project.yml), over
# the backend's maccatalyst slice.
CATALYST_DESTINATION ?= platform=macOS,arch=arm64,variant=Mac Catalyst
# The device archive.
ARCHIVE_DESTINATION ?= generic/platform=iOS
# The simulator the run, test and ui-test targets use: SIM, a simulator's
# name or UDID (`xcrun simctl list devices`). iOS 27's smallest is the
# iPhone 17e; there is no SE-class simulator on it.
SIM               ?= iPhone 17
SIM_DESTINATION   ?= platform=iOS Simulator,$(if $(shell printf '%s' '$(SIM)' | grep -E '^[0-9A-F-]{36}$$'),id,name)=$(SIM)
# The tests: a concrete simulator (xcodebuild test wants one).
TEST_DESTINATION  ?= $(SIM_DESTINATION)
# The physical iPhone for app-device/run-device: its UDID (`xcrun devicectl
# list devices`); unset, app-device builds for any iOS device.
DEVICE_ID         ?=
DEVICE_DESTINATION ?= $(if $(DEVICE_ID),platform=iOS$(comma)id=$(DEVICE_ID),generic/platform=iOS)

# Signing. BUILD_SIGNING for app-ios/app-macos, TEST_SIGNING for test,
# ARCHIVE_SIGNING for the
# archive: e.g. ARCHIVE_SIGNING='DEVELOPMENT_TEAM=XXXXXXXXXX' or
# 'CODE_SIGN_STYLE=Manual PROVISIONING_PROFILE_SPECIFIER=…'. XCODEBUILD_FLAGS
# goes on every xcodebuild line (-allowProvisioningUpdates, -quiet, …).
BUILD_SIGNING    ?= CODE_SIGNING_ALLOWED=NO
# Ad hoc, which the simulator takes: an unsigned test host has no
# entitlements, and the Keychain answers it errSecMissingEntitlement (-34018),
# so the device key's tests could not run.
TEST_SIGNING     ?= CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=
ARCHIVE_SIGNING  ?=
# Ad hoc for a simulator build that runs (run-sim, ui-test): the unsigned
# app-ios build has no entitlements, so the Keychain refuses it and the app
# stops at its first key ("KeyError error 0").
SIM_SIGNING      ?= CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=NO
# A device build signs automatically with project.yml's DEVELOPMENT_TEAM
# (K78H7BT98L); Xcode makes or updates the profiles (-allowProvisioningUpdates
# in DEVICE_FLAGS), with an account for that team signed in to Xcode.
DEVICE_SIGNING   ?=
DEVICE_FLAGS     ?= -allowProvisioningUpdates -allowProvisioningDeviceRegistration
XCODEBUILD_FLAGS ?=

comma := ,
BUNDLE_ID := im.narayana.anotherim.ios
# Where a build leaves the app (DerivedData's Products).
SIM_APP    = $(DERIVED)/Build/Products/$(CONFIG)-iphonesimulator/AnotherIM.app
DEVICE_APP = $(DERIVED)/Build/Products/$(CONFIG)-iphoneos/AnotherIM.app
CATALYST_APP = $(DERIVED)/Build/Products/$(CONFIG)-maccatalyst/AnotherIM.app

XCB = $(XCODEBUILD) -project $(PROJECT) -scheme $(SCHEME) -derivedDataPath $(DERIVED) $(XCODEBUILD_FLAGS)

.PHONY: help all deps tacky-checkout check-make backend xcframework project \
        app app-ios app-macos run-macos app-catalyst run-catalyst app-sim run-sim app-device run-device archive \
        test ui-test licences clean clean-backend distclean

.DEFAULT_GOAL := help

help:
	@grep -hE '^## ' $(MAKEFILE_LIST) | sed 's/^## //'

## all: the backend, the Xcode project and a simulator build of the app
all: app-ios

## deps: the nested backend and its third-party pins, when the clone was not
##   recursive (the one target besides the backend's source tarballs that
##   touches the network). With TACKY= naming another checkout nothing is
##   fetched. The backend's one submodule (tacky-media's libdatachannel) is
##   not read by the iOS archive, so only libtacky/ itself is fetched.
deps: tacky-checkout

tacky-checkout:
	@if [ ! -f $(TACKY)/Makefile ]; then \
	    if [ "$(TACKY)" = libtacky ]; then \
	        echo "==> fetching the nested backend (libtacky)"; \
	        git submodule update --init libtacky; \
	    else \
	        echo "$(TACKY) is not a backend checkout (no Makefile there)." >&2; exit 1; \
	    fi; \
	fi

# platforms/ios.mk uses grouped targets (&:), GNU make 4.3 and later; macOS's
# /usr/bin/make is 3.81. Homebrew's is `gmake` (brew install make).
check-make:
	@case "$(firstword $(sort 4.3 $(MAKE_VERSION)))" in 4.3) ;; *) \
	    echo "GNU make $(MAKE_VERSION) is too old: the backend's platforms/ios.mk needs 4.3 or later;" >&2; \
	    echo "  brew install make, then run gmake instead of make" >&2; exit 1;; esac

## backend: the backend's iOS archive, as build/backend/AnotherTacky -- the
##   xcframework (a device and a simulator slice) and the Swift package
##   project.yml links -- through the backend's platforms/ios.mk libtacky-ios.
##   Every build tree is under build/backend. Needs a Mac with Xcode, cmake,
##   ninja and a Rust with the two iOS targets; the tclsh9.0 is built here
##   when PATH has none (HOST_TCLSH above).
##   Rebuilds every time it is asked (the archive merge is not incremental);
##   `make app` asks only when the package is missing.
backend: check-make tacky-checkout $(filter $(HOST_TCL_DIR)/%,$(HOST_TCLSH))
	+$(IOS_MK) libtacky-ios

$(HOST_TCL_DIR)/_build/local/bin/tclsh9.0: | tacky-checkout
	+$(MAKE) -C $(TACKY_ABS) BASEDIR=$(HOST_TCL_DIR) DEPSDIR=$(HOST_TCL_DIR)/deps $@

## xcframework: the same as backend
xcframework: backend

$(PACKAGE):
	$(MAKE) backend

## project: AnotherIM.xcodeproj from project.yml (xcodegen)
project:
	$(XCODEGEN) generate --spec project.yml

## app: app-ios and app-macos
app: app-ios app-macos

## app-ios: an unsigned simulator build (IOS_DESTINATION, BUILD_SIGNING, CONFIG)
app-ios: $(PACKAGE) project
	$(XCB) -configuration $(CONFIG) -destination '$(IOS_DESTINATION)' $(BUILD_SIGNING) build

## app-sim: an ad hoc signed build for the simulator SIM (SIM_SIGNING, CONFIG),
##   one that runs: e.g. gmake app-sim SIM=F9467A41-5550-4C1D-A6B2-11B7D7E6EE2C
app-sim: $(PACKAGE) project
	$(XCB) -configuration $(CONFIG) -destination '$(SIM_DESTINATION)' $(SIM_SIGNING) build

## run-sim: app-sim, then boot SIM, install the app and launch it. A Debug
##   simulator build takes a software presence key (AppPresenceKey), so the
##   PIN screen opens without a passcode the simulator cannot give.
run-sim: app-sim
	xcrun simctl boot '$(SIM)' 2>/dev/null || true
	-open -a Simulator 2>/dev/null || open "$$(xcode-select -p)/Applications/Simulator.app"
	xcrun simctl install '$(SIM)' '$(SIM_APP)'
	xcrun simctl launch '$(SIM)' $(BUNDLE_ID)

## app-device: a build for the physical iPhone DEVICE_ID (or any iOS device
##   when unset), signed automatically for project.yml's team with
##   -allowProvisioningUpdates (DEVICE_FLAGS, DEVICE_SIGNING, CONFIG)
app-device: $(PACKAGE) project
	$(XCB) -configuration $(CONFIG) -destination '$(DEVICE_DESTINATION)' \
	    $(DEVICE_FLAGS) $(DEVICE_SIGNING) build

## run-device: app-device, then install on DEVICE_ID and launch it there
##   (xcrun devicectl; the iPhone unlocked, in Developer Mode, trusting the Mac)
run-device: app-device
	@if [ -z "$(DEVICE_ID)" ]; then echo "run-device needs DEVICE_ID=<UDID> (xcrun devicectl list devices)" >&2; exit 1; fi
	xcrun devicectl device install app --device $(DEVICE_ID) '$(DEVICE_APP)'
	xcrun devicectl device process launch --device $(DEVICE_ID) $(BUNDLE_ID)

## app-macos: the app on an Apple-silicon Mac, "Designed for iPad"
##   (MACOS_DESTINATION, BUILD_SIGNING, CONFIG)
app-macos: $(PACKAGE) project
	$(XCB) -configuration $(CONFIG) -destination '$(MACOS_DESTINATION)' $(BUILD_SIGNING) build

## run-macos: build the iPad app for this Mac, signed with the team's
##   profile (this Mac must be in it), and open it. The product is an
##   iphoneos bundle; opened bare it is "incorrect executable format", so it
##   is wrapped as the system wraps a Designed-for-iPad app:
##   build/macos/AnotherIM.app/{Wrapper/AnotherIM.app, WrappedBundle}.
MACOS_APP := build/macos/AnotherIM.app
run-macos:
	-pkill -f $(MAC_APPS)
	$(MAKE) app-macos BUILD_SIGNING= XCODEBUILD_FLAGS='$(DEVICE_FLAGS) $(XCODEBUILD_FLAGS)'
	rm -rf build/macos && mkdir -p $(MACOS_APP)/Wrapper
	ditto $(DERIVED)/Build/Products/$(CONFIG)-iphoneos/AnotherIM.app $(MACOS_APP)/Wrapper/AnotherIM.app
	ln -s Wrapper/AnotherIM.app $(MACOS_APP)/WrappedBundle
	open $(MACOS_APP)

## app-catalyst: the app as a Mac Catalyst app (CATALYST_DESTINATION,
##   BUILD_SIGNING, CONFIG); unsigned by default, so it builds anywhere
app-catalyst: $(PACKAGE) project
	$(XCB) -configuration $(CONFIG) -destination '$(CATALYST_DESTINATION)' $(BUILD_SIGNING) build

## run-catalyst: the Mac Catalyst app built for this Mac, signed with the
##   team's development profile (Xcode makes or updates it: DEVICE_FLAGS),
##   then opened. It has the Designed-for-iPad app's bundle id and team, so
##   macOS gives it that app's container and the profile in it, accounts and
##   history; the backend holds the profile's lock, so a copy of either
##   build already running is quit first (MAC_APPS).
MAC_APPS := 'Wrapper/AnotherIM.app/AnotherIM$$|-maccatalyst/AnotherIM.app/Contents/MacOS/AnotherIM$$'
run-catalyst:
	-pkill -f $(MAC_APPS)
	$(MAKE) app-catalyst BUILD_SIGNING= XCODEBUILD_FLAGS='$(DEVICE_FLAGS) $(XCODEBUILD_FLAGS)'
	open '$(CATALYST_APP)'

## archive: a Release device archive at build/AnotherIM.xcarchive, signed as
##   project.yml says unless ARCHIVE_SIGNING says otherwise (ARCHIVE,
##   ARCHIVE_DESTINATION). The App Store serves the same build to Macs.
archive: $(PACKAGE) project
	$(XCB) -configuration Release -destination '$(ARCHIVE_DESTINATION)' \
	    -archivePath $(ARCHIVE) $(ARCHIVE_SIGNING) archive

## test: AnotherIMTests on a simulator (TEST_DESTINATION, from SIM), results
##   in build/AnotherIM.xcresult
test: $(PACKAGE) project
	rm -rf $(RESULTS)
	$(XCB) -configuration Debug -destination '$(TEST_DESTINATION)' \
	    -resultBundlePath $(RESULTS) -only-testing:AnotherIMTests $(TEST_SIGNING) test

## ui-test: AnotherIMUITests (XCUITest) on SIM, results in
##   build/AnotherIMUI.xcresult. The tests that register a live account on
##   another.im run only with ANOTHERIM_LIVE_REGISTRATION=1 in the
##   environment (the server lets one IP register once per 600 s); xcodebuild
##   hands the runner a TEST_RUNNER_-prefixed variable without the prefix.
##   The app is taken off SIM first: the tests start from a new install, and
##   the unit tests' host leaves a store behind whose key may be gone.
UI_RESULTS ?= build/AnotherIMUI.xcresult
ANOTHERIM_LIVE_REGISTRATION ?=
ui-test: $(PACKAGE) project
	rm -rf $(UI_RESULTS)
	-xcrun simctl uninstall '$(SIM)' $(BUNDLE_ID)
	TEST_RUNNER_ANOTHERIM_LIVE_REGISTRATION='$(ANOTHERIM_LIVE_REGISTRATION)' \
	$(XCB) -configuration Debug -destination '$(SIM_DESTINATION)' \
	    -resultBundlePath $(UI_RESULTS) -only-testing:AnotherIMUITests $(SIM_SIGNING) test

## licences: AnotherIM/Resources/Licences/third-party.txt, the licence texts of
##   the third-party code in the app (tools/licences.py), from the backend as
##   built and the packages as resolved, no network. Commit the result; make it
##   again on every move of libtacky or of a package.
SOURCE_PACKAGES ?= $(DERIVED)/SourcePackages
licences: tacky-checkout
	python3 tools/licences.py --tacky $(TACKY) --backend $(BACKEND) --source-packages $(SOURCE_PACKAGES)

## clean: the generated Xcode project, DerivedData, the archive and results
clean:
	rm -rf $(PROJECT) $(DERIVED) $(ARCHIVE) $(RESULTS) $(UI_RESULTS)

## clean-backend: build/backend, every tree the backend's make wrote for this client
clean-backend:
	rm -rf $(BACKEND)

## distclean: clean and clean-backend
distclean: clean clean-backend
