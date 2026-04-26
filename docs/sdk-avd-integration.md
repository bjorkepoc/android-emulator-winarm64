# Android SDK and AVD MVP integration

This document captures the MVP path for validating a Windows ARM64 Android
Emulator build through the Android SDK, AVD Manager, and Flutter.

Scope for this MVP:

- Use the Android 35 ARM64 system image:
  `system-images;android-35;default;arm64-v8a`
- Create one AVD named `winarm64_api35`
- Expect the emulator package to be visible as an SDK `emulator` package
- Verify that Flutter can discover the emulator and run against it

This workflow is intentionally dry-run first. Do not install SDK packages or
create an AVD until the SDK layout and package metadata have been checked.

## SDK prerequisites

Set one SDK root before running SDK tools:

```powershell
$env:ANDROID_SDK_ROOT = "C:\Users\<you>\AppData\Local\Android\Sdk"
```

`ANDROID_HOME` is still accepted by many tools, but `ANDROID_SDK_ROOT` should be
the primary value when both are present.

Required tools under the SDK root:

- `cmdline-tools\latest\bin\sdkmanager.bat`
- `cmdline-tools\latest\bin\avdmanager.bat`
- `platform-tools\adb.exe`
- `emulator\emulator.exe`

Required SDK package:

```text
system-images;android-35;default;arm64-v8a
```

Check installed packages without installing anything:

```powershell
& "$env:ANDROID_SDK_ROOT\cmdline-tools\latest\bin\sdkmanager.bat" --list_installed
```

The system image should appear in the installed package list. The corresponding
directory should exist at:

```text
%ANDROID_SDK_ROOT%\system-images\android-35\default\arm64-v8a
```

## Emulator package metadata expectations

The emulator directory must look like a normal Android SDK package so that SDK
tools, IDEs, and Flutter can reason about it.

Expected files:

```text
%ANDROID_SDK_ROOT%\emulator\emulator.exe
%ANDROID_SDK_ROOT%\emulator\source.properties
%ANDROID_SDK_ROOT%\emulator\package.xml
```

Minimum `source.properties` expectations:

```properties
Pkg.Path=emulator
Pkg.Desc=Android Emulator
Pkg.Revision=<major.minor.patch-or-sdk-revision>
```

Minimum `package.xml` expectations:

- Root package metadata is parseable XML.
- A local package entry has `path="emulator"`.
- The displayed package name is Android Emulator or equivalent.
- The revision in `package.xml` matches `source.properties`.
- The package is host-specific for Windows where SDK metadata requires host
  constraints.

For a side-loaded or locally built Windows ARM64 emulator, the critical contract
is that the package remains discoverable as SDK path `emulator` and exposes
`emulator.exe` in the standard SDK location. Avoid inventing a new SDK package
path for the MVP unless the consuming tools are also taught that path.

Useful read-only checks:

```powershell
& "$env:ANDROID_SDK_ROOT\emulator\emulator.exe" -version
& "$env:ANDROID_SDK_ROOT\cmdline-tools\latest\bin\sdkmanager.bat" --list_installed
```

## AVD creation command

After the SDK package checks pass, create the MVP AVD:

```powershell
"no" | & "$env:ANDROID_SDK_ROOT\cmdline-tools\latest\bin\avdmanager.bat" create avd `
  -n winarm64_api35 `
  -k "system-images;android-35;default;arm64-v8a" `
  --device "pixel_6"
```

Use `--force` only when intentionally replacing an existing AVD definition:

```powershell
"no" | & "$env:ANDROID_SDK_ROOT\cmdline-tools\latest\bin\avdmanager.bat" create avd `
  -n winarm64_api35 `
  -k "system-images;android-35;default;arm64-v8a" `
  --device "pixel_6" `
  --force
```

List AVDs:

```powershell
& "$env:ANDROID_SDK_ROOT\cmdline-tools\latest\bin\avdmanager.bat" list avd
```

Start the emulator:

```powershell
& "$env:ANDROID_SDK_ROOT\emulator\emulator.exe" -avd winarm64_api35
```

For CI-style smoke checks, prefer an explicit non-snapshot launch:

```powershell
& "$env:ANDROID_SDK_ROOT\emulator\emulator.exe" -avd winarm64_api35 -no-snapshot -no-boot-anim
```

## Helper script

The MVP helper script lives at:

```text
scripts\create-arm64-avd.ps1
```

Dry-run validation only:

```powershell
.\scripts\create-arm64-avd.ps1
```

Create the AVD after validation:

```powershell
.\scripts\create-arm64-avd.ps1 -Create
```

Replace an existing AVD definition deliberately:

```powershell
.\scripts\create-arm64-avd.ps1 -Create -Force
```

The script does not install SDK components. It only checks the SDK layout,
checks package metadata, prints the intended `avdmanager` command, and creates
the AVD when `-Create` is passed.

## Flutter checks

With the emulator package and AVD in place:

```powershell
flutter doctor -v
flutter emulators
```

Expected `flutter emulators` result:

```text
winarm64_api35
```

Launch through Flutter:

```powershell
flutter emulators --launch winarm64_api35
```

Confirm device discovery:

```powershell
flutter devices
```

Expected result after boot:

```text
winarm64_api35
```

Run a Flutter app against the emulator:

```powershell
flutter run -d winarm64_api35
```

If Flutter shows the emulator in `flutter emulators` but not in
`flutter devices`, wait for Android boot completion and re-run:

```powershell
& "$env:ANDROID_SDK_ROOT\platform-tools\adb.exe" devices
flutter devices
```

The device should transition from an offline or booting state to a usable
device once Android has completed startup.
