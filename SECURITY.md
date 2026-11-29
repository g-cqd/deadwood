# Security Policy

## Scope and Trust Model

`deadwood` is a local, offline-first Swift static analysis tool.

- **No network access of its own:** `deadwood` makes no outbound network requests and collects no telemetry; options that start other software are listed in [`PRIVACY.md`](PRIVACY.md).
- **No project code execution by default:** syntax analysis reads Swift source files, manifests, and Xcode project files as data without executing `Package.swift`, build plugins, or scripts. (Opt-in index auto-build runs `swift build` only when explicitly requested.)
- **Trust checks on loaded libraries and tools:** external toolchain libraries (`libIndexStore.dylib`) and `sourcekit-lsp` binaries are validated by `BinaryTrustChecker` (absolute canonical path, regular file, owned by `root` or the invoking user, not group- or world-writable).
- **Bounded input:** file reads enforce explicit byte caps (`BoundedFileReader`) before allocation, and directory snapshots refuse/skip symlinks and special files (`TreeSnapshot`).

## Supported Versions

Security fixes are released on the latest minor release on `main`. Always pin a fixed release tag and verify release checksums/signatures in CI.

## Reporting a Vulnerability

Report security concerns privately through [GitHub Security Advisories](https://github.com/g-cqd/deadwood/security/advisories/new) when private reporting is available. Do not include credentials or sensitive source code in public issues. If private reporting is unavailable, open a minimal issue requesting a private contact without disclosing exploit details.

## Response targets (best-effort, solo maintainer)

This project is maintained by a single developer on a best-effort basis; the targets below are realistic guidelines
rather than contractual SLAs:

| Milestone | Best-effort target |
| --- | --- |
| Private acknowledgement | Within **7–14 days** |
| Initial triage & severity confirmation | Within **30 days** |
| Fix & advisory — **Critical** | Within **30 days** (sooner when actively exploited) |
| Fix & advisory — **High** | Within **60–90 days** |
| Fix — **Medium / Low** | Next scheduled release, as time permits |

Security fixes in released versions are published with a GitHub Security Advisory (and CVE identifier where applicable)
and named in the release notes.

## Release Verification & Supply-Chain Integrity

All commits on `main` and all release tags are signed with GPG key `9FE7C7E8522EE497` (fingerprint:
`1BF1 901A 8C67 2E9B C12E 1B31 9FE7 C7E8 522E E497`).

Each release of `deadwood` carries, per platform, an archive (`deadwood-<version>-<platform>.tar.gz`), a SwiftPM artifact bundle
(`deadwood-<version>.artifactbundle.zip`), a CycloneDX SBOM of the resolved dependencies with their licenses
(`deadwood-<version>.sbom.cdx.json`), and a `.sha256` file for each. GitHub build-provenance attestations (SLSA) cover the
archives and the bundle.

Verify a release before use:

```sh
git tag -v <tag>                                     # the signed tag
shasum -a 256 -c deadwood-<version>-macos-arm64.tar.gz.sha256
gh attestation verify deadwood-<version>-macos-arm64.tar.gz --owner g-cqd   # built by this repository's workflow
```

The macOS binaries are not yet signed with a Developer ID or notarized: Gatekeeper quarantines a downloaded binary until
you remove the attribute (`xattr -d com.apple.quarantine <binary>`) after checking the attestation above.

## Dependencies

- Every dependency is pinned by `Package.resolved`; [`THIRD_PARTY_LICENSES.md`](THIRD_PARTY_LICENSES.md) lists each one with
  its version, revision, whether `Package.swift` names it, and the license its own license file states. CI regenerates
  that file (`swift-ci licenses`) and fails when it differs, or when a license cannot be read.
- GitHub Actions are pinned by commit SHA. Dependabot proposes updates after a cooling-off period, and the advisory check
  runs on every push.

## Repository Protection

- `main`: only signed commits, never deleted; a pull request merges only once the CI gate (`Checks / Gate`) passes.
- Release tags (`v*`): never moved or deleted once pushed.
- Secret scanning with push protection, and private vulnerability reporting, are enabled.
