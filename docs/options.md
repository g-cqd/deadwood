# Options

Every option of every `deadwood` command, from its `--help`. CI checks that this page and `--help` name the same options
(`swift-ci options`). For what to pass in a given situation, see [recipes](recipes.md).

## Shared options

The analyzers of the family (arcleak, deadwood, dolly, fcheck) share these groups, with the same names and meaning
([the shared contract](https://github.com/g-cqd/analyzerkit/blob/main/docs/analyzer-contract.md)).

| Input | Default | What it does |
| --- | --- | --- |
| `<paths>` | `.` | Swift files or directories to analyze. |
| `--config <file>` | `the tool's configuration file in the current directory, when present` | Configuration file. |
| `--exclude-path <pattern>` |  | Leave out the paths matching this pattern (repeatable): a substring, or a glob with *, ? or [. |
| `--include-regions <list>` |  | Regions to treat as first-class code: preview,debug,test,mock,generated,script, or all. |
| `--exclude-regions <list>` |  | Regions to keep out of scope, even under --include-regions all. |
| `--define <name>` |  | An #if condition to treat as set (repeatable; the compiler's -D). |
| `--only <file>` |  | Report only findings in this file (repeatable); the whole corpus is still analyzed. |
| `--only-from <file>` |  | Read --only paths from a file, one per line ('-' reads stdin). |

| Output | Default | What it does |
| --- | --- | --- |
| `--format <format>` | `xcode` | Output format: xcode (build-log diagnostics), json, or sarif. |
| `--relative-to <directory>` |  | Report paths relative to this directory (use `--relative-to .` in CI). |
| `--strict` |  | Fail on warnings as well as errors; notes never fail a run. |
| `--baseline <file>` |  | Baseline file: findings whose fingerprints it holds are left out. |
| `--write-baseline <file>` |  | Write the current findings as a baseline to this file, then exit 0. |
| `--report-new-since <file>` |  | The base branch's baseline file: findings outside --only that it does not hold are reported as new. |
| `--verbose` |  | Say more on stderr: every path of a note, and why a capability was or was not used. |
| `--quiet` |  | Print nothing on stderr but errors. |
| `--timings` |  | Add the time each phase took to the report and to stderr. |

| Rules | Default | What it does |
| --- | --- | --- |
| `--rules <list>` |  | Only these rules, comma-separated (see the `rules` subcommand). |

| Cache | Default | What it does |
| --- | --- | --- |
| `--cache-path <directory>` | `the tool's directory in the user cache directory` | The facts cache's root directory. |
| `--no-cache` |  | Do not read or write the facts cache. |

### Choosing among them

- **Paths.** Pass the source directories (`Sources`), or `.` for a whole repository: project files found there tell the
  tool the platforms and the test targets. Leave out more with `--exclude-path` (`--exclude-path /Generated/`).
- **Regions.** Only production code is in scope by default: previews, debug-only code, tests, mocks, generated files and
  scripts are recognized and kept out. `--include-regions test` brings tests in; `all` brings everything, and
  `--exclude-regions` takes some back.
- **`--define`.** Accepted for the shared surface; deadwood reads every `#if` clause and ignores it (below).
- **Output in CI.** `--format sarif` for code scanning, `--relative-to .` so paths do not carry the runner's checkout,
  `--strict` so warnings fail as well as errors, `--baseline` once a backlog is accepted (`--write-baseline` writes one).
  `--report-new-since` reads the base branch's baseline and marks what is new outside `--only`.
- **`--only` / `--only-from`.** Report findings only in the files a change touched while still analyzing the whole
  corpus, since a finding can depend on another file: `git diff --name-only origin/main | deadwood analyze . --only-from -`.
- **`--rules`.** Run a subset of the rules (`deadwood rules` lists them), to adopt the gate one rule at a time.
- **Cache.** Results are cached per file content in the user cache directory. `--no-cache` where the cache would not
  survive anyway (a fresh CI runner); `--cache-path` to keep it inside a directory your CI caches.
- **Stderr.** `--quiet` for errors only, `--verbose` for every path of a note and why a capability was or was not used,
  `--timings` for the time of each phase.

## Commands

## `deadwood analyze`

Analyze Swift files or directories (default: current directory).

`deadwood analyze [<options>] [<paths> ...]`

Shared groups: Input (`--config`, `--exclude-path`, `--include-regions`, `--exclude-regions`, `--define`, `--only`, `--only-from`), Output (`--format`, `--relative-to`, `--strict`, `--baseline`, `--write-baseline`, `--report-new-since`, `--verbose`, `--quiet`, `--timings`), Rules (`--rules`), Cache (`--cache-path`, `--no-cache`) ([shared options](#shared-options)).

| Index Store | Default | What it does |
| --- | --- | --- |
| `--index-store` |  | Use the compiler's index store (macOS), discovered for the project. |
| `--index-store-path <path>` |  | The index store to use; implies --index-store. |
| `--index-store-build` |  | Build the project for an index store when none is found; implies --index-store. |
| `--identity <mode>` | `syntactic` | How calls and type names are resolved: `syntactic` (default: only where the source proves it) or `index` (from the index store, required; implies `--index-store` and exits 78 without one). |

| Experimental | Default | What it does |
| --- | --- | --- |
| `--experimental-embeddings <kind>` |  | Use embeddings to rank findings by similarity (rank) or to adjust their confidence (confidence). (values: rank, confidence) |
| `--embedding-bundle <path>` |  | A Core ML model bundle for --experimental-embeddings. |

| Options | Default | What it does |
| --- | --- | --- |
| `--production` |  | Production mode: declarations reachable only through tests get the referenced-only-by-tests rule. |
| `--minimum-confidence <minimum-confidence>` |  | Report only findings at or above this confidence (low, medium, high, certain). Findings without a confidence are always reported. (values: certain, high, medium, low) |


## `deadwood rules`

List every rule, or explain one: `rules <id>` prints its rationale and fix.

`deadwood rules [<rule>]`

| Arguments | Default | What it does |
| --- | --- | --- |
| `<rule>` |  | Rule id to explain in full; omit to list all rules. |



## Choosing the deadwood-specific options

- **`--production`** splits out declarations that only tests reach (`referenced-only-by-tests`): code kept alive by a
  test, never by the product. Turn it on for a codebase whose tests are in the analyzed paths; the `testsGlob` setting
  decides which files are tests ([production mode](getting-started.md#production-mode)).
- **`--minimum-confidence`** hides findings below a level. Confidence follows effective visibility (private is
  `high`, internal `medium`, public `low`, since code outside the analyzed files may use it) and drops for a
  dynamic-reference risk (the name in a string literal, an NSObject subclass member); `certain` is a proven dead branch
  ([confidence model](rules.md#confidence-model)). A cleanup can start at `high` and widen; a library's public API
  stays `low` unless its clients are analyzed too.
- **`--index-store`** (macOS) reads the compiler's index store: uses resolved by the compiler (overloads, protocol
  witnesses, cross-module references) replace the syntactic guesses, so far fewer `medium`/`low` findings. Needs a
  build; `--index-store-build` builds when none is found ([index store](index-store.md)).
- **`--define`** has no effect in deadwood, which reads the code of every `#if` clause (a declaration used only under
  one condition is still used); it says so on stderr.
- **`--experimental-embeddings confidence`** adds an anomaly score to each finding's note; `rank` has no effect in
  deadwood and says so ([embeddings](embeddings.md)).
