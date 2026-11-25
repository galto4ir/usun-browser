APP := build/DerivedData/Build/Products/Debug/Usun Browser.app
XCODEGEN := vendor/tools/xcodegen/bin/xcodegen
CEF_WRAPPER := vendor/cef/build/libcef_dll_wrapper/libcef_dll_wrapper.a

.PHONY: tools cef project build run test smoke clean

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
	xcodebuild -project UsunBrowser.xcodeproj -scheme UsunBrowser -configuration Debug \
		-destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData -quiet build \
		$(SIGN_FLAGS)

run: build
	open "$(APP)"

test:
	cd Packages/UsunCore && swift test

smoke: build
	scripts/smoke.sh

clean:
	rm -rf build UsunBrowser.xcodeproj
