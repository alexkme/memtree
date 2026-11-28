# Releasing memtree

Releases are built and published from a Mac with `macos/scripts/release.sh`. There is no CI: GitHub Actions is not used. The Swift package lives in `macos/`.

The script has two modes.

- **Local mode (default).** Builds, tests, and verifies the release artifacts and writes them to `dist/<version>/`. It does not commit, tag, push, upload, or touch the tap.
- **Publish mode (`--publish`).** Runs the same build, then the public steps. Every public step prints the command and waits for you to type `yes`. `--dry-run` prints them without running anything.

## Version: one source

`macos/Support/Info.plist` is the only place the version lives.

| Key | Meaning |
| --- | --- |
| `CFBundleShortVersionString` | Release version `X.Y.Z`. The git tag is `vX.Y.Z`. |
| `CFBundleVersion` | Integer build number. It goes up by 1 on every release. |

`memtree --version` prints `memtree X.Y.Z (build)`. Inside `Memtree.app` it reads the bundle's `Info.plist`. For a bare executable, the same plist is embedded at link time (`macos/Package.swift`), so the output is the same. The in-app update check and `memtree update-check` compare against `CFBundleShortVersionString`. Nothing else hard-codes the version.

SwiftPM does not track the embedded plist as an input. After editing `macos/Support/Info.plist` by hand, run `make app` from a clean build in `macos/` (`rm -rf .build`) before trusting `memtree --version`. The release script always builds clean, and it fails if the embedded and bundled versions differ.

The script refuses to continue when the tag and the plist disagree. It checks this before creating the tag, again right after, and on request:

```sh
macos/scripts/release.sh --check-tag v0.1.0
```

## Artifacts

All files are written to `dist/<version>/` (ignored by git):

| File | What it is |
| --- | --- |
| `Memtree.app.zip` | `Memtree.app`, arm64 only, ad-hoc signed, not notarized. Made with `ditto`. |
| `memtree-<version>.tar.gz` | Source archive of the released commit. The Homebrew formula builds from `macos/` inside this archive (`cd "macos"`, then `make app`). |
| `SHA256SUMS.txt` | SHA-256 of the two files above. |

There is no separate CLI archive. The CLI is the same binary as the app, and the Homebrew formula links it onto the PATH.

The script builds from a temporary copy of the committed `HEAD`, not from your working tree, so uncommitted work never ends up in a release. It then checks the result:

- the binary is arm64 only and the ad-hoc signature verifies;
- the bundle version and build number match the plist;
- `Contents/Resources/memtree_memtree.bundle` is present (the settings window needs it);
- `memtree --version` is correct from inside the bundle and from a bare copy of the executable;
- the zip unpacks to an app that passes the same checks.

## Prerequisites

- Apple Silicon Mac, macOS 26 or later, Xcode 26 (`swift`, `make`, `ditto`, `codesign`).
- `gh` (GitHub CLI), only for publishing.
- A local clone of the Homebrew tap, only for publishing: `git clone git@github.com:alexkme/homebrew-tap.git <dir>`. The tap holds `Formula/memtree.rb`.
- A commit identity set in this repo (`git config user.name`, `user.email`).
- Push access to the `memtree` repo and the tap from this Mac (SSH key or credential helper).

### GitHub account

`gh release create` must run as the account that owns the repository (`alexkme`). The script never switches or edits your `gh` login. It resolves a token in this order and stops unless `gh api user` answers as that account:

1. `GH_TOKEN` (or `GITHUB_TOKEN`), if set in the environment.
2. `gh auth token --hostname github.com --user alexkme`, which works when `alexkme` is already one of the accounts in `gh auth status`.

If your Mac is logged in as a different account only, either add `alexkme` once (`gh auth login -h github.com -p https -w`, then sign in as `alexkme`; this adds an account without removing the other), or create a fine-grained personal access token for `alexkme` with **Contents: Read and write** on `alexkme/memtree`, and export it for the run:

```sh
export GH_TOKEN=<token>   # do not commit it, do not put it in shell history files
```

The tag push, the `main` push, and the tap push use `git`, not `gh`. They need push rights on those repos for whichever key or credential your clone uses. Override the account and repo with `MEMTREE_GH_USER` and `MEMTREE_GH_REPO` if the project moves.

## Procedure

1. Make sure `main` has everything you want to ship, the tests pass, and the working tree is clean.
2. Build locally first. Nothing public happens:

   ```sh
   macos/scripts/release.sh --version 0.2.0
   # or, from macos/: make release RELEASE_VERSION=0.2.0
   ```

   For the first release, leave out `--version`; the plist already says `0.1.0`.

3. Check `dist/0.2.0/`. Optionally unzip `Memtree.app.zip` and run it.
4. Preview the public steps:

   ```sh
   macos/scripts/release.sh --version 0.2.0 --dry-run --tap-dir ~/path/to/homebrew-tap
   ```

5. Publish. Each step asks for `yes`:

   ```sh
   macos/scripts/release.sh --version 0.2.0 --publish --tap-dir ~/path/to/homebrew-tap
   ```

   The steps, in order:
   1. Commit the `Info.plist` bump as `Release v0.2.0` (local). Skipped when the plist already has the version.
   2. `git push origin main` (never forced).
   3. Create the annotated tag `v0.2.0` and verify it matches the plist.
   4. Push the tag.
   5. `gh release create v0.2.0` with the three artifacts, install notes, and generated notes.
   6. Download the uploaded source archive, compare its checksum with the local one, then set `url` and `sha256` in `Formula/memtree.rb`. The formula's `install` builds inside `macos/` (`cd "macos"`). The tap commit is authored as Alex <alex@alexk.me>, then pushed.

6. Verify the install:

   ```sh
   brew update
   brew install alexkme/tap/memtree
   brew test alexkme/tap/memtree
   memtree --version
   ```

If a step fails after an earlier one ran, fix the cause and finish by hand. Do not delete or move a published tag; ship a new patch version instead.

## What users see

- Homebrew: `brew install alexkme/tap/memtree`. Homebrew 6 and later asks for trust on third-party taps. Installing by the full name trusts only that formula. The formula builds from source, so there is no quarantine flag and no Gatekeeper prompt.
- Direct download: `Memtree.app.zip` is not notarized. After unzipping, run `xattr -dr com.apple.quarantine Memtree.app`, or right-click the app and choose Open, then allow it in System Settings, Privacy & Security.
- Updates: the app and `memtree update-check` only compare versions against the latest GitHub release. Nothing is downloaded or replaced. Homebrew installs are told to run `brew upgrade alexkme/tap/memtree`.

## Notes

- The `main` and tag pushes are plain pushes. Never force-push or rewrite history after a release.
- `dist/` is ignored by git. It is safe to delete.
- Moving to a Developer ID signature and notarization later changes only the `app` target and this document. Homebrew casks require a notarized app, so a cask becomes possible then.
