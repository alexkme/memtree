.PHONY: build test release run sign app install

build:
	swift build

test:
	swift test

release:
	swift build -c release

sign: release
	codesign -s - --force --identifier app.memtree .build/release/memtree

app: sign
	rm -rf Memtree.app
	mkdir -p Memtree.app/Contents/MacOS Memtree.app/Contents/Resources
	cp .build/release/memtree Memtree.app/Contents/MacOS/memtree
	cp Support/Info.plist Memtree.app/Contents/Info.plist
	cp Support/AppIcon.icns Memtree.app/Contents/Resources/AppIcon.icns
	codesign -s - --force --identifier app.memtree Memtree.app

install: app
	mkdir -p "$(HOME)/.local/bin"
	ln -sfn "$(CURDIR)/Memtree.app/Contents/MacOS/memtree" "$(HOME)/.local/bin/memtree"

run: build
	swift run memtree
