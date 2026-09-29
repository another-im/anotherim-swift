# another-im-swift -- the Swift client over another-tacky (the Tacky JSON protocol).
#
#   make help      what every target does
#
# xcodegen builds the Xcode project from project.yml, and that file names the
# backend's checkout as a plain path: xcodegen has no fallback logic of its
# own. So the path is resolved here, in the order every client uses, and
# written into project.yml by `make project` before xcodegen runs:
#
#   TACKY= (or TACKY_ROOT, the workspace's name for it)
#   else ../another-tacky when one is there   -- the another-im workspace, or
#                                                a clone beside this one
#   else ./another-tacky                      -- the nested submodule of a
#                                                clone alone; `make deps`
#                                                fetches it
#
# The committed project.yml carries the workspace path, so `xcodegen .` on
# its own keeps working there. Everything here but `deps` needs a Mac
# (xcodegen, Xcode); none of it has run on one yet (README.md).

TACKY_ROOT ?=
TACKY      ?= $(or $(TACKY_ROOT),$(if $(wildcard ../another-tacky/Makefile),../another-tacky,another-tacky))
XCODEGEN   ?= xcodegen

# The Swift package project.yml links: another-tacky/dist/ios, the
# xcframework and Package.swift that ios.mk `libtacky-ios` produces on a Mac
# (TACKY-MIGRATION.md, Phase 0).
PACKAGE_DIR := dist/ios

.PHONY: help deps tacky-checkout project clean

help:
	@grep -hE '^## ' $(MAKEFILE_LIST) | sed 's/^## //'

## deps: fetch the backend's checkout when it is the nested one
##   A clone of this repository alone: another-tacky and its own submodules
##   (the crates the FFI package builds from). Not the a/v stack: the iOS
##   archive is built without it (TACKY-MIGRATION.md, Phase 0, step 5).
##   With a checkout at ../another-tacky (or TACKY=) nothing is fetched.
deps: tacky-checkout
	@echo "backend checkout: $(TACKY)"

tacky-checkout:
	@if [ "$(TACKY)" = another-tacky ]; then \
	    git submodule update --init --checkout another-tacky && \
	    git -C another-tacky submodule update --init --recursive; \
	elif [ ! -f $(TACKY)/Makefile ]; then \
	    echo "no tacky checkout at $(TACKY): clone" >&2; \
	    echo "    ssh://git@dev.narayana.im/another-im/another-tacky.git" >&2; \
	    echo "there (--recursive), pass TACKY=<checkout>, or use the nested one:" >&2; \
	    echo "    make deps project TACKY=another-tacky" >&2; \
	    exit 1; \
	fi

## project: write the backend's path into project.yml and run xcodegen
##   The one line it rewrites is the package path marked `# tacky-path`;
##   with the workspace layout it is left as committed.
project: tacky-checkout
	@path='$(TACKY)/$(PACKAGE_DIR)'; \
	sed -i.bak -E "s|^([[:space:]]*path: ).*(# tacky-path.*)$$|\\1$$path   \\2|" project.yml && rm -f project.yml.bak; \
	grep -n 'tacky-path' project.yml
	$(XCODEGEN) .

## clean: remove the generated Xcode project
clean:
	rm -rf AnotherIM.xcodeproj
