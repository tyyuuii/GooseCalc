# Build System

GooseCalc uses GNU Make with the Android NDK to cross-compile a shared library (`.so`) packaged into an APK via rawdrawandroid's build pipeline.

## Prerequisites

| Tool | Source | Purpose |
|------|--------|---------|
| Android NDK | Termux: `/data/data/com.termux/files/usr`; CI: NDK r27b | ARM64 cross-compiler (clang) and sysroot |
| Android SDK | `~/Android/Sdk` | `platforms/android-29/android.jar` |
| Android build-tools | SDK or Termux | `aapt`, `zipalign`, `apksigner` |
| Goose compiler | `goose` (in PATH) | Compiles all `.goose` modules through `src/calc_main.goose` → `calc_main.c/.h` |
| GNU Make | System | Build orchestration |
| `envsubst` | `gettext-base` | Template substitution for `AndroidManifest.xml` |
| Java runtime (`keytool`) | JDK 17 | Keystore generation/signing support |

Current CI pins the Goose compiler to **v2026.4**. Local development has also been tested with newer nightly builds (e.g. `nightly-20261112`); run `goose check src/calc_main.goose` after Goose updates.

## Build Command

```bash
make \
  ANDROID_SDK_ROOT=~/Android/Sdk \
  ANDROID_HOME=~/Android/Sdk \
  ANDROID_NDK_HOME=/data/data/com.termux/files/usr \
  NDK=/data/data/com.termux/files/usr \
  BUILD_TOOLS=/data/data/com.termux/files/usr/bin \
  OS_NAME=linux-x86_64 \
  CC_ARM64=/data/data/com.termux/files/usr/bin/aarch64-linux-android-clang \
  ANDROIDVERSION=29 \
  ANDROIDTARGET=29 \
  MINSDKVERSION=23 \
  CFLAGS_ARM64="-target aarch64-linux-android29"
```

The root `Makefile` includes `rawdrawandroid/Makefile` and overrides the arm64 build rule so the Goose object (`calc_main.o`) is linked into the app library.

## Build Pipeline

```
1. Goose compilation:
   src/calc_main.goose  ──goose──>  calc_main.c + calc_main.h  ──clang -c──>  calc_main.o

2. C compilation (rawdrawandroid Makefile):
   main.c crash.c fbw_gl.c + rawdrawandroid glue  ──clang──>  object files

3. Link:
   all C objects + calc_main.o  ──clang -shared──>  libgoosecalc.so
       written to makecapk/lib/arm64-v8a/
       (links -lm -lGLESv3 -lEGL -landroid -llog -lOpenSLES -uANativeActivity_onCreate)

4. APK packaging (rawdrawandroid Makefile):
   AndroidManifest.xml + Sources/res + Sources/assets  ──aapt──>  temp.apk
   temp.apk + libgoosecalc.so  ──zip──>  makecapk.apk
       (resources.arsc and AndroidManifest.xml stored uncompressed)

5. Alignment:
   makecapk.apk  ──zipalign 4──>  goosecalc.apk

6. Signing:
   goosecalc.apk  ──apksigner──>  signed goosecalc.apk
```

## Makefile Targets

| Target | Description |
|--------|-------------|
| `make` (default `all`) | Build signed `goosecalc.apk` |
| `make clean` | Remove build artifacts (`makecapk/`, generated manifest, APK; generated `calc_main.c/h` remain) |
| `make push` | Build and install APK to device via ADB |
| `make run` | `push`, then launch the app |
| `make uninstall` | Uninstall package via ADB |
| `make manifest` | Build `makecapk/AndroidManifest.xml` if missing (no prerequisites) |

## Key Makefile Rules

### Goose compilation (`Makefile`)
```make
$(GOOSE_C): $(GOOSE_ROOT) src/*.goose
	$(GOOSE) --standalone --header calc_main.h -o $@ $<

$(GOOSE_O): $(GOOSE_C)
	mkdir -p $(BUILD_DIR)/makecapk/lib/arm64-v8a
	$(CC_ARM64) $(GOOSE_CFLAGS) $(CFLAGS_ARM64) -c $< -o $@
```
* `GOOSE_ROOT := src/calc_main.goose`; changing any `src/*.goose` file regenerates `calc_main.c` and `calc_main.h`.

### Shared library link override (`Makefile`)
```make
$(BUILD_DIR)/makecapk/lib/arm64-v8a/lib$(APPNAME).so : $(ANDROIDSRCS) $(GOOSE_O)
	mkdir -p $(BUILD_DIR)/makecapk/lib/arm64-v8a
	$(CC_ARM64) $(CFLAGS) $(CFLAGS_ARM64) -o $@ \
		$(filter-out $(GOOSE_C),$(ANDROIDSRCS)) $(GOOSE_O) \
		-L$(NDK)/toolchains/llvm/prebuilt/$(OS_NAME)/sysroot/usr/lib/aarch64-linux-android/$(ANDROIDVERSION) $(LDFLAGS)
```
* Uses `ANDROIDSRCS` (what rawdrawandroid actually compiles), not `SOURCES`.
* Links `calc_main.o` with default visibility so Goose exports are visible in the `.so`.
* `SRC := main.c crash.c fbw_gl.c`.

