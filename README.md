# Rust Build

![Latest Release](https://img.shields.io/github/v/release/p6m-actions/rust-build?style=flat-square&label=Latest%20Release&color=blue)

## Description

## Usage

## Inputs

## Outputs

## Examples
## Design

The action's behavior is specified in [Build](docs/design/build.md): the commands it runs for the
format check, lint, tests and build, and how it computes its output. Where this README and the
design document disagree, the design document is the specification.

## Development

The action's bash logic is `scripts/rust-build.sh`, one phase per bash step of `action.yml`. Its
proofs in `proofs/` run it with a fake `cargo` on `PATH`, using
[Prova](https://github.com/prova-rs/prova), so nothing is built.

Each normative statement in the design document carries a `<!-- claim: id -->` anchor, and each
proof names the claims it proves with `covers`. The design documents are declared as Prova's spec
source in `.prova/prova.toml`, which links the documents, the claims, and the proofs into one chain.

From the repository root, use the following commands:

- Run the proofs: `prova`
- List claims that no proof covers: `prova owed`
- List proofs that no claim backs: `prova specs backfill`

Listing the built binaries uses GNU `find`, as the ubuntu runners have; on macOS that proof skips
locally and runs in CI.

When you change the action's behavior, update the design document first, then the proof that
covers the claim, then the script. The `Proofs` workflow runs the proofs on every pull request.
