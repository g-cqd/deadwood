# Threat model

deadwood reads a Swift checkout, optionally with the compiler's index store, and reports code nothing reaches. It runs
in CI on pull requests and on developers' machines. Everything a pull request can change is untrusted: the sources,
`.deadwood.json`, suppression comments, baselines, and any file a link in the checkout leads to. The runner, its
environment, the toolchain and deadwood's own binary are trusted. `libIndexStore`, which deadwood loads into its own
process, is trusted only once it passes an ownership check.

## Inputs

| Input | Source | Trust | Limit | Tests |
|---|---|---|---|---|
| Swift sources of the checkout | pull request | untrusted | per file by AnalyzerKit's `BoundedFileReader`; per run by `JobLimits` (`ANALYZER_MAX_FILES`, `ANALYZER_MAX_BYTES`, `ANALYZER_TIME_LIMIT`), exit 75 with no report; deep files are analysed or listed as skipped | `a whole-job limit stops the run with 75, never a clean or partial report`, `a deep file is analysed or listed as skipped, and the corpus still reports`, `the single-file entry point lists a file nested past the limit instead of walking it` |
| Command-line paths and options | CI | untrusted | unknown options, missing paths and an input with no Swift file are usage errors (64); a path that a link leads out of the working directory is not read | `usage errors are 64: an unknown option, a missing path, no Swift file`, `a path that a link leads out of the working directory is not read` |
| `.deadwood.json` and rule selection | pull request | untrusted | unknown keys fail with 78 naming the file and key; unknown region names and rules fail rather than silently narrowing | `an unknown key fails with 78 and names the file and the key`, `an unknown region name fails the config, not silently`, `rules chooses the rules that run, and an unknown one is a usage error` |
| Suppression directives | pull request | untrusted | duplicates and unknown rules in directives are reported; swift-ci's coverage-drift report lists those a change adds or removes | `directives retain their cache shape reasons duplicates and unknown rule behavior` |
| The index store | build output | partly trusted | a path that is not an index store is refused and nothing is created in it; a required store that is missing is reported, never silently replaced by syntax only | `a path that is not an index store is refused, and nothing is created in it`, `required index store reports unavailable instead of falling back to syntax` |
| `libIndexStore` loaded into the process | toolchain | trusted after a check | loaded only when owned by root or the current user and writable by no one else, its directory too, links resolved | `a dylib owned by the current user and writable by no one else is trusted`, `a writable dylib and directory are refused while a link follows the target policy`, `tool trust resolves links and rejects a writable immediate parent`, `explicit untrusted library is rejected before opening the store` |
| The runner environment and toolchain | CI image | trusted | — | |

## Trust boundaries

- **Checkout → deadwood.** Reads are bounded per file and per run, and deep trees are listed rather than walked.
- **Index store → deadwood.** The store is data, refused when it is not one; the library that reads it is code, loaded
  only after its ownership and permissions pass.
- **Configuration → analysis.** Unknown configuration fails the run; what a change suppresses is reported.

## Residual risks

- Release archives before 0.17.4 bundle the Swift toolchain's ICU (76.1, CVE-2026-137326); 0.17.4 links none.
