.PHONY: build test build-release run sign app install version release

# Extra flags for `swift build -c release`. Homebrew passes --disable-sandbox.
SWIFT_BUILD_FLAGS ?=

build:
	swift build

test:
	swift test

build-release:
	swift build -c release $(SWIFT_BUILD_FLAGS)

sign: build-release
	codesign -s - --force --identifier app.memtree .build/release/memtree

app: sign
	rm -rf Memtree.app
	mkdir -p Memtree.app/Contents/MacOS Memtree.app/Contents/Resources
	cp .build/release/memtree Memtree.app/Contents/MacOS/memtree
	cp Support/Info.plist Memtree.app/Contents/Info.plist
	cp Support/AppIcon.icns Memtree.app/Contents/Resources/AppIcon.icns
	cp -R .build/release/memtree_memtree.bundle Memtree.app/Contents/Resources/memtree_memtree.bundle
	codesign -s - --force --identifier app.memtree Memtree.app

install: app
	mkdir -p "$(HOME)/.local/bin"
	ln -sfn "$(CURDIR)/Memtree.app/Contents/MacOS/memtree" "$(HOME)/.local/bin/memtree"

run: build
	swift run memtree

# Prints the version from Support/Info.plist, the single source of the version.
version:
	@/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Support/Info.plist

# Local release build: artifacts only, nothing is tagged, pushed, or uploaded.
# Publish with: make release RELEASE_VERSION=0.2.0 RELEASE_FLAGS="--publish --tap-dir <dir>"
# See ../docs/RELEASING.md.
release:
	./scripts/release.sh $(if $(RELEASE_VERSION),--version $(RELEASE_VERSION)) $(RELEASE_FLAGS)
