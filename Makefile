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

build: project $(CEF_WRAPPER)
	xcodebuild -project UsunBrowser.xcodeproj -scheme UsunBrowser -configuration Debug \
		-destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData -quiet build

run: build
	open "$(APP)"

test:
	cd Packages/UsunCore && swift test

smoke: build
	scripts/smoke.sh && SMOKE_PAGE=popup.html scripts/smoke.sh

clean:
	rm -rf build UsunBrowser.xcodeproj
