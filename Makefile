CONFIGURATION := release
CONTENTS := Tsuri.app/Contents
ICON_PLIST := .build/TsuriIcon.plist

.PHONY: build run

build: Resources/Info.plist Resources/Icons/Tsuri.icon
	swift build $(SWIFT_FLAGS) -c $(CONFIGURATION)
	mkdir -p $(CONTENTS)/MacOS $(CONTENTS)/Resources
	cp "$$(swift build $(SWIFT_FLAGS) -c $(CONFIGURATION) --show-bin-path)/Tsuri" $(CONTENTS)/MacOS/
	cp Resources/Info.plist $(CONTENTS)/
	xcrun actool Resources/Icons/Tsuri.icon --app-icon Tsuri \
		--platform macosx --target-device mac \
		--minimum-deployment-target "$$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)" \
		--compile $(CONTENTS)/Resources --output-partial-info-plist $(ICON_PLIST) \
		--output-format human-readable-text
	/usr/libexec/PlistBuddy -c "Merge $(ICON_PLIST)" $(CONTENTS)/Info.plist
	cp Resources/Icons/MenuBar/TsuriTemplate.imageset/*.png $(CONTENTS)/Resources/
	codesign --force --sign - Tsuri.app
	codesign --verify --strict Tsuri.app

run: build
	open Tsuri.app
