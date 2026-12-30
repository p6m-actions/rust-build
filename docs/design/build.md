# Build

This document specifies what `rust-build` does with its inputs: the commands it runs for the
format check, lint, tests and build, and how it computes its output. The logic is
`scripts/rust-build.sh`, one phase per bash step of `action.yml`.

Each normative statement carries a `<!-- claim: id -->` anchor, proven by the proofs in
`proofs/build.prova.lua`. The proofs run the script with a fake `cargo` (and a fake `cross`, for a
command that isn't cargo) on `PATH` that records every command and fails when a proof asks it to.

One step is delegated and not proven here: `actions/upload-artifact` uploads the coverage reports.
Whether a real `cargo` builds your crate is your crate's business; these proofs pin down the
commands the action asks for.

## The steps

<!-- claim: steps-wired -->
`action.yml` runs the phases in this order: the format check when `run-format-check` is `true`,
the lint when `run-lint` is `true`, the tests when `run-test` is `true`, the coverage upload when
`archive-coverage` and `run-test` are both `true`, the build when `run-build` is `true`, then the
list of built binaries when `run-build` is `true` and every step so far succeeded. The build status
is set last, always. Every phase except the build status runs in `working-directory`. Each bash
step hands the inputs it reads to the script through `INPUT_*` environment variables and
interpolates none into its `run` line.

<!-- claim: coverage-upload -->
The coverage upload sends `WORKING_DIRECTORY/COVERAGE_PATH` as the artifact `test-coverage-report`.

## The commands

Each phase builds one command line from its `*-command` and `*-args` inputs and the workspace and
feature inputs, then runs it.

<!-- claim: format-command -->
The format check runs `FORMAT_COMMAND FORMAT_ARGS`, adding `--all` before the arguments when
`workspace` is `true` and the command starts with `cargo fmt`. Without inputs, it runs
`cargo fmt -- --check`.

<!-- claim: lint-command -->
The lint runs `LINT_COMMAND`, then `--workspace` when `workspace` is `true` and the command starts
with `cargo`, then the feature flags, then `LINT_ARGS`. Without inputs, it runs
`cargo clippy -- -D warnings`.

<!-- claim: test-command -->
The tests run `TEST_COMMAND TEST_ARGS`, then `--workspace` when `workspace` is `true` and the
command starts with `cargo`, then the feature flags. The flags come after the arguments. Without
inputs, it runs `cargo test`.

<!-- claim: build-command -->
The build runs `BUILD_COMMAND BUILD_ARGS`, then `--workspace` when `workspace` is `true` and the
command starts with `cargo`, then the feature flags. Without inputs, it runs
`cargo build --release`.

<!-- claim: feature-flags -->
The feature flags are `--all-features` when `all-features` is `true`, otherwise
`--no-default-features` when `no-default-features` is `true`, then `--features FEATURES` when
`features` is set. They're added whatever the command is.

<!-- claim: inputs-are-data -->
Every command line is split into words on whitespace. A quote or `$(...)` in an input is passed
through as text and is never run as shell code.

<!-- claim: failure-fails-the-step -->
When a command fails, the phase prints a GitHub `::error::` annotation naming what failed and
exits with status 1.

## The binaries

<!-- claim: binaries-listed -->
After the build, the action lists the executable files directly in `target/release` when
`build-args` contains `--release`, and in `target/debug` otherwise. When that directory doesn't
exist, it says so instead.

## The build status

<!-- claim: build-status -->
The `build-status` output is `success` when the job's status is `success`, and `failure`
otherwise.
