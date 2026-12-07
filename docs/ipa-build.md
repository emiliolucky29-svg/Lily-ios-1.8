# Building an unsigned .ipa

`scripts/build-ipa.sh` compiles Lily for a physical iPhone, packages the `.app` into an `.ipa`, validates it, publishes it to `artifacts/` with its checksum and metadata, and, with `--upload`, hands the file back from a build Mac that keeps nothing. It needs no Apple ID, certificate, provisioning profile or secret, and it publishes nothing to GitHub.

An unsigned `.ipa` cannot be installed as it is: AltStore, SideStore, Feather or another signer has to sign it with your own certificate first. Everything else is finished in it: an arm64 iPhoneOS build with its resources and no simulator slice.

## One command

```sh
scripts/build-ipa.sh                     # build/Lily.ipa, artifacts/Lily.ipa, artifacts/build-info.json
scripts/build-ipa.sh --upload            # the same, then a temporary link whose bytes are checked
scripts/build-ipa.sh --help              # every option
```

The same script builds releases in CI (`.github/workflows/release.yml` runs it with no arguments), so the release's `.ipa` and a local one cannot drift. It runs under bash and zsh alike, from any directory, and it works from a path with spaces in it.

## What it does

| Stage | Where | What happens |
| --- | --- | --- |
| Toolchain | — | `xcodebuild` on PATH, and an iPhoneOS SDK that really exists (`xcrun --sdk iphoneos --show-sdk-path`). |
| Project | — | The one `.xcworkspace` or `.xcodeproj` in the repository, or the one named; the scheme, which must be named after the project when there are several. |
| Packages | `build/logs/resolve-*.log` | Only when a `project.pbxproj` holds a remote Swift package: resolved from `Package.resolved`, never upgraded. Lily's packages are local, so this is usually skipped. |
| Settings | `build/logs/settings-Release-iphoneos.txt` | `xcodebuild -showBuildSettings` read for the one section whose `PRODUCT_TYPE` is an application: `TARGET_BUILD_DIR`, `FULL_PRODUCT_NAME`, `EXECUTABLE_NAME`, `PRODUCT_BUNDLE_IDENTIFIER`, versions. |
| Build | `build/logs/build-Release-iphoneos-*.log` | Release, `-sdk iphoneos`, `generic/platform=iOS`, `ARCHS=arm64`, `ONLY_ACTIVE_ARCH=NO`, signing off, `DEPLOYMENT_POSTPROCESSING=YES` to strip the symbol table that would name this Mac's source tree. |
| Product | — | The `.app` must be newer than the build's start marker, its `Info.plist` must name the same bundle identifier and executable as the settings, and `CFBundleSupportedPlatforms` must be `iPhoneOS` — a simulator product stops here. |
| Package | `build/tmp/build.<pid>/` | `ditto` copies the bundle into `Payload/`, keeping permissions and symlinks, and zips it with `--norsrc`; nothing else goes in. |
| Validate | `scripts/validate-ipa.sh` | The full report below. A failure publishes nothing and keeps the last good `.ipa` where it was. |
| Publish | `build/`, `artifacts/` | Written to a sibling temporary file and renamed, so a reader never sees half an `.ipa`, and only a file that compiled and validated replaces the last one. |

## What is published

```
build/Lily.ipa                      the .ipa as built
build/Lily.ipa.sha256
artifacts/Lily.ipa                  the same file, kept where the next step looks for it
artifacts/Lily.ipa.sha256
artifacts/Lily-1.0.4-1-unsigned.ipa the same file under its version, for a store or an archive
artifacts/Lily-1.0.4-1-unsigned.ipa.sha256
artifacts/build-info.json
```

`build/` holds everything derived: `DerivedData/`, `logs/`, and `tmp/` for staging. Both `build/` and `artifacts/` are in `.gitignore`: a 10 MB binary belongs on the machine that built it, not in a commit.

`build-info.json` records what the build was, all read from the build itself:

