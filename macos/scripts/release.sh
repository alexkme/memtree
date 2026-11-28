#!/usr/bin/env bash
# memtree local release script. Procedure and prerequisites: docs/RELEASING.md
# (repo root). The Swift package, Makefile, and this script live in macos/.
#
# Default mode is local: it builds and verifies the release artifacts under
# dist/<version>/ and changes nothing else. Public steps (push, tag, GitHub
# release, tap update) run only with --publish, and each one asks first.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/../.." && pwd)"
PKG_REL="macos"
PLIST_REL="$PKG_REL/Support/Info.plist"
GH_REPO="${MEMTREE_GH_REPO:-alexkme/memtree}"
GH_USER="${MEMTREE_GH_USER:-${GH_REPO%%/*}}"
TAP_DIR="${MEMTREE_TAP_DIR:-}"
TAP_NAME="${GH_REPO%%/*}/tap/memtree"
TAP_FORMULA_REL="Formula/memtree.rb"

VERSION=""
PUBLISH=0
DRY_RUN=0
YES=0
SKIP_TESTS=0
NO_TAP=0
OUT=""
NOTES_FILE=""
KEEP_WORK=0
CHECK_TAG=""

usage() {
  cat <<'USAGE'
Usage: macos/scripts/release.sh [options]

Local mode (default): build, test, verify, and write dist/<version>/. Nothing is
tagged, pushed, uploaded, or changed in the repo or the tap.

Options:
  --version X.Y.Z   Version to release. Default: the version in macos/Support/Info.plist.
                    A higher version bumps CFBundleShortVersionString and
                    CFBundleVersion (build number + 1) in macos/Support/Info.plist.
  --publish         Also run the public steps, each after you type "yes":
                      1 commit the plist bump (local)   2 push main
                      3 tag vX.Y.Z and push it          4 gh release create
                      5 update the tap formula url/sha256, commit, push
  --dry-run         Show the public steps without running them (implies --publish).
  --yes             Skip the per-step prompts. Only with --publish.
  --tap-dir DIR     Local clone of the Homebrew tap (or set MEMTREE_TAP_DIR).
                    Required with --publish unless --no-tap.
  --no-tap          Publish without touching the tap.
  --notes FILE      Extra release notes, added above the generated notes.
  --out DIR         Output directory. Default: dist/<version>.
  --skip-tests      Skip swift test (not for real releases).
  --keep-work       Keep the temporary build directory.
  --check-tag TAG   Only check that TAG's macos/Support/Info.plist version equals TAG, then exit.
  -h, --help        This help.

Environment:
  MEMTREE_GH_USER   GitHub account that owns the repo. Default: owner of MEMTREE_GH_REPO.
  MEMTREE_GH_REPO   owner/name. Default: alexkme/memtree.
  MEMTREE_TAP_DIR   Same as --tap-dir.
  GH_TOKEN          Token for that account. If unset, the script runs
                    `gh auth token --user <account>`. It never switches or edits
                    the gh login. It stops unless gh answers as MEMTREE_GH_USER.
USAGE
}

die() { echo "error: $*" >&2; exit 1; }
info() { echo "==> $*"; }

plist_get() { /usr/libexec/PlistBuddy -c "Print :$2" "$1"; }
# Edits the <string> after <key>KEY</key> in place. PlistBuddy would reorder keys and
# make the release commit noisy, so only the value changes here.
plist_set() { # file key value
  PLIST_KEY="$2" PLIST_VALUE="$3" /usr/bin/perl -0pi -e \
    's|(<key>\Q$ENV{PLIST_KEY}\E</key>\s*<string>)[^<]*(</string>)|$1$ENV{PLIST_VALUE}$2|' "$1"
}

version_gt() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)" = "$1" ]
}

