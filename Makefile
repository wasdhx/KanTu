APP = .build/看图.app
SOURCES = $(filter-out Sources/main.swift,$(wildcard Sources/*.swift Sources/Vendor/SimpView/*.swift))
TESTS = $(wildcard Tests/*.swift)
TARGET = -target $(shell uname -m)-apple-macosx11.0
LOCALIZATIONS = $(wildcard Resources/*.lproj/InfoPlist.strings)
SIMPVIEW_LICENSE = Sources/Vendor/SimpView/LICENSE.txt
ICON = .build/AppIcon.icns
ICONSET = .build/AppIcon.iconset

.PHONY: build test
build: $(SOURCES) Sources/main.swift Info.plist $(LOCALIZATIONS) LICENSE $(SIMPVIEW_LICENSE) $(ICON)
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	swiftc $(TARGET) -O $(SOURCES) Sources/main.swift -o "$(APP)/Contents/MacOS/ImageViewer"
	plutil -convert xml1 -o "$(APP)/Contents/Info.plist" Info.plist
	cp -X LICENSE "$(APP)/Contents/Resources/LICENSE.txt"
	cp -X "$(SIMPVIEW_LICENSE)" "$(APP)/Contents/Resources/SimpView-LICENSE.txt"
	cp -X "$(ICON)" "$(APP)/Contents/Resources/AppIcon.icns"
	plutil -lint $(LOCALIZATIONS)
	cp -RX Resources/*.lproj "$(APP)/Contents/Resources/"
	codesign --force --sign - "$(APP)"
	codesign --verify --strict "$(APP)"

$(ICON): Assets/AppIcon.png Tools/CompressIcon.swift Makefile
	mkdir -p "$(ICONSET)"
	@set -e; for size in 16 32 128 256 512; do \
		retina=$$((size * 2)); \
		sips -z $$size $$size "$<" --out "$(ICONSET)/icon_$${size}x$${size}.png" >/dev/null; \
		sips -z $$retina $$retina "$<" --out "$(ICONSET)/icon_$${size}x$${size}@2x.png" >/dev/null; \
	done
	iconutil -c icns "$(ICONSET)" -o ".build/AppIcon-original.icns"
	swift Tools/CompressIcon.swift ".build/AppIcon-original.icns" "$@"

test: $(SOURCES) $(TESTS)
	mkdir -p .build
	swiftc $(TARGET) $(SOURCES) $(TESTS) -o .build/GestureTests
	.build/GestureTests