```json
{
  "appName": "Lily",
  "bundleIdentifier": "local.lily.ios",
  "version": "1.0.4",
  "buildNumber": "1",
  "configuration": "Release",
  "platform": "iPhoneOS",
  "architectures": ["arm64"],
  "minimumOSVersion": "26.0",
  "sdkVersion": "27.2",
  "xcodeVersion": "Xcode 27.2",
  "swiftVersion": "Apple Swift version 6.4.2 ...",
  "scheme": "Lily",
  "signingStatus": "unsigned",
  "gitCommit": "…",
  "gitDirty": true,
  "sourceFingerprint": "…",
  "buildDateUTC": "2026-…Z",
  "ipaFilename": "Lily.ipa",
  "sizeBytes": 9812345,
  "sha256": "…",
  "validationStatus": "passed",
  "validationPassed": true,
  "transferStatus": "verified",
  "transferVerified": true
}
```

`gitDirty` says whether the working tree differed from the commit. On a build Mac the project arrives without `.git`, so `build-ipa.sh --git-commit <sha> --git-dirty true` supplies it. `sourceFingerprint` is one SHA-256 over every source file that could change the app — derived data, artifacts and `Config/Secrets.xcconfig` left out — so two `.ipa`s can be told apart even when neither points at a commit.

## Validating

```sh
bash scripts/validate-ipa.sh artifacts/Lily.ipa
bash scripts/validate-ipa.sh artifacts/Lily.ipa --expected-bundle-id local.lily.ios --expected-version 1.0.4
```

It proves, with real tools rather than by trusting the build:

- the file is a zip (`PK`), `unzip -t` passes, no absolute paths, no `..` entries, no duplicate paths, and it isn't an HTML page saved with an `.ipa` name;
- `Payload/` is the only top-level entry, it holds exactly one `.app`, and nothing sits outside it;
- the processed `Info.plist` lints and names `CFBundlePackageType` `APPL`, `CFBundleSupportedPlatforms` `iPhoneOS`, `DTPlatformName` `iphoneos`, a bundle identifier, a version, a build number and a minimum iOS;
- every Mach-O in it — the app, its frameworks, its dylibs, its extensions — holds `arm64` with no Intel slice, and `xcrun vtool -show-build` reports platform `IOS` rather than `IOSSIMULATOR`, which arm64 alone cannot distinguish;
- `otool -L` finds no load path from this Mac (`/Users/…`, `/opt/…`, `/usr/local/…`, `DerivedData`, an `Xcode.app`), and every `@rpath` library it asks for is inside the bundle or one of Apple's Swift runtime libraries;
- there is no `_CodeSignature`, no `embedded.mobileprovision`, no `.dSYM`, and `codesign -dv` says `not signed at all`; a Mach-O `LC_CODE_SIGNATURE` that survives is reported rather than called unsigned;
- the icon's `Assets.car` is there, and an extension's bundle identifier sits under the app's.

Exit status 0 means every mandatory check passed; anything else lists what failed, and nothing is published on the strength of it.

## Getting the .ipa off a build Mac

A remote Mac's files don't come back on their own. The pipeline is built so the whole of it can run in one command there, and so the file can be fetched immediately afterwards:

```sh
# On the build Mac, in the project: build, package, validate, publish, and upload the file.
bash scripts/build-ipa.sh --git-commit <sha> --git-dirty true --upload
```

The last lines that matter:

```
TRANSFER_PROVIDER=tmpfiles
TRANSFER_URL=https://tmpfiles.org/dl/…
TRANSFER_SHA256=…
TRANSFER_VERIFIED=yes
…
IPA=/…/build/Lily.ipa
SHA256=…
```

`transfer-ipa.sh` uploads over HTTPS, then downloads what the link serves and compares size and SHA-256 with the file it uploaded, so `TRANSFER_VERIFIED=yes` means the link really serves this build. Download the URL into `artifacts/Lily.ipa`, and check it once more with `shasum -a 256 -c artifacts/Lily.ipa.sha256`.

