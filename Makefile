# Yogurt — build helpers.
# Requires Xcode 15.4+ and XcodeGen (brew install xcodegen).

.PHONY: gen open build clean

gen:
	xcodegen generate

open: gen
	open Yogurt.xcodeproj

build: gen
	xcodebuild -project Yogurt.xcodeproj -scheme Yogurt -configuration Debug build

clean:
	rm -rf Yogurt.xcodeproj DerivedData build
