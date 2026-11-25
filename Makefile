APP := build/DerivedData/Build/Products/Debug/Usun Browser.app
XCODEGEN := vendor/tools/xcodegen/bin/xcodegen

.PHONY: tools cef project build run test smoke clean

tools:
	scripts/fetch-tools.sh

cef: tools
	scripts/fetch-cef.sh
	scripts/build-cef-wrapper.sh

project: tools
	$(XCODEGEN) generate

build: project
	xcodebuild -project UsunBrowser.xcodeproj -scheme UsunBrowser -configuration Debug \
		-derivedDataPath build/DerivedData -quiet build

run: build
	open "$(APP)"

test:
	cd Packages/UsunCore && swift test

smoke: build
	scripts/smoke.sh

clean:
	rm -rf build UsunBrowser.xcodeproj