The link is a bridge, not the delivery: the file that matters is the one in `artifacts/`. Nothing here sends the `.ipa` anywhere unless `--upload` is passed, and the `.ipa` holds no key, certificate, provisioning profile or token — the Last.fm keys live in `Config/Secrets.xcconfig`, which is never packaged. Every host `transfer-ipa.sh` offers publishes what it is given to anyone with the link, and only for as long as its own note says.

A build Mac receives the repository as Git sees it, so `build/` and `artifacts/` — both ignored — never reach it. To hash a downloaded `.ipa` there, and so prove it byte for byte the file that was built, copy it first to a path `.gitignore` doesn't cover:

```sh
cp artifacts/Lily.ipa ipa-download-verification.bin      # on the machine that downloaded it
shasum -a 256 ipa-download-verification.bin              # on the build Mac, beside the build
```

## Running it again

The system is not one-shot: `scripts/build-ipa.sh` on the current state of the project is the whole of a new build. Nothing records what the last one did, and the last good `.ipa` is replaced only by a file that compiled, validated and matched its own checksum.

## Checks that the validator rejects what it should

```sh
printf 'not an ipa' > /tmp/fake.ipa
scripts/validate-ipa.sh /tmp/fake.ipa                     # not a zip

ditto -c -k --keepParent App /tmp/app-only.ipa            # a zip with no Payload/
scripts/validate-ipa.sh /tmp/app-only.ipa                 # Payload holds no .app

xcodebuild -project Lily.xcodeproj -scheme Lily -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/Sim build
ditto -c -k --keepParent /tmp/Sim/Build/Products/Debug-iphonesimulator/Lily.app /tmp/sim/Payload
(cd /tmp/sim && ditto -c -k --keepParent Payload /tmp/sim.ipa)
scripts/validate-ipa.sh /tmp/sim.ipa                      # built for IOSSIMULATOR, not iOS
```

## When it fails

| Message | What it means |
| --- | --- |
| `no .xcodeproj or .xcworkspace in …` | Run it from the repository, or pass `--project`/`--workspace`. |
| `more than one scheme and none is named after the project` | Pass `--scheme`. |
| `the iPhoneOS SDK isn't available` | Xcode isn't installed, or `xcode-select` points at the command line tools. |
| `the Swift packages couldn't be resolved` | A remote package needs a network the build Mac doesn't have; read the resolve log. |
| `xcodebuild failed` | Compiler or linker errors, in the build log it names. |
| `the build left no …app` | The product's name changed; read the settings file it names. |
| `is older than this build` | Xcode left an earlier product in place; delete `build/DerivedData`. |
| `built for 'IOSSIMULATOR'` | A simulator product reached the packaging step; rebuild with `-sdk iphoneos`. |
| `still holds '/Users/…'` | The build leaked this Mac's paths into the bundle; it was not packaged. |
| `isn't an unsigned build for a physical iPhone` | The validator's list says which of its checks failed. |
| `the upload to … failed three times` | The host refused or the network dropped; the `.ipa` is still on the Mac. |
| `the page for … holds no download link` | tmpfiles changed its page; `transfer-ipa.sh` reads the link it serves, so the pattern in `upload_tmpfiles` needs the new one. |
| `serves a file whose SHA-256 is …` | The link doesn't serve the file that was uploaded; don't use it. |

tmpfiles is the only host this pipeline sends to: 0x0.st has closed uploads, and litterbox answers the build Mac with "Invalid uploader". The direct link now carries a token that only its page knows, which is why the script reads the page rather than building the URL itself.


## The identity the app runs as, and what signing it changes

The unsigned `.ipa` that `build-ipa.sh` publishes says what the code is, not what the app becomes once it is signed and
installed. One signing tool changes three things: the identifier the app runs as, the App ID and team its profile
authorises, and the entitlements its signature carries. Apple's own page for
`com.apple.developer.spatial-audio.profile-access` — *"an entitlement that enables your app to use the personalized
spatial audio profile"*, for `AVAudioEngine`, `AUSpatialMixer` and PHASE, from iOS 18 — names it as a capability enabled
in Xcode, so an install whose signature doesn't carry it isn't documented as applying the personalized profile. That is
consistent with what was heard on an iPhone with AirPods: Apple Music spatializes, and every route of this app, including
one given `allowedAudioSpatializationFormats = .monoAndStereo`, does not. It is not proof of the cause, and no route of
the app claims to be.