### AndroidManifest.xml (envsubst, rawdrawandroid rule)
```make
$(BUILD_DIR)/AndroidManifest.xml :
	mkdir -p $(BUILD_DIR)
	rm -rf $(BUILD_DIR)/AndroidManifest.xml
	PACKAGENAME=$(PACKAGENAME) \
		MINSDKVERSION=$(MINSDKVERSION) \
		ANDROIDTARGET=$(ANDROIDTARGET) \
		ANDROIDVERSION=$(ANDROIDVERSION) \
		APPNAME=$(APPNAME) \
		LABEL=$(LABEL) envsubst '$$MINSDKVERSION $$ANDROIDTARGET $$ANDROIDVERSION $$APPNAME $$PACKAGENAME $$LABEL' \
		< AndroidManifest.xml.template > $(BUILD_DIR)/AndroidManifest.xml
```
* The template uses `${PACKAGENAME}`, `${MINSDKVERSION}`, `${ANDROIDTARGET}`, `${APPNAME}` (no version variables; the app version is the git tag).

## Signing

The APK is signed with `apksigner` using `my-release-key.keystore` (rawdrawandroid Makefile defaults):

* **Keystore file:** `my-release-key.keystore` (fixed name; gitignored via `*.keystore`)
* **Alias:** `standkey` (`ALIASNAME?=standkey`)
* **Store/key password:** `password` (`STOREPASS?=password`, used for both `--ks-pass` and `--key-pass`, so a custom keystore must use the same store and key password)
* **Schemes:** `apksigner` defaults to v1 + v2 + v3 on this project (`apksigner verify --verbose` reports all three).
* **Override without editing the Makefile:** pass `STOREPASS=...` / `ALIASNAME=...` as make variables or environment variables.
* If `my-release-key.keystore` is missing, the vendored rawdrawandroid Makefile generates a new one with `keytool` (its default DNAME). Avoid relying on that for releases.

⚠️ **Important:** The same keystore must be used for all updates. A different keystore will cause "App not installed" errors when upgrading over an existing installation. Never commit the keystore to a public repository; supply it to CI via secrets instead.

## Output

| Artifact | Path | Description |
|----------|------|-------------|
| Signed APK | `goosecalc.apk` | Installable Android package (release asset) |
| Shared library | `makecapk/lib/arm64-v8a/libgoosecalc.so` | Contains Goose + C symbols (intermediate) |
| Generated C/header | `calc_main.c`, `calc_main.h` | Goose compiler output (gitignored; do not edit) |
| Packaging dirs | `makecapk/` | Intermediate manifest/resources/obj (gitignored) |

## Verification

```bash
# Verify APK signature and schemes
apksigner verify --verbose goosecalc.apk

# Check Gooses + C symbols in the packaged .so
unzip -p goosecalc.apk lib/arm64-v8a/libgoosecalc.so > /tmp/lib.so
nm -D /tmp/lib.so | grep -E " T (goose_|fbw_|ANativeActivity_onCreate)"

# List packaged native files (currently includes calc_main.o; see packaging note below)
unzip -l goosecalc.apk | grep -E "\.so$|\.o$"

# Verify zip alignment
zipalign -c -v 4 goosecalc.apk
```

**Known packaging quirk:** the root `Makefile` writes `calc_main.o` into `makecapk/lib/arm64-v8a/`, and rawdrawandroid zips the entire `makecapk/` directory. Current APKs therefore contain `lib/arm64-v8a/calc_main.o` alongside `lib/arm64-v8a/libgoosecalc.so` (~430 KB extra). This does not affect runtime, but it is why the APK is not object-file-free; moving the object outside `makecapk/` would require changing the build layout.

## CI/CD

GitHub Actions workflow (`.github/workflows/build.yml`):
* Triggers on pushes of `v*` tags and on manual `workflow_dispatch`.
* Installs Java 17, build dependencies, Android NDK r27b, and SDK platform `android-29`.
* Downloads the prebuilt Goose compiler pinned to `v2026.4` (`goose-v2026.4-linux-x64.tar.gz`).
* Builds arm64-v8a / API 29 with the same `make` command.
* Verifies the APK with `apksigner verify --verbose`.
* On tag pushes, creates a GitHub release containing `goosecalc.apk`.

### CI signing secrets

Configure these repository secrets so release APKs keep a stable signature:

| Secret | Required | Description |
|--------|----------|-------------|
| `KEYSTORE_BASE64` | Yes (for stable signing) | Base64-encoded `my-release-key.keystore`, e.g. `base64 -w0 my-release-key.keystore` |
| `KEYSTORE_PASSWORD` | Must match keystore | Keystore/key password (used for both store and key pass; defaults to `password` if unset) |
| `KEY_ALIAS` | Must match keystore | Key alias (defaults to `standkey` if unset) |

The workflow decodes the keystore, checks it is non-empty, and validates the alias/password with `keytool -list` before building, so a corrupt secret or mismatched alias/password fails early with a clear error.

Example setup with GitHub CLI:
```bash
base64 -w0 my-release-key.keystore > /tmp/keystore.b64
gh secret set KEYSTORE_BASE64 < /tmp/keystore.b64
gh secret set KEYSTORE_PASSWORD --body 'password'
gh secret set KEY_ALIAS --body 'standkey'
```

If `KEYSTORE_BASE64` is not set, the workflow emits a warning and rawdrawandroid generates an ephemeral keystore, so **every build gets a different signature** and users cannot upgrade in place.
