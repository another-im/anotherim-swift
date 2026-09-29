# another-im-swift -- the Swift client over the Tacky backend (the Tacky JSON
# protocol), built from a clone of this repository alone, on a Mac.
#
#   make help      what every target does
#
# The backend is the nested submodule tacky/ (.gitmodules): today's
# another-tacky, pinned by this repository. `make backend` builds its iOS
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
# the backend's make would put in the checkout (the slices' archives, its
# _build/ for SQLCipher and LibreSSL) is moved under build/backend by the
# variables below (review 2026-09-29, M5 and L13).
TACKY_ROOT ?=
TACKY      ?= $(or $(TACKY_ROOT),tacky)
TACKY_ABS  := $(abspath $(TACKY))

XCODEGEN   ?= xcodegen
XCODEBUILD ?= xcodebuild

# ---------------------------------------------------------------------------
# The backend.
#
# Where it builds: build/backend. ios.mk's per-slice trees (LibreSSL,
# libomemo-c, tacky-omemo, the Rust archive's cargo tree) under ios/, the
# interpreter and the merged archive of each slice (the backend Makefile's
# ios-lib, tcl.mk's BASEDIR) under tacky/ios-<sdk>, each slice's
# libtacky-<sdk>.a under dist/, the SQLCipher tarball and amalgamation under
# sqlcipher/, the Tcl, tcllib and LibreSSL source tarballs under deps/ and
# dl/, and the xcframework with its Package.swift under AnotherTacky/ -- the
# directory project.yml names.
BACKEND     ?= build/backend
BACKEND_ABS := $(abspath $(BACKEND))
PACKAGE_DIR := $(BACKEND_ABS)/AnotherTacky
PACKAGE     := $(PACKAGE_DIR)/Package.swift
XCFRAMEWORK := $(PACKAGE_DIR)/AnotherTacky.xcframework

# The slices and the deployment target. project.yml's deploymentTarget is the
# same 18.1; the simulator slice is arm64 only (project.yml's EXCLUDED_ARCHS).
IOS_SDKS ?= iphoneos iphonesimulator
IOS_MIN  ?= 18.1

# What platforms/ios.mk is told, on the command line: its XC_DIR is assigned
# with := and only a command-line value outranks that, and command-line values
# reach every recursive make below it (the backend Makefile's ios-lib and
# tcl.mk's passes) through MAKEFLAGS. Two are left for the sub-makes to expand
# -- the quoted $$(...) -- because each is per slice or per pin: IOS_BUILD,
# the backend Makefile's tree for one slice, and LIBRESSL_TAR, which keeps the
# backend's LibreSSL version. BUILDDIR is not passed: tcl.mk derives a tree
# per slice from BASEDIR, and one BUILDDIR would make the two slices share it.
# IOS_LIB_OUT and SQLCIPHER_BUILD keep the slices' archives and SQLCipher out
# of the checkout; platforms/ios.mk hands both, and its tclsh9.0 (HOST_TCLSH,
# Homebrew's by default), on to ios-lib, and fetches SQLCipher itself with
# shasum, which a stock Mac has.
IOS_MK = $(MAKE) -C $(TACKY_ABS) -f platforms/ios.mk \
    IOS_OUT=$(BACKEND_ABS)/ios \
    IOS_LIB_OUT=$(BACKEND_ABS)/dist \
    SQLCIPHER_BUILD=$(BACKEND_ABS)/sqlcipher \
    XC_DIR=$(PACKAGE_DIR) \
    'IOS_BUILD=$(BACKEND_ABS)/tacky/ios-$$(IOS_SDK)' \
    DEPSDIR=$(BACKEND_ABS)/deps \
    'LIBRESSL_TAR=$(BACKEND_ABS)/dl/libressl-$$(LIBRESSL_VER).tar.gz' \
    IOS_SDKS='$(IOS_SDKS)' IOS_MIN=$(IOS_MIN) \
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
# which runs the device slice; a Mac Catalyst or native macOS build would need
# a slice the backend's platforms/ios.mk does not build. CHECK ON THE MAC:
# `xcodebuild -project AnotherIM.xcodeproj -scheme AnotherIM -showdestinations`
# prints the spelling the installed Xcode takes.
MACOS_DESTINATION ?= platform=macOS,arch=arm64,variant=Designed for iPad
# The device archive.
ARCHIVE_DESTINATION ?= generic/platform=iOS
# The tests: a named simulator (xcodebuild test wants a concrete one).
TEST_DESTINATION  ?= platform=iOS Simulator,name=iPhone 16

