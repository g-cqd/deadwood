# Privacy Policy

`deadwood` is an open-source Static unused-code and unreachable-declaration analyzer CLI for Swift, licensed under the MIT License.

## Offline Execution and Zero Network Access

- **No network access of its own:** `deadwood` makes **no network connections** itself. It imports no networking frameworks and does not contact external APIs, license servers, or update endpoints.
- **No telemetry or analytics:** `deadwood` does not collect, store, or transmit usage telemetry, crash reports, source code snippets, or personal data.
- **No accounts or tracking:** `deadwood` requires no account, API key, or external service.

## Data Processed Locally

`deadwood` reads local source files, compiler index stores, and configuration/baseline files within the paths explicitly passed on the command line, and writes any requested reports or local caches solely to paths on the local filesystem controlled by the user or CI runner.

## Options that start other software

- `--index-store-build` runs `swift build` or `xcodebuild` on the project to produce an index store: your build, with whatever it does (dependency resolution, plugins), runs as it would without deadwood.
- `--experimental-embeddings` uses Apple's `NLContextualEmbedding` unless `--embedding-bundle` names a local model. That model is managed by the operating system, which may download it on first use; deadwood sends it nothing but the text of local findings, on the machine.

## GDPR and Enterprise Compliance

Because `deadwood` operates strictly offline on local inputs and transmits zero data off-host, no personal data or proprietary source code leaves the user's or organization's environment.

## Contact

For privacy or security inquiries, see [`SECURITY.md`](SECURITY.md).
