# anotherim-swift -- the Swift client over the Tacky backend (the Tacky JSON
# protocol), built from a clone of this repository alone, on a Mac.
#
#   make help      what every target does
#
# The backend is the nested submodule tacky/ (.gitmodules): today's
# libtacky, pinned by this repository. `make backend` builds its iOS
# archive -- one static libtacky per slice (device, simulator) folded into
# AnotherTacky.xcframework, with the Swift package around it -- through the
# backend's own platforms/ios.mk, with every build tree under build/backend.
# project.yml links that package at build/backend/AnotherTacky; xcodegen writes the
# Xcode project from it (`make project`) and xcodebuild builds, archives and
# tests the app (`make app`, `make archive`, `make test`).
#
# Everything but `help` and `deps` needs a Mac with Xcode (README.md, "Building
# from a clean clone"); none of it has run on one yet.

# The backend checkout: the nested one, or another named on the command line
# (TACKY=../another-tacky in the another-im workspace). Only read: every tree
# its make writes is named under build/backend below, the per-slice archives
# its ios-lib leaves included (IOS_LIB_OUT).
TACKY_ROOT ?=
TACKY      ?= $(or $(TACKY_ROOT),tacky)
TACKY_ABS  := $(abspath $(TACKY))

XCODEGEN   ?= xcodegen
XCODEBUILD ?= xcodebuild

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

# The slices and the deployment targets, project.yml's deploymentTarget: iOS
# 18.1, macOS 15.0. The simulator slice is arm64 only (project.yml's
# EXCLUDED_ARCHS), and so is the macOS one (Apple silicon).
IOS_SDKS  ?= iphoneos iphonesimulator
IOS_MIN   ?= 18.1
MACOS_MIN ?= 15.0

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
    $(if $(JOBS),JOBS=$(JOBS))

# ---------------------------------------------------------------------------
# The app. The destinations and the signing are variables: a build for the
# eye is unsigned, an archive signs the way the project says (automatic, the
# DEVELOPMENT_TEAM of project.yml) unless told otherwise.
PROJECT   := AnotherIM.xcodeproj
SCHEME    ?= AnotherIM
# The Mac app, a target of its own (bundle id im.narayana.anotherim.mac).
MACOS_SCHEME ?= AnotherIMMac
CONFIG    ?= Debug
# DerivedData, archives and test results under build/, beside the backend.
DERIVED   ?= build/DerivedData
ARCHIVE   ?= build/AnotherIM.xcarchive
RESULTS   ?= build/AnotherIM.xcresult
COVERAGE  ?= build/coverage.json
# The tests `make test` runs: the unit tests unless a filter says otherwise.
ONLY      ?= -only-testing:AnotherIMTests
UI_ONLY   ?= -only-testing:AnotherIMUITests
E2E_ONLY  ?= -only-testing:AnotherIME2ETests

# iOS: any simulator, so no device or signing is needed.
IOS_DESTINATION   ?= generic/platform=iOS Simulator
# macOS: the native app (project.yml's supportedDestinations) on an
# Apple-silicon Mac, the xcframework's macOS slice being arm64 only.
MACOS_DESTINATION ?= platform=macOS,arch=arm64
# The device archive.
ARCHIVE_DESTINATION ?= generic/platform=iOS
# The tests: a named simulator (xcodebuild test wants a concrete one).
TEST_DESTINATION  ?= platform=iOS Simulator,name=iPhone 16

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
# The Mac signs with the team, automatically: open the project in Xcode once
# so it fetches the profile and registers the Mac.
MACOS_SIGNING    ?= -allowProvisioningUpdates
XCODEBUILD_FLAGS ?=

XCB = $(XCODEBUILD) -project $(PROJECT) -scheme $(SCHEME) -derivedDataPath $(DERIVED) $(XCODEBUILD_FLAGS)

.PHONY: help all deps tacky-checkout check-make backend xcframework project \
        app app-ios app-macos archive test uitest e2e test-packages coverage clean clean-backend distclean

.DEFAULT_GOAL := help

help:
	@grep -hE '^## ' $(MAKEFILE_LIST) | sed 's/^## //'