# Signing. BUILD_SIGNING for app-ios/app-macos/test, ARCHIVE_SIGNING for the
# archive: e.g. ARCHIVE_SIGNING='DEVELOPMENT_TEAM=XXXXXXXXXX' or
# 'CODE_SIGN_STYLE=Manual PROVISIONING_PROFILE_SPECIFIER=…'. XCODEBUILD_FLAGS
# goes on every xcodebuild line (-allowProvisioningUpdates, -quiet, …).
BUILD_SIGNING    ?= CODE_SIGNING_ALLOWED=NO
ARCHIVE_SIGNING  ?=
XCODEBUILD_FLAGS ?=

XCB = $(XCODEBUILD) -project $(PROJECT) -scheme $(SCHEME) -derivedDataPath $(DERIVED) $(XCODEBUILD_FLAGS)

.PHONY: help all deps tacky-checkout check-make backend xcframework project \
        app app-ios app-macos archive test clean clean-backend distclean

.DEFAULT_GOAL := help

help:
	@grep -hE '^## ' $(MAKEFILE_LIST) | sed 's/^## //'

## all: the backend, the Xcode project and a simulator build of the app
all: app-ios

## deps: the nested backend and its third-party pins, when the clone was not
##   recursive (the one target besides the backend's source tarballs that
##   touches the network). With TACKY= naming another checkout nothing is
##   fetched.
deps: tacky-checkout

tacky-checkout:
	@if [ ! -f $(TACKY)/Makefile ]; then \
	    if [ "$(TACKY)" = tacky ]; then \
	        echo "==> fetching the nested backend (tacky)"; \
	        git submodule update --init --recursive tacky; \
	    else \
	        echo "$(TACKY) is not a backend checkout (no Makefile there)." >&2; exit 1; \
	    fi; \
	elif [ "$(TACKY)" = tacky ] && [ ! -f tacky/tacky-omemo/third_party/libomemo-c/CMakeLists.txt ]; then \
	    echo "==> fetching the backend's libomemo-c"; \
	    git -C tacky submodule update --init tacky-omemo/third_party/libomemo-c; \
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
##   ninja, a Homebrew tclsh9.0 and a Rust with the two iOS targets.
##   Rebuilds every time it is asked (the archive merge is not incremental);
##   `make app` asks only when the package is missing.
backend: check-make tacky-checkout
	+$(IOS_MK) libtacky-ios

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

## app-macos: the app on an Apple-silicon Mac, "Designed for iPad"
##   (MACOS_DESTINATION, BUILD_SIGNING, CONFIG)
app-macos: $(PACKAGE) project
	$(XCB) -configuration $(CONFIG) -destination '$(MACOS_DESTINATION)' $(BUILD_SIGNING) build

## archive: a Release device archive at build/AnotherIM.xcarchive, signed as
##   project.yml says unless ARCHIVE_SIGNING says otherwise (ARCHIVE,
##   ARCHIVE_DESTINATION). The App Store serves the same build to Macs.
archive: $(PACKAGE) project
	$(XCB) -configuration Release -destination '$(ARCHIVE_DESTINATION)' \
	    -archivePath $(ARCHIVE) $(ARCHIVE_SIGNING) archive

## test: AnotherIMTests on a simulator (TEST_DESTINATION), results in
##   build/AnotherIM.xcresult
test: $(PACKAGE) project
	rm -rf $(RESULTS)
	$(XCB) -configuration Debug -destination '$(TEST_DESTINATION)' \
	    -resultBundlePath $(RESULTS) $(BUILD_SIGNING) test

## clean: the generated Xcode project, DerivedData, the archive and results
clean:
	rm -rf $(PROJECT) $(DERIVED) $(ARCHIVE) $(RESULTS)

## clean-backend: build/backend, every tree the backend build made
clean-backend:
	rm -rf $(BACKEND)

## distclean: clean and clean-backend
distclean: clean clean-backend