while [ $# -gt 0 ]; do
  case "$1" in
    --version) [ $# -ge 2 ] || die "--version needs a value"; VERSION="${2#v}"; shift 2 ;;
    --publish) PUBLISH=1; shift ;;
    --dry-run) PUBLISH=1; DRY_RUN=1; shift ;;
    --yes) YES=1; shift ;;
    --tap-dir) [ $# -ge 2 ] || die "--tap-dir needs a value"; TAP_DIR="$2"; shift 2 ;;
    --no-tap) NO_TAP=1; shift ;;
    --notes) [ $# -ge 2 ] || die "--notes needs a value"; NOTES_FILE="$2"; shift 2 ;;
    --out) [ $# -ge 2 ] || die "--out needs a value"; OUT="$2"; shift 2 ;;
    --skip-tests) SKIP_TESTS=1; shift ;;
    --keep-work) KEEP_WORK=1; shift ;;
    --check-tag) [ $# -ge 2 ] || die "--check-tag needs a value"; CHECK_TAG="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; die "unknown option: $1" ;;
  esac
done

if [ "$YES" = 1 ] && [ "$PUBLISH" != 1 ]; then die "--yes only makes sense with --publish"; fi

# Abort unless the plist version inside TREEISH equals the version in TAG (vX.Y.Z).
assert_plist_matches_tag() { # tag treeish
  local tag="$1" treeish="$2" tmp found
  tmp="$(mktemp)"
  git -C "$REPO" show "$treeish:$PLIST_REL" > "$tmp" || { rm -f "$tmp"; die "cannot read $PLIST_REL at $treeish"; }
  found="$(plist_get "$tmp" CFBundleShortVersionString)" || { rm -f "$tmp"; die "cannot read version at $treeish"; }
  rm -f "$tmp"
  [ "v$found" = "$tag" ] || die "tag $tag does not match $PLIST_REL ($found) at $treeish. Stopping."
}

if [ -n "$CHECK_TAG" ]; then
  git -C "$REPO" rev-parse -q --verify "refs/tags/$CHECK_TAG" >/dev/null || die "no such tag: $CHECK_TAG"
  assert_plist_matches_tag "$CHECK_TAG" "$CHECK_TAG^{commit}"
  info "$CHECK_TAG matches $PLIST_REL"
  exit 0
fi

# ---------- preflight (read-only) ----------
[ "$(uname -s)" = Darwin ] || die "release builds run on macOS"
[ "$(uname -m)" = arm64 ] || die "release builds are arm64; run this on an Apple Silicon Mac"
for tool in swift git ditto shasum tar gzip lipo codesign make /usr/libexec/PlistBuddy; do
  command -v "$tool" >/dev/null 2>&1 || [ -x "$tool" ] || die "missing tool: $tool"
done

HEAD_PLIST="$(mktemp)"
git -C "$REPO" show "HEAD:$PLIST_REL" > "$HEAD_PLIST"
CUR_VERSION="$(plist_get "$HEAD_PLIST" CFBundleShortVersionString)"
CUR_BUILD="$(plist_get "$HEAD_PLIST" CFBundleVersion)"
rm -f "$HEAD_PLIST"
[ -n "$VERSION" ] || VERSION="$CUR_VERSION"
echo "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || die "version must look like 1.2.3 (got: $VERSION)"
echo "$CUR_BUILD" | grep -Eq '^[0-9]+$' || die "CFBundleVersion must be an integer (got: $CUR_BUILD)"
TAG="v$VERSION"

BUMP=0
BUILD="$CUR_BUILD"
if [ "$VERSION" != "$CUR_VERSION" ]; then
  version_gt "$VERSION" "$CUR_VERSION" || die "version $VERSION is not newer than the committed $CUR_VERSION"
  BUMP=1
  BUILD=$((CUR_BUILD + 1))
fi

info "memtree $VERSION (build $BUILD), tag $TAG"
if [ "$BUMP" = 1 ]; then
  info "plist bump: $CUR_VERSION ($CUR_BUILD) -> $VERSION ($BUILD)"
else
  info "plist already at $VERSION; no bump commit"
fi

if [ "$(git -C "$REPO" status --porcelain | wc -l | tr -d ' ')" != 0 ]; then
  echo "note: the working tree has uncommitted changes. The release is built from the committed HEAD only; they are ignored." >&2
  [ "$PUBLISH" != 1 ] || [ "$DRY_RUN" = 1 ] || die "publishing needs a clean working tree"
fi

if [ "$PUBLISH" = 1 ]; then
  info "checking publish prerequisites (read-only)"
  git -C "$REPO" fetch --tags --quiet origin || die "git fetch origin failed"
  [ "$(git -C "$REPO" rev-parse --abbrev-ref HEAD)" = main ] || die "publish from the main branch"
  [ "$(git -C "$REPO" rev-list --count HEAD..origin/main)" = 0 ] || die "main is behind origin/main; pull first"
  git -C "$REPO" rev-parse -q --verify "refs/tags/$TAG" >/dev/null && die "tag $TAG already exists locally"
  [ -z "$(git -C "$REPO" ls-remote --tags origin "refs/tags/$TAG")" ] || die "tag $TAG already exists on origin"
  [ -n "$(git -C "$REPO" config user.email)" ] && [ -n "$(git -C "$REPO" config user.name)" ] || die "set user.name and user.email in this repo first"
  if [ "$NO_TAP" != 1 ]; then
    [ -n "$TAP_DIR" ] || die "pass --tap-dir DIR (or MEMTREE_TAP_DIR), or --no-tap"
    [ -d "$TAP_DIR/.git" ] || die "$TAP_DIR is not a git clone"
    [ -f "$TAP_DIR/$TAP_FORMULA_REL" ] || die "$TAP_DIR/$TAP_FORMULA_REL not found"
    [ -z "$(git -C "$TAP_DIR" status --porcelain)" ] || die "tap clone has uncommitted changes"
    [ "$(grep -c '^  url "' "$TAP_DIR/$TAP_FORMULA_REL")" = 1 ] && [ "$(grep -c '^  sha256 "' "$TAP_DIR/$TAP_FORMULA_REL")" = 1 ] \
      || die "formula needs exactly one top-level url and sha256 line"
  fi
  command -v gh >/dev/null 2>&1 || die "gh is not installed"
  if [ -z "${GH_TOKEN:-}" ]; then
    if [ -n "${GITHUB_TOKEN:-}" ]; then
      export GH_TOKEN="$GITHUB_TOKEN"
    else
      TOKEN="$(gh auth token --hostname github.com --user "$GH_USER" 2>/dev/null || true)"
      [ -z "$TOKEN" ] || export GH_TOKEN="$TOKEN"
      unset TOKEN
    fi
  fi
  LOGIN="$(gh api user --jq .login 2>/dev/null || true)"
  if [ "$LOGIN" != "$GH_USER" ]; then
    MSG="gh is not acting as $GH_USER (it answered '${LOGIN:-nothing}'). Export GH_TOKEN for $GH_USER, or add that account with gh auth login on this Mac. The script never switches the gh login."
    if [ "$DRY_RUN" = 1 ]; then echo "warning: $MSG" >&2; else die "$MSG"; fi
  else
    info "gh is acting as $GH_USER"
  fi
fi

# ---------- build in a temporary copy of HEAD ----------
WORK="$(mktemp -d "${TMPDIR:-/tmp}/memtree-release.XXXXXX")"
cleanup() { if [ "$KEEP_WORK" = 1 ]; then echo "kept $WORK"; else rm -rf "$WORK"; fi; }
trap cleanup EXIT

SRC="$WORK/memtree-$VERSION"
mkdir -p "$SRC"
git -C "$REPO" archive --format=tar HEAD | tar -x -C "$SRC"
if [ "$BUMP" = 1 ]; then
  plist_set "$SRC/$PLIST_REL" CFBundleShortVersionString "$VERSION"
  plist_set "$SRC/$PLIST_REL" CFBundleVersion "$BUILD"
fi
[ "$(plist_get "$SRC/$PLIST_REL" CFBundleShortVersionString)" = "$VERSION" ] || die "plist version did not take"
[ "$(plist_get "$SRC/$PLIST_REL" CFBundleVersion)" = "$BUILD" ] || die "plist build number did not take"

[ -n "$OUT" ] || OUT="$REPO/dist/$VERSION"
mkdir -p "$OUT"
SOURCE_TAR="memtree-$VERSION.tar.gz"
info "source archive"
COPYFILE_DISABLE=1 tar -C "$WORK" -cf - "memtree-$VERSION" | gzip -n -9 > "$OUT/$SOURCE_TAR"

if [ "$SKIP_TESTS" = 1 ]; then
  echo "warning: tests skipped" >&2
else
  info "swift test"
  make -C "$SRC/$PKG_REL" test
fi

info "building Memtree.app (arm64, ad-hoc signed)"
make -C "$SRC/$PKG_REL" app
APP="$SRC/$PKG_REL/Memtree.app"
BIN="$APP/Contents/MacOS/memtree"

verify_app() { # path-to-app label
  local app="$1" label="$2" bin out
  bin="$app/Contents/MacOS/memtree"
  [ "$(lipo -archs "$bin")" = arm64 ] || die "$label: binary is not arm64-only"
  codesign --verify --deep --strict "$app" 2>/dev/null || die "$label: code signature check failed"
  [ "$(plist_get "$app/Contents/Info.plist" CFBundleShortVersionString)" = "$VERSION" ] || die "$label: bundle version mismatch"
  [ "$(plist_get "$app/Contents/Info.plist" CFBundleVersion)" = "$BUILD" ] || die "$label: bundle build number mismatch"
  [ -d "$app/Contents/Resources/memtree_memtree.bundle" ] || die "$label: resource bundle missing from Contents/Resources"
  out="$("$bin" --version)"
  [ "$out" = "memtree $VERSION ($BUILD)" ] || die "$label: '--version' printed '$out'"
  # The bare executable has no bundle around it. It must still report the same version.
  rm -rf "$WORK/probe" && mkdir -p "$WORK/probe" && cp "$bin" "$WORK/probe/memtree"
  out="$("$WORK/probe/memtree" --version)"
  [ "$out" = "memtree $VERSION ($BUILD)" ] || die "$label: embedded plist version is '$out' (stale build?)"
}
info "verifying the built app"
verify_app "$APP" "built app"
if strings "$BIN" | grep -q '/Users/'; then
  echo "warning: the binary contains a /Users/ path string" >&2
fi

info "packaging"
ditto -c -k --keepParent "$APP" "$OUT/Memtree.app.zip"
( cd "$OUT" && shasum -a 256 Memtree.app.zip "$SOURCE_TAR" > SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt )
rm -rf "$WORK/unzipped" && mkdir -p "$WORK/unzipped"
ditto -x -k "$OUT/Memtree.app.zip" "$WORK/unzipped"
verify_app "$WORK/unzipped/Memtree.app" "unzipped app"

echo
info "artifacts in $OUT"
ls -l "$OUT"
echo
cat "$OUT/SHA256SUMS.txt"

if [ "$PUBLISH" != 1 ]; then
  echo
  info "local mode: nothing was committed, tagged, pushed, or uploaded"
  echo "To publish: macos/scripts/release.sh --version $VERSION --publish --tap-dir <tap clone>   (add --dry-run to preview)"
  exit 0
fi

# ---------- public steps ----------
public_step() { # description, then the command
  local desc="$1" answer
  shift
  echo
  echo "PUBLIC STEP: $desc"
  echo "  \$ $*"
  if [ "$DRY_RUN" = 1 ]; then echo "  (dry run: not executed)"; return 0; fi
  if [ "$YES" != 1 ]; then
    [ -t 0 ] || die "this step needs confirmation but stdin is not a terminal. Run it in a terminal, or pass --yes."
    printf "  Type 'yes' to run this step: "
    read -r answer
    [ "$answer" = yes ] || die "stopped before: $desc"
  fi
  "$@"
}

commit_bump() {
  cp "$SRC/$PLIST_REL" "$REPO/$PLIST_REL"
  [ "$(git -C "$REPO" diff --name-only)" = "$PLIST_REL" ] || die "unexpected changes besides $PLIST_REL"
  git -C "$REPO" add "$PLIST_REL"
  git -C "$REPO" commit -q -m "Release $TAG"
  assert_plist_matches_tag "$TAG" HEAD
}

make_tag() {
  assert_plist_matches_tag "$TAG" HEAD
  git -C "$REPO" tag -a "$TAG" -m "memtree $VERSION"
  assert_plist_matches_tag "$TAG" "$TAG^{commit}"
}

write_notes() {
  {
    if [ -n "$NOTES_FILE" ]; then cat "$NOTES_FILE"; echo; fi
    cat <<NOTES
## Install

Homebrew (builds from source):

    brew install $TAP_NAME

Direct download: \`Memtree.app.zip\` (Apple Silicon, macOS 26 or later). The app is
ad-hoc signed and not notarized, so macOS blocks the first launch. After unzipping:

    xattr -dr com.apple.quarantine Memtree.app

Or right-click the app, choose Open, and allow it in System Settings, Privacy & Security
if macOS asks. SHA-256 checksums are in \`SHA256SUMS.txt\`.
NOTES
  } > "$WORK/notes.md"
}

create_release() {
  gh release create "$TAG" \
    "$OUT/Memtree.app.zip" "$OUT/$SOURCE_TAR" "$OUT/SHA256SUMS.txt" \
    --repo "$GH_REPO" --title "memtree $VERSION" --notes-file "$WORK/notes.md" \
    --generate-notes --verify-tag --latest
}

# The source tarball is the whole repo. Homebrew must build inside macos/.
ensure_formula_builds_in_macos() {
  local formula="$1"
  if ! grep -q 'macos/scripts/release.sh' "$formula"; then
    /usr/bin/sed -i '' -e 's|scripts/release.sh|macos/scripts/release.sh|' "$formula"
  fi
  if grep -q 'cd "macos"' "$formula"; then
    return 0
  fi
  /usr/bin/perl -0pi -e '
    my $n = s{(  def install\n(?:    #[^\n]*\n)*)    system "make", "app", "SWIFT_BUILD_FLAGS=--disable-sandbox"\n    prefix\.install "Memtree\.app"\n}
             {${1}    cd "macos" do\n      system "make", "app", "SWIFT_BUILD_FLAGS=--disable-sandbox"\n      prefix.install "Memtree.app"\n    end\n};
    if ($n != 1) { die "formula install block does not match the expected make/app shape\n"; }
  ' "$formula"
}

update_tap() {
  local url sha formula remote
  url="https://github.com/$GH_REPO/releases/download/$TAG/$SOURCE_TAR"
  sha="$(awk -v f="$SOURCE_TAR" '$2 == f { print $1 }' "$OUT/SHA256SUMS.txt")"
  [ -n "$sha" ] || die "no checksum for $SOURCE_TAR"
  remote="$(curl -fsSL "$url" | shasum -a 256 | awk '{ print $1 }')"
  [ "$remote" = "$sha" ] || die "the uploaded $SOURCE_TAR does not match the local checksum"
  git -C "$TAP_DIR" pull --ff-only --quiet
  formula="$TAP_DIR/$TAP_FORMULA_REL"
  /usr/bin/sed -i '' -e "s|^  url \".*\"|  url \"$url\"|" -e "s|^  sha256 \".*\"|  sha256 \"$sha\"|" "$formula"
  ensure_formula_builds_in_macos "$formula"
  grep -q 'cd "macos"' "$formula" || die "formula install does not build inside macos/"
  git -C "$TAP_DIR" diff --stat
  git -C "$TAP_DIR" add "$TAP_FORMULA_REL"
  git -c user.name="Alex" -c user.email="alex@alexk.me" -C "$TAP_DIR" commit -q -m "memtree $VERSION"
}

update_tap_and_push() {
  update_tap
  git -C "$TAP_DIR" push
}

echo
info "public steps for $TAG"
if [ "$BUMP" = 1 ]; then
  if [ "$DRY_RUN" = 1 ]; then
    public_step "commit the plist bump ($CUR_VERSION -> $VERSION, build $BUILD)" git commit -m "Release $TAG" -- "$PLIST_REL"
  else
    public_step "commit the plist bump ($CUR_VERSION -> $VERSION, build $BUILD); local commit" commit_bump
  fi
fi
public_step "push main to origin (no force)" git -C "$REPO" push origin main
public_step "create tag $TAG (must match the plist) and push it" make_tag
public_step "push tag $TAG" git -C "$REPO" push origin "$TAG"
write_notes
public_step "create the GitHub release $TAG on $GH_REPO with Memtree.app.zip, $SOURCE_TAR, SHA256SUMS.txt" create_release
if [ "$NO_TAP" != 1 ]; then
  public_step "update url/sha256 in $TAP_FORMULA_REL of the tap, commit, and push" update_tap_and_push
fi
