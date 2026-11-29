# Recipes

What to run for a given goal. Every option is described in [options](options.md); the rules in [rules](rules.md).

## Find code nothing uses

```sh
deadwood analyze .
```

Each finding names the declaration, its confidence, and why it is unused; code that only dead code uses is grouped under
it (`unused-transitively`). Pass the repository root, not only `Sources`, so tests and other targets count as users.

## Clean up safely, most certain first

```sh
deadwood analyze . --minimum-confidence high     # private and proven-dead code
deadwood analyze . --minimum-confidence medium   # then internal code
```

Delete, build, test, and run again: removing one declaration can leave its only users dead.

## Use the compiler's resolution (macOS)

```sh
swift build                                  # or an Xcode build with indexing on
deadwood analyze . --index-store             # uses resolved by the compiler
deadwood analyze . --index-store-build       # builds first when no index store is found
```

Overloads, protocol witnesses and cross-module uses are then resolved rather than guessed, so fewer findings need a
look ([index store](index-store.md)).

## Find code only tests keep alive

```sh
deadwood analyze . --production
```

Declarations reachable only from test files get `referenced-only-by-tests`. `testsGlob` in `.deadwood.json` decides which
files are tests when the defaults do not ([configuration](configuration.md)).

## Gate pull requests

```sh
git diff --name-only origin/main... -- '*.swift' > changed.txt
deadwood analyze . --only-from changed.txt --strict --format sarif --relative-to . > deadwood.sarif
```

The whole repository is analyzed (a use can be in any file); only findings in the changed files are reported. With
swift-ci, `deadwood` is in the default `quality.analyzers`.

## Adopt the gate on a codebase with dead code

```sh
deadwood analyze . --write-baseline .ci/baselines/deadwood.json   # once, committed
deadwood analyze . --baseline .ci/baselines/deadwood.json --strict
```

A declaration that is used on purpose without the compiler seeing it (reflection, a storyboard, a C caller) is accepted
where it is declared: `// @deadwood:accept unused-function -- called from Objective-C`.
