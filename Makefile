APP = .build/Qlipper.app

.PHONY: app
app:
	swift build -c release
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp Icons/AppIcon.icns Icons/PaperclipTemplate.svg $(APP)/Contents/Resources/
	cp Info.plist $(APP)/Contents/
	cp "$$(swift build -c release --show-bin-path)/Qlipper" $(APP)/Contents/MacOS/
	codesign --force --sign - $(APP)
	codesign --verify --strict $(APP)
