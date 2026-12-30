-- Proofs for scripts/rust-build.sh and the steps in action.yml that run it.
--
-- Each proof runs one phase of the script in a scratch directory with a fake `cargo` (and a fake
-- `cross`, for a command that isn't cargo) first on PATH. The fakes record every command they're
-- given, one argument per field, and fail when the proof asks them to.
--
-- BUILD_SCRIPT points the suite at another copy of the script (to see a proof go red against
-- another version of it).

local SCRIPT = os.getenv("BUILD_SCRIPT") or (prova.root .. "/scripts/rust-build.sh")
local D = "docs/design/build.md#"

-- The fake tool. Each call appends one line to $FAKE_LOG: the tool's name and its arguments
-- joined by the unit separator (\31), so an argument with spaces or quotes stays one field.
-- FAKE_FAIL=<subcommand> makes that subcommand exit 101, as cargo does when it fails.
local function fake(name)
  return table.concat({
    "#!/usr/bin/env bash",
    "( IFS=$'\\037'; printf '%s\\n' \"" .. name .. "$IFS$*\" ) >> \"$FAKE_LOG\"",
    "for a in \"$@\"; do [ \"$a\" = \"${FAKE_FAIL:-}\" ] && exit 101; done",
    "exit 0",
  }, "\n") .. "\n"
end

local function lines(s)
  local out = {}
  for l in (s or ""):gmatch("[^\n]+") do out[#out + 1] = l end
  return out
end

local function split(s, sep)
  local out = {}
  for field in (s .. sep):gmatch("(.-)" .. sep) do out[#out + 1] = field end
  return out
end

local function joined(list) return table.concat(list, " ") end

-- A scratch project with the fake tools on PATH.
local function world(t)
  local root = t:tempdir("world")
  local w = { root = root, dir = root .. "/project", bin = root .. "/bin", log = root .. "/tools.log" }
  fs.mkdir(w.dir)
  fs.mkdir(w.bin)
  for _, name in ipairs({ "cargo", "cross" }) do
    fs.write(w.bin .. "/" .. name, fake(name))
    shell.run({ "chmod", "+x", w.bin .. "/" .. name }, { check = true })
  end
  fs.write(w.log, "")

  -- Run one phase. env: INPUT_*, JOB_STATUS and FAKE_* overrides.
  function w.run(phase, env)
    local output = root .. "/github_output"
    fs.write(output, "")
    local e = {
      PATH = w.bin .. ":" .. (os.getenv("PATH") or "/usr/bin:/bin"),
      GITHUB_OUTPUT = output,
      FAKE_LOG = w.log,
    }
    for k, v in pairs(env or {}) do e[k] = v end
    local r = shell.run({ "bash", SCRIPT, phase }, { cwd = w.dir, env = e, merge_stderr = true, timeout = "30s" })
    return { code = r.code, log = r.stdout, output = fs.read(output) }
  end

  -- Every command so far, each a list: the tool, then its arguments.
  function w.calls()
    local out = {}
    for _, l in ipairs(lines(fs.read(w.log))) do out[#out + 1] = split(l, "\31") end
    return out
  end

  -- Run one phase and return the single command it ran: its words.
  function w.argv(phase, env)
    local before = #w.calls()
    local r = w.run(phase, env)
    t:expect(r.code, phase .. " exit code (log:\n" .. r.log .. ")"):equals(0)
    local calls = w.calls()
    t:expect(#calls - before, phase .. " runs one command"):equals(1)
    return calls[#calls] or {}
  end

  -- The same, joined.
  function w.command(phase, env) return joined(w.argv(phase, env)) end

  return w
end

local function opts(covers)
  return { requires = { "bash" }, covers = covers }
end

-- The text of the step in action.yml whose `- name:` is `name`, up to the next step.
local function step(action, name)
  local s = action:find("    - name: " .. name, 1, true)
  if not s then return "" end
  local e = action:find("\n    %- name:", s + 1) or action:find("\n# Define the branding", s + 1) or #action
  return action:sub(s, e)
end

-- ── the steps ────────────────────────────────────────────────────────────────────────────────

prova.test("action.yml runs each phase, in order, under its condition", opts({ D .. "steps-wired" }), function(t)
  local action = fs.read(prova.root .. "/action.yml")
  local names = {}
  for name in action:gmatch("\n    %- name: ([^\n]+)") do names[#names + 1] = name end
  t:expect(names):equals({
    "Format Check", "Lint", "Test", "Archive code coverage results", "Build", "List Built Binaries",
    "Set build status",
  })
  local order = {}
  for phase in action:gmatch('scripts/rust%-build%.sh" (%a+)') do order[#order + 1] = phase end
  t:expect(joined(order)):equals("format lint test build binaries status")

  for run in action:gmatch("run: ([^\n]+)") do
    t:expect(run, "a run line interpolates an expression"):never():contains("${{")
  end

  local FEATURES = {
    "INPUT_WORKSPACE: ${{ inputs.workspace }}", "INPUT_ALL_FEATURES: ${{ inputs.all-features }}",
    "INPUT_NO_DEFAULT_FEATURES: ${{ inputs.no-default-features }}", "INPUT_FEATURES: ${{ inputs.features }}",
  }
  local function with(list, ...)
    local out = { ... }
    for _, v in ipairs(list) do out[#out + 1] = v end
    return out
  end
  for _, case in ipairs({
    { name = "Format Check", cond = "if: inputs.run-format-check == 'true'",
      env = { "INPUT_WORKSPACE: ${{ inputs.workspace }}", "INPUT_FORMAT_COMMAND: ${{ inputs.format-command }}",
        "INPUT_FORMAT_ARGS: ${{ inputs.format-args }}" } },
    { name = "Lint", cond = "if: inputs.run-lint == 'true'",
      env = with(FEATURES, "INPUT_LINT_COMMAND: ${{ inputs.lint-command }}", "INPUT_LINT_ARGS: ${{ inputs.lint-args }}") },
    { name = "Test", cond = "if: inputs.run-test == 'true'",
      env = with(FEATURES, "INPUT_TEST_COMMAND: ${{ inputs.test-command }}", "INPUT_TEST_ARGS: ${{ inputs.test-args }}") },
    { name = "Build", cond = "if: inputs.run-build == 'true'",
      env = with(FEATURES, "INPUT_BUILD_COMMAND: ${{ inputs.build-command }}", "INPUT_BUILD_ARGS: ${{ inputs.build-args }}") },
    { name = "List Built Binaries", cond = "if: inputs.run-build == 'true' && success()",
      env = { "INPUT_BUILD_ARGS: ${{ inputs.build-args }}" } },
  }) do
    local b = step(action, case.name)
    t:expect(b, case.name .. " condition"):contains(case.cond)
    t:expect(b, case.name .. " runs in working-directory"):contains("working-directory: ${{ inputs.working-directory }}")
    for _, var in ipairs(case.env) do
      t:expect(b, case.name .. " passes " .. var):contains(var)
    end
  end

  local status = step(action, "Set build status")
  t:expect(status):contains("id: build-status")
  t:expect(status):contains("if: always()")
  t:expect(status):contains("JOB_STATUS: ${{ job.status }}")
  t:expect(action):contains("value: ${{ steps.build-status.outputs.status }}")

  local archive = step(action, "Archive code coverage results")
  t:expect(archive):contains("if: inputs.archive-coverage == 'true' && inputs.run-test == 'true'")
end)

prova.test("the coverage upload sends working-directory/coverage-path", opts({ D .. "coverage-upload" }), function(t)
  local archive = step(fs.read(prova.root .. "/action.yml"), "Archive code coverage results")
  t:expect(archive):contains("uses: actions/upload-artifact@v6")
  t:expect(archive):contains("name: test-coverage-report")
  t:expect(archive):contains("path: ${{ inputs.working-directory }}/${{ inputs.coverage-path }}")
end)

-- ── the commands ─────────────────────────────────────────────────────────────────────────────

prova.test("the format check: cargo fmt -- --check, --all for a workspace", opts({ D .. "format-command" }), function(t)
  local w = world(t)
  local defaults = { INPUT_WORKSPACE = "false", INPUT_FORMAT_COMMAND = "cargo fmt", INPUT_FORMAT_ARGS = "-- --check" }
  t:expect(w.command("format", defaults)):equals("cargo fmt -- --check")
  t:expect(w.command("format", {})):equals("cargo fmt -- --check")
  t:expect(w.command("format", { INPUT_WORKSPACE = "true" })):equals("cargo fmt --all -- --check")
  -- Only a command that starts with `cargo fmt` takes --all.
  t:expect(w.command("format", { INPUT_WORKSPACE = "true", INPUT_FORMAT_COMMAND = "cargo +nightly fmt" }))
    :equals("cargo +nightly fmt -- --check")
  -- The format check takes no feature flags.
  t:expect(w.command("format", { INPUT_ALL_FEATURES = "true", INPUT_FEATURES = "x" })):equals("cargo fmt -- --check")
end)

prova.test("the lint: cargo clippy, workspace and features before the args", opts({ D .. "lint-command" }), function(t)
  local w = world(t)
  t:expect(w.command("lint", {})):equals("cargo clippy -- -D warnings")
  t:expect(w.command("lint", { INPUT_WORKSPACE = "true", INPUT_ALL_FEATURES = "true", INPUT_FEATURES = "a,b" }))
    :equals("cargo clippy --workspace --all-features --features a,b -- -D warnings")
  t:expect(w.command("lint", { INPUT_WORKSPACE = "true", INPUT_LINT_COMMAND = "cross clippy", INPUT_LINT_ARGS = "" }))
    :equals("cross clippy")
end)

prova.test("the tests: cargo test, workspace and features after the args", opts({ D .. "test-command" }), function(t)
  local w = world(t)
  t:expect(w.command("test", {})):equals("cargo test")
  t:expect(w.command("test", { INPUT_TEST_ARGS = "--lib", INPUT_WORKSPACE = "true", INPUT_NO_DEFAULT_FEATURES = "true", INPUT_FEATURES = "tls" }))
    :equals("cargo test --lib --workspace --no-default-features --features tls")
  -- After the args, even after a `--`.
  t:expect(w.command("test", { INPUT_TEST_ARGS = "-- --nocapture", INPUT_WORKSPACE = "true" }))
    :equals("cargo test -- --nocapture --workspace")
  t:expect(w.command("test", { INPUT_TEST_COMMAND = "cross test", INPUT_WORKSPACE = "true" })):equals("cross test")
end)

prova.test("the build: cargo build --release, workspace and features after the args", opts({ D .. "build-command" }), function(t)
  local w = world(t)
  t:expect(w.command("build", {})):equals("cargo build --release")
  t:expect(w.command("build", { INPUT_WORKSPACE = "true", INPUT_ALL_FEATURES = "true" }))
    :equals("cargo build --release --workspace --all-features")
  t:expect(w.command("build", { INPUT_BUILD_COMMAND = "cross build", INPUT_BUILD_ARGS = "--target x86_64-unknown-linux-musl", INPUT_WORKSPACE = "true" }))
    :equals("cross build --target x86_64-unknown-linux-musl")
end)

prova.test("all-features wins over no-default-features; features ride on any command", opts({ D .. "feature-flags" }), function(t)
  local w = world(t)
  for _, phase in ipairs({ "lint", "test", "build" }) do
    local both = w.command(phase, { INPUT_ALL_FEATURES = "true", INPUT_NO_DEFAULT_FEATURES = "true" })
    t:expect(both, phase):contains("--all-features")
    t:expect(both, phase):never():contains("--no-default-features")
    t:expect(w.command(phase, { INPUT_NO_DEFAULT_FEATURES = "true" }), phase):contains(" --no-default-features")
    local call = w.argv(phase, { INPUT_FEATURES = "a,b", INPUT_LINT_COMMAND = "cross clippy",
      INPUT_TEST_COMMAND = "cross test", INPUT_BUILD_COMMAND = "cross build" })
    t:expect(call[1], phase .. " runs the custom command"):equals("cross")
    t:expect(joined(call), phase):contains("--features a,b")
  end
end)

prova.test("inputs are split into words, never run as shell code", opts({ D .. "inputs-are-data" }), function(t)
  local w = world(t)
  local marker = w.root .. "/pwned"
  local call = w.argv("lint", { INPUT_LINT_ARGS = "-- -D \"warnings\" $(touch " .. marker .. ")" })
  t:expect(fs.exists(marker), "an input ran as shell code"):is_false()
  t:expect(call):equals({ "cargo", "clippy", "--", "-D", "\"warnings\"", "$(touch", marker .. ")" })
  local test = w.argv("test", { INPUT_TEST_ARGS = "  --lib\t--bins  " })
  t:expect(test):equals({ "cargo", "test", "--lib", "--bins" })
end)

for _, case in ipairs({
  { phase = "format", fail = "fmt", msg = "::error::Format check failed. Please run 'cargo fmt' to fix formatting." },
  { phase = "lint", fail = "clippy", msg = "::error::Linting failed. Please check the logs above for errors." },
  { phase = "test", fail = "test", msg = "::error::Tests failed. Please check the logs above for errors." },
  { phase = "build", fail = "build", msg = "::error::Build failed. Please check the logs above for errors." },
}) do
  prova.test("a failing " .. case.phase .. " is annotated and exits 1", opts({ D .. "failure-fails-the-step" }), function(t)
    local w = world(t)
    local r = w.run(case.phase, { FAKE_FAIL = case.fail })
    t:expect(r.code, "exit code"):equals(1)
    t:expect(r.log):contains(case.msg)
    t:expect(#w.calls(), "the command ran"):equals(1)
  end)
end

-- ── the binaries ─────────────────────────────────────────────────────────────────────────────

prova.test("the binaries: target/release when the build args say --release, else target/debug", opts({ D .. "binaries-listed" }), function(t)
  local w = world(t)
  fs.mkdir(w.dir .. "/target/release")
  local r = w.run("binaries", { INPUT_BUILD_ARGS = "--locked --release" })
  t:expect(r.code, r.log):equals(0)
  t:expect(r.log):contains("Built binaries in target/release:")
  t:expect(#w.calls(), "listing runs no cargo"):equals(0)

  local debug = w.run("binaries", { INPUT_BUILD_ARGS = "" })
  t:expect(debug.code, debug.log):equals(0)
  t:expect(debug.log):contains("No target directory found at target/debug")
  fs.mkdir(w.dir .. "/target/debug")
  t:expect(w.run("binaries", { INPUT_BUILD_ARGS = "--locked" }).log):contains("Built binaries in target/debug:")
end)

-- `find -executable` is GNU find's, as the ubuntu runners have; BSD find (macOS) lacks it.
prova.test("the binaries listed are the executables directly in the directory", {
  requires = { "bash", "gnu-find" }, covers = D .. "binaries-listed",
}, function(t)
  local w = world(t)
  fs.mkdir(w.dir .. "/target/release/deps")
  fs.write(w.dir .. "/target/release/app", "bin")
  fs.write(w.dir .. "/target/release/libapp.rlib", "lib")
  fs.write(w.dir .. "/target/release/deps/helper", "dep")
  shell.run({ "chmod", "+x", w.dir .. "/target/release/app", w.dir .. "/target/release/deps/helper" }, { check = true })

  local r = w.run("binaries", {})
  t:expect(r.code, r.log):equals(0)
  t:expect(r.log):contains("Built binaries in target/release:\ntarget/release/app\n")
  t:expect(r.log, "not executable"):never():contains("libapp.rlib")
  t:expect(r.log, "not directly in the directory"):never():contains("helper")
end)

-- ── the build status ─────────────────────────────────────────────────────────────────────────

for _, case in ipairs({
  { job = "success", want = "success" },
  { job = "failure", want = "failure" },
  { job = "cancelled", want = "failure" },
}) do
  prova.test("a job that is " .. case.job .. " reports " .. case.want, opts({ D .. "build-status" }), function(t)
    local w = world(t)
    local r = w.run("status", { JOB_STATUS = case.job })
    t:expect(r.code, r.log):equals(0)
    t:expect(r.output):equals("status=" .. case.want .. "\n")
  end)
end
