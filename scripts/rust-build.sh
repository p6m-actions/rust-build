#!/usr/bin/env bash
# The logic of p6m-actions/rust-build's bash steps, one phase per invocation:
#
#   rust-build.sh format | lint | test | build | binaries | status
#
# action.yml runs each phase as its own step, in `working-directory` (all but status). Inputs
# arrive as INPUT_* environment variables, never interpolated into the script, so an input
# containing a quote or `$(...)` is data, not code. Each command line is built as a string and run
# unquoted, so it is split into words on whitespace. Defaults are action.yml's, used only when a
# variable is unset:
#
#   INPUT_FORMAT_COMMAND, INPUT_FORMAT_ARGS   default "cargo fmt", "-- --check"
#   INPUT_LINT_COMMAND, INPUT_LINT_ARGS       default "cargo clippy", "-- -D warnings"
#   INPUT_TEST_COMMAND, INPUT_TEST_ARGS       default "cargo test", ""
#   INPUT_BUILD_COMMAND, INPUT_BUILD_ARGS     default "cargo build", "--release"
#   INPUT_WORKSPACE                           "true" for every workspace member (default "false")
#   INPUT_ALL_FEATURES                        "true" for --all-features (default "false")
#   INPUT_NO_DEFAULT_FEATURES                 "true" for --no-default-features (default "false")
#   INPUT_FEATURES                            features for --features (default "")
#   JOB_STATUS                                the job's status, for the status phase
#
# Outputs go to $GITHUB_OUTPUT. The specification is docs/design/build.md.
set -euo pipefail

workspace="${INPUT_WORKSPACE-false}"
all_features="${INPUT_ALL_FEATURES-false}"
no_default_features="${INPUT_NO_DEFAULT_FEATURES-false}"
features="${INPUT_FEATURES-}"
build_args="${INPUT_BUILD_ARGS---release}"
output="${GITHUB_OUTPUT:-/dev/null}"

phase="${1:-}"

# Append the workspace flag (for a cargo command) and the feature flags to CMD.
add_workspace_and_features() {
  # Add workspace flag if enabled
  if [[ "$workspace" == "true" && "$CMD" == cargo* ]]; then
    CMD="$CMD --workspace"
  fi

  # Add features flags
  if [[ "$all_features" == "true" ]]; then
    CMD="$CMD --all-features"
  elif [[ "$no_default_features" == "true" ]]; then
    CMD="$CMD --no-default-features"
  fi

  if [[ -n "$features" ]]; then
    CMD="$CMD --features $features"
  fi
}

case "$phase" in
  format)
    echo "::group::Running Format Check"

    CMD="${INPUT_FORMAT_COMMAND-cargo fmt}"

    # Add --all flag for workspace builds (must come before --)
    # Note: cargo fmt uses --all instead of --workspace
    if [[ "$workspace" == "true" && "$CMD" == cargo\ fmt* ]]; then
      CMD="$CMD --all"
    fi

    # Add format args (e.g., "-- --check")
    CMD="$CMD ${INPUT_FORMAT_ARGS--- --check}"

    echo "Running command: $CMD"
    $CMD || {
      echo "::error::Format check failed. Please run 'cargo fmt' to fix formatting."
      exit 1
    }
    echo "::endgroup::"
    ;;

  lint)
    echo "::group::Running Lint"

    CMD="${INPUT_LINT_COMMAND-cargo clippy}"

    # Workspace and features flags must come before --
    add_workspace_and_features

    # Add lint args last (e.g., "-- -D warnings")
    CMD="$CMD ${INPUT_LINT_ARGS--- -D warnings}"

    echo "Running command: $CMD"
    $CMD || {
      echo "::error::Linting failed. Please check the logs above for errors."
      exit 1
    }
    echo "::endgroup::"
    ;;

  test)
    echo "::group::Running Tests"

    CMD="${INPUT_TEST_COMMAND-cargo test} ${INPUT_TEST_ARGS-}"
    add_workspace_and_features

    echo "Running command: $CMD"
    $CMD || {
      echo "::error::Tests failed. Please check the logs above for errors."
      exit 1
    }
    echo "::endgroup::"
    ;;

  build)
    echo "::group::Running Build"

    CMD="${INPUT_BUILD_COMMAND-cargo build} $build_args"
    add_workspace_and_features

    echo "Running command: $CMD"
    $CMD || {
      echo "::error::Build failed. Please check the logs above for errors."
      exit 1
    }
    echo "::endgroup::"
    ;;

  binaries)
    echo "::group::Built Binaries"

    # Determine the target directory based on build args
    if [[ "$build_args" == *"--release"* ]]; then
      TARGET_DIR="target/release"
    else
      TARGET_DIR="target/debug"
    fi

    if [ -d "$TARGET_DIR" ]; then
      echo "Built binaries in $TARGET_DIR:"
      # List executable files (binaries)
      find "$TARGET_DIR" -maxdepth 1 -type f -executable 2>/dev/null || echo "No binaries found"
    else
      echo "No target directory found at $TARGET_DIR"
    fi
    echo "::endgroup::"
    ;;

  status)
    if [ "${JOB_STATUS:-}" == "success" ]; then
      echo "status=success" >> "$output"
    else
      echo "status=failure" >> "$output"
    fi
    ;;

  *)
    echo "usage: rust-build.sh format|lint|test|build|binaries|status" >&2
    exit 2
    ;;
esac