## all: the backend, the Xcode project and a simulator build of the app
all: app-ios

## deps: the nested backend and its third-party pins, when the clone was not
##   recursive (the one target besides the backend's source tarballs that
##   touches the network). With TACKY= naming another checkout nothing is
##   fetched. The backend's one submodule (tacky-media's libdatachannel) is
##   not read by the iOS archive, so only tacky/ itself is fetched.
deps: tacky-checkout

tacky-checkout:
	@if [ ! -f $(TACKY)/Makefile ]; then \
	    if [ "$(TACKY)" = tacky ]; then \
	        echo "==> fetching the nested backend (tacky)"; \
	        git submodule update --init tacky; \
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

## backend: the backend's archives, as build/backend/AnotherTacky -- the
##   xcframework (device, simulator and macOS slices) and the Swift package
##   project.yml links -- through the backend's platforms/ios.mk libtacky-ios
##   and its native `lib` for macOS (MACOS_MK).
##   Every build tree is under build/backend. Needs a Mac with Xcode, cmake,
##   ninja and a Rust with the two iOS targets; the tclsh9.0 is built here
##   when PATH has none (HOST_TCLSH above).
##   Rebuilds every time it is asked (the archive merge is not incremental);
##   `make app` asks only when the package is missing.
backend: check-make tacky-checkout $(filter $(HOST_TCL_DIR)/%,$(HOST_TCLSH))
	+$(IOS_MK) libtacky-ios
	# The LibreSSL tarball is shared (dl/), so the backend's fetch, which
	# would make LIBRESSL_BUILD, never runs for the macOS tree.
	mkdir -p $(BACKEND_ABS)/macos/libressl
	+$(MACOS_MK) lib
	rm -rf $(XCFRAMEWORK)
	xcodebuild -create-xcframework \
	    $(foreach s,$(IOS_SDKS),-library $(BACKEND_ABS)/lib/libtacky-$(s).a -headers $(BACKEND_ABS)/ios/dist/headers) \
	    -library $(MACOS_LIB) -headers $(BACKEND_ABS)/ios/dist/headers \
	    -output $(XCFRAMEWORK)
	cp -f AnotherTacky.Package.swift $(PACKAGE)

$(HOST_TCL_DIR)/_build/local/bin/tclsh9.0: | tacky-checkout
	+$(MAKE) -C $(TACKY_ABS) BASEDIR=$(HOST_TCL_DIR) DEPSDIR=$(HOST_TCL_DIR)/deps $@

# macOS: the backend's native archive, its tcl.mk `lib` -- what anotherim-js's
# `make libtacky` builds on a Mac for its Tauri shell -- under
# build/backend/macos, at MACOS_MIN. The backend's ios.mk knows only iOS, so
# `backend` folds this archive into the xcframework as a third slice after
# ios.mk has made its two, and puts this repository's AnotherTacky.Package.swift
# (both platforms, macOS's frameworks) in place of the iOS-only one it wrote.
# The desktop archive registers the a/v binding as a shim with nothing linked
# behind it (-DTACKYMEDIA_NO_LINKED); the app runs `-media-backend host` on
# macOS as on iOS. CHECK ON THE MAC: the first run.
MACOS_LIB := $(BACKEND_ABS)/lib/libtacky-macosx.a
MACOS_MK = MACOSX_DEPLOYMENT_TARGET=$(MACOS_MIN) $(MAKE) -C $(TACKY_ABS) \
    BUILDDIR=$(BACKEND_ABS)/macos/tacky DEPSDIR=$(BACKEND_ABS)/macos/deps \
    LIBRESSL_BUILD=$(BACKEND_ABS)/macos/libressl SQLCIPHER_BUILD=$(BACKEND_ABS)/macos/sqlcipher \
    'LIBRESSL_TAR=$(BACKEND_ABS)/dl/libressl-$$(LIBRESSL_VER).tar.gz' \
    TACKY_MEDIA_BUILD=$(BACKEND_ABS)/macos/media TACKY_MEDIA_DL=$(BACKEND_ABS)/dl \
    CARGO_TARGET_DIR=$(BACKEND_ABS)/macos/target CARGO_PROFILE=release \
    LIBOUT=$(MACOS_LIB) \
    $(if $(JOBS),JOBS=$(JOBS))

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