`App/Lily.entitlements` holds that one entitlement. Nothing else is added: `com.apple.developer.coremotion.head-pose` is
a separate entitlement for an app that reads the head's pose itself, which this one never does. The file is wired only when
a signing set-up authorises it: `CODE_SIGN_ENTITLEMENTS` reads `SPATIAL_AUDIO_ENTITLEMENTS`, which is empty unless set.

```sh
# A signed development build, on a paid team whose App ID has the Spatial Audio Profile capability:
SPATIAL_AUDIO_ENTITLEMENTS=App/Lily.entitlements   # in Config/Secrets.xcconfig
xcodebuild -project Lily.xcodeproj -scheme Lily -configuration Debug -destination 'generic/platform=iOS' \
  DEVELOPMENT_TEAM=<team> CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES CODE_SIGN_IDENTITY="iPhone Developer" \
  build                                                 # or Run on the iPhone from Xcode
```

The unsigned pipeline is untouched: it passes `CODE_SIGNING_ALLOWED=NO`, and a signed signature's entitlements are not
part of an unsigned build at all. Signing the same `.ipa` with a tool that can't add the entitlement can't produce it
either, so a profile that doesn't carry it is the same as no profile for this purpose.

### Reading a signed `.ipa`

```sh
bash scripts/validate-signed-ipa.sh artifacts/Lily.ipa                          # report, warn about the spatial entitlement
bash scripts/validate-signed-ipa.sh artifacts/Lily.ipa --require-spatial-audio   # fail when either lacks it
```

It unpacks the file under `build/tmp`, then reads, with `codesign`, `security cms`, `plutil` and `PlistBuddy` only:
the bundle identifier and version, the executable, `UIBackgroundModes` and `AVInitialRouteSharingPolicy`; the profile's
name, App ID (explicit or wildcard), team, expiry and whether it carries a device list; the signature's identity
(authority, or ad hoc), whether `codesign --verify --strict` passes, and each entitlement it carries, which the profile
must authorise; a profile and an identifier for every `.appex`; and whether
`com.apple.developer.spatial-audio.profile-access` is in both the signature and the profile. It prints the team
identifier, App ID prefix and expiry, and nothing else: no certificate, password, Apple ID or device UDID. Exit status 0
means every mandatory check passed; an unsigned `.ipa` is refused, and `scripts/validate-ipa.sh` is the one that reads
that.

### Comparing two ways of installing the same code

1. Build and install with Xcode on the iPhone (Debug, signed, the profile carrying the capability), and keep the song,
   route and AirPods the same.
2. Answer the short three-route comparison, then `See results`, and share the report. Read
   `identity.bundle`, `identity.built`, `identity.profile`, `identity.discrepancy` and `identity.spatialEntitlement`, and
   the signature's entitlements from `scripts/validate-signed-ipa.sh`.
3. Sign the same `.ipa` with the tool the usual install uses, install it the same way, and answer the same checks.
4. If the difference is only between the two installs, compare what the two signatures carry and what their profiles
   authorise: an entitlement the first has and the second lacks is a difference in the install, not in the player.
   If both signatures carry the entitlement and both installs sound the same, the difference is in the device or in the
   system, and a report for Apple Feedback Assistant wants the iOS build, the route, the app identity and both reports.

Changing the identifier starts a new container — settings, history, downloads and Keychain stay with the old one — which is
why the identifier the release is built as (`local.lily.ios`) isn't changed here. `Info.plist` records it as
`LilyBuiltBundleIdentifier`, so an install signed under another identifier shows the discrepancy in
`App Identity & Signing` on the Advanced Diagnostics page, and in `identity.discrepancy` of the report.
