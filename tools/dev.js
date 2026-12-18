#!/usr/bin/env node
// Cross-platform entry for the shell tooling: `npm run pck`, `npm run native`.
//   node tools/dev.js pck                  # tools/build_pck.sh (needs the assets-prod submodule)
//   node tools/dev.js native [target...]   # godot-cpp checkout + scons; targets default to debug and release
// GODOT_BIN names the Godot executable for `pck` (default: `godot` on PATH).
const { spawnSync } = require("child_process");
const fs = require("fs");
const path = require("path");

const ROOT = path.resolve(__dirname, "..");
const isWin = process.platform === "win32";

function fail(msg) {
  console.error(`error: ${msg}`);
  process.exit(1);
}

// On Windows a bare `bash` may be the WSL launcher, which cannot see C:\ paths the same way;
// prefer the bash that ships with Git for Windows.
function findBash() {
  if (!isWin) return "bash";
  const git = spawnSync("where", ["git"], { encoding: "utf8" });
  const first = (git.stdout || "").split(/\r?\n/).find(Boolean);
  if (first) {
    const gitRoot = path.resolve(path.dirname(first), "..");
    for (const rel of ["bin/bash.exe", "../bin/bash.exe"]) {
      const candidate = path.resolve(gitRoot, rel);
      if (fs.existsSync(candidate)) return candidate;
    }
  }
  fail("Git Bash not found; install Git for Windows (https://git-scm.com).");
}

function run(cmd, args, opts = {}) {
  const r = spawnSync(cmd, args, { stdio: "inherit", cwd: ROOT, ...opts });
  if (r.error) fail(`${cmd}: ${r.error.message}`);
  if (r.status !== 0) process.exit(r.status || 1);
}

function has(cmd, args = ["--version"]) {
  const r = spawnSync(cmd, args, { stdio: "ignore", shell: isWin });
  return !r.error && r.status === 0;
}

function pck() {
  if (!fs.existsSync(path.join(ROOT, "assets-prod", "manifest.json"))) {
    fail("assets-prod is empty. Run: git lfs install && git submodule update --init assets-prod");
  }
  if (!process.env.GODOT_BIN && !has("godot")) {
    fail("set GODOT_BIN to your Godot 4.7 executable (or put `godot` on PATH).");
  }
  run(findBash(), ["tools/build_pck.sh"]);
}

function native(targets) {
  const platform = isWin ? "windows" : process.platform === "darwin" ? "macos" : "linux";
  const scons = has("scons") ? ["scons"] : has("python", ["-m", "SCons", "--version"]) ? ["python", "-m", "SCons"] : null;
  if (!scons) fail("scons not found. Install it with: pip install scons");
  if (isWin && !has("cl", []) && !has("g++")) {
    console.warn("warning: no C++ compiler on PATH. Run from a 'x64 Native Tools Command Prompt' (Visual Studio Build Tools) or install MinGW-w64.");
  }
  run(findBash(), ["tools/fetch_godot_cpp.sh"]);
  const list = targets.length ? targets : ["template_debug", "template_release"];
  for (const t of list) {
    run(scons[0], [...scons.slice(1), `platform=${platform}`, `target=${t}`], { cwd: path.join(ROOT, "native"), shell: isWin });
  }
}

const [cmd, ...rest] = process.argv.slice(2);
if (cmd === "pck") pck();
else if (cmd === "native") native(rest);
else fail("usage: node tools/dev.js pck | native [template_debug|template_release]");
