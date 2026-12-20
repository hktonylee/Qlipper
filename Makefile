APP = .build/Qlipper.app

.PHONY: app
app:
	swift build -c release
	mkdir -p $(APP)/Contents/MacOS
	cp Info.plist $(APP)/Contents/
	cp "$$(swift build -c release --show-bin-path)/Qlipper" $(APP)/Contents/MacOS/
	codesign --force --sign - $(APP)
	codesign --verify --strict $(APP)
