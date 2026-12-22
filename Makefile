export BUNDLE_PATH ?= .build/gems
BUNDLE = mise exec ruby@4 -- bundle

.PHONY: app
app:
	$(BUNDLE) check || $(BUNDLE) install
	$(BUNDLE) exec fastlane build