## app-macos: the native macOS app on an Apple-silicon Mac, signed with the
##   team (its keys live in the data-protection keychain, which wants the
##   entitlement an ad hoc build lacks)  (MACOS_DESTINATION, MACOS_SIGNING, CONFIG)
app-macos: $(PACKAGE) project
	$(XCODEBUILD) -project $(PROJECT) -scheme $(MACOS_SCHEME) -derivedDataPath $(DERIVED) $(XCODEBUILD_FLAGS) -configuration $(CONFIG) -destination '$(MACOS_DESTINATION)' $(MACOS_SIGNING) build

## archive: a Release device archive at build/AnotherIM.xcarchive, signed as
##   project.yml says unless ARCHIVE_SIGNING says otherwise (ARCHIVE,
##   ARCHIVE_DESTINATION). The App Store serves the same build to Macs.
archive: $(PACKAGE) project
	$(XCB) -configuration Release -destination '$(ARCHIVE_DESTINATION)' \
	    -archivePath $(ARCHIVE) $(ARCHIVE_SIGNING) archive

## test: AnotherIMTests on a simulator (TEST_DESTINATION), results in
##   build/AnotherIM.xcresult, line coverage in build/coverage.json; ONLY
##   narrows them (`-only-testing:` flags)
test: $(PACKAGE) project
	rm -rf $(RESULTS) $(COVERAGE)
	$(XCB) -configuration Debug -destination '$(TEST_DESTINATION)' \
	    -enableCodeCoverage YES -resultBundlePath $(RESULTS) $(TEST_SIGNING) $(ONLY) test
	xcrun xccov view --report --json $(RESULTS) > $(COVERAGE)
	@# xccov leaves a random few package targets out of a report: keep every
	@# run's, and `make coverage` takes each file's best (clear after big changes).
	mkdir -p build/coverage-runs && cp $(COVERAGE) build/coverage-runs/$$(date +%Y%m%d-%H%M%S)-$(notdir $(COVERAGE))

## uitest: the UI scenarios (AnotherIMUITests, the app on fixtures), slow;
##   results in build/AnotherIMUITests.xcresult, coverage in build/coverage-ui.json
uitest:
	$(MAKE) test ONLY="$(UI_ONLY)" RESULTS=build/AnotherIMUITests.xcresult COVERAGE=build/coverage-ui.json

## e2e: the end-to-end tests (AnotherIME2ETests) against the live server with
##   the two test accounts of AnotherIME2ETests/credentials.json, opt-in;
##   results in build/AnotherIME2ETests.xcresult, coverage in build/coverage-e2e.json
e2e:
	$(MAKE) test ONLY="$(E2E_ONLY)" RESULTS=build/AnotherIME2ETests.xcresult COVERAGE=build/coverage-e2e.json

## test-packages: `swift test` in every package under Packages/ (on Linux,
##   their Core targets alone: the manifests leave the SwiftUI ones out there)
test-packages:
	@set -e; for p in Packages/*/Package.swift; do \
	    d=$${p%/Package.swift}; echo "==> $$d"; swift test --package-path $$d; done

## coverage: the packages' tests with coverage, then the table per target
##   (coverage.py), with the app's from every `make test`/`uitest` kept in build/coverage-runs
coverage:
	@set -e; for p in Packages/*/Package.swift; do \
	    d=$${p%/Package.swift}; echo "==> $$d"; swift test --package-path $$d --enable-code-coverage --quiet; done
	@python3 coverage.py $$(for p in Packages/*/Package.swift; do \
	    swift test --package-path $${p%/Package.swift} --show-codecov-path; done) $$(ls build/coverage-runs/*.json 2>/dev/null)

## clean: the generated Xcode project, DerivedData, the archive and results
clean:
	rm -rf $(PROJECT) $(DERIVED) $(ARCHIVE) $(RESULTS)

## clean-backend: build/backend, every tree the backend's make wrote for this client
clean-backend:
	rm -rf $(BACKEND)

## distclean: clean and clean-backend
distclean: clean clean-backend
