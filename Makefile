CONFIG ?= Debug
APP := build/DerivedData/Build/Products/$(CONFIG)/Usun Browser.app
XCODEGEN := vendor/tools/xcodegen/bin/xcodegen
CEF_WRAPPER := vendor/cef/build/libcef_dll_wrapper/libcef_dll_wrapper.a

.PHONY: tools cef project build release dmg publish run test smoke clean

tools:
	scripts/fetch-tools.sh

# Explicit rebuild of the CEF download and wrapper library.
cef: tools
	scripts/fetch-cef.sh
	scripts/build-cef-wrapper.sh

# Built on demand, so a fresh clone only needs `make build`.
$(CEF_WRAPPER): | tools
	scripts/fetch-cef.sh
	scripts/build-cef-wrapper.sh

project: tools
	$(XCODEGEN) generate

# Optional, not committed: signing.local with USUN_SIGN_IDENTITY=<certificate SHA-1 or name>.
# A stable signature lets macOS remember "Always Allow" for the Keychain across rebuilds;
# without it builds are signed ad hoc and the Keychain asks again after every build.
-include signing.local
SIGN_FLAGS := $(if $(USUN_SIGN_IDENTITY),CODE_SIGN_IDENTITY="$(USUN_SIGN_IDENTITY)",)

build: project $(CEF_WRAPPER)
	xcodebuild -project UsunBrowser.xcodeproj -scheme UsunBrowser -configuration $(CONFIG) \
		-destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData -quiet build \
		$(SIGN_FLAGS)

# The optimized build (for daily use and benchmarks).
release:
	$(MAKE) build CONFIG=Release

# The Release build packed into a drag-to-Applications disk image: build/Usun-Browser-<version>.dmg
dmg: release
	USUN_SIGN_IDENTITY="$(USUN_SIGN_IDENTITY)" scripts/make-dmg.sh

# Builds the .dmg on this Mac and creates a draft GitHub Release (steps: scripts/publish-release.sh).
publish:
	scripts/publish-release.sh

# Opens the optimized build: the one to use day to day (Debug's SwiftUI is several times
# slower). `make run CONFIG=Debug` opens the debug build.
RUN_CONFIG := $(if $(filter command line environment,$(origin CONFIG)),$(CONFIG),Release)
run:
	$(MAKE) build CONFIG=$(RUN_CONFIG)
	open "build/DerivedData/Build/Products/$(RUN_CONFIG)/Usun Browser.app"

test:
	cd Packages/UsunCore && swift test

smoke: build
	CONFIG=$(CONFIG) scripts/smoke.sh

clean:
	rm -rf build UsunBrowser.xcodeproj
