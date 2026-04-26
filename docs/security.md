# Security Controls

This project packages and documents an Android emulator workflow for Windows on ARM64. The security posture is intentionally strict: every external input must be traceable, verified, and legally redistributable before it is used by a build, release, or runtime script.

## Required Controls

### Source Pinning

- Pin every external source to an immutable version: release tag, commit SHA, exact package version, or versioned download URL.
- Record the source owner, upstream URL, pinned version, retrieval date, and intended use in a provenance manifest.
- Do not consume floating refs such as `main`, `master`, `latest`, unversioned redirects, or mutable CDN URLs in build or release paths.
- Treat emulator, platform-tools, images, firmware, drivers, helper DLLs, and scripts as external sources unless they are authored in this repository.
- Vendored AOSP setup runbooks under `third_party/` are reference material only. Do not run machine-mutating setup scripts from vendored sources unless this project adds a reviewed wrapper with explicit opt-in, pinned HTTPS downloads, checksums, and no default administrator/runtime changes.

### Checksum and Provenance

- Record SHA-256 checksums for every downloaded archive, executable, DLL, image, package, and generated release artifact.
- Verify checksums before use and before publication.
- Keep provenance metadata beside the artifact inventory, including source URL, license, vendor, version, checksum, and whether redistribution is allowed.
- Prefer vendor-signed artifacts where available, but do not use a signature as a replacement for a pinned checksum.

### No Random Binaries

- No opaque binaries may be committed or shipped without a documented source, version, checksum, license, and redistribution decision.
- Allowed binary extensions include archives, executables, libraries, disk images, and installer formats only when they appear in the provenance inventory.
- Do not accept binaries from chats, issue attachments, personal file shares, or untrusted mirrors.
- Any temporary binary used during local investigation must stay outside the repository.

### ADB and Emulator Loopback Firewall

- ADB and emulator control channels must bind to loopback only.
- Expected local-only ports include ADB server `5037` and emulator console/ADB pairs such as `5554`/`5555`, `5556`/`5557`, and higher even/odd pairs.
- Firewall rules must block inbound remote access to ADB and emulator ports. If a rule is needed for local development, scope it to `127.0.0.1` and `::1`.
- Do not document or automate `adb tcpip`, `adb connect` to non-loopback hosts, public port forwarding, or remote emulator console exposure unless a separate threat model and approval exist.

### No Admin Runtime

- Normal emulator runtime, ADB operations, and project scripts must not require Administrator privileges.
- Scripts must fail closed or warn clearly when elevated execution is detected.
- Admin rights may only be used for one-time host setup tasks that are documented separately and never required for day-to-day operation.
- Do not add services, scheduled tasks, drivers, global firewall changes, or machine-wide PATH mutations to runtime scripts.

### No Google Image Redistribution

- Do not redistribute Google system images, Play Store images, Google APIs images, or other licensed SDK components unless the license explicitly permits it.
- Documentation may point users to official SDK Manager or Android Studio flows for acquiring images directly from Google.
- Release artifacts must not contain Google-provided emulator images, system images, SDK packages, or cached downloads.
- If a non-Google image is used, document its license, source, checksum, and redistribution status before packaging.

### SBOM Checklist

Each release must include or reference an SBOM checklist covering:

- Project name, release version, build date, and build host context.
- All source repositories and pinned revisions.
- All downloaded artifacts with SHA-256 checksums and source URLs.
- All third-party binaries, libraries, archives, and disk images.
- License and redistribution status for each component.
- Build scripts used to produce the artifact.
- Runtime network ports and firewall assumptions.
- Confirmation that Google images and SDK packages are not redistributed.
- Confirmation that normal runtime does not require Administrator privileges.

## Local Security Check

Run the passive local check before release:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\security-check.ps1
```

The script does not install tools, download dependencies, or modify the machine. It scans the repository for high-signal policy violations and reports any missing security inventory files that need human review.

## Release Gate

A release is blocked until all of the following are true:

- External sources are pinned.
- Checksums and provenance are recorded.
- All binaries in the repository are inventoried.
- ADB and emulator access is loopback-only.
- Runtime does not require Administrator privileges.
- Google images are not redistributed.
- SBOM checklist is complete.
