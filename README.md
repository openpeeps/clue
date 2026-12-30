<p align="center">
  An alternative package manager for Nim development
</p>

<p align="center">
  <code>nimble install clue</code>
</p>

<p align="center">
  <a href="https://openpeeps.github.io/clue/">API reference</a><br>
  <img src="https://github.com/openpeeps/clue/workflows/test/badge.svg" alt="Github Actions">  <img src="https://github.com/openpeeps/clue/workflows/docs/badge.svg" alt="Github Actions">
</p>

### Why Clue?
Clue is an alternative to `nimble` — a friendly development tool for installing, building
and documenting Nim packages, resolving tricky dependencies, and managing
per-version toolchains with virtual environments when `nimble` just doesn't cut it.

## 😍 Key Features
- Package management: cached version discovery, transitive dependency resolution, feature flags, SSH installs and orphan pruning
- Build: the current package from its nimble file (`--release`, `--debug`, `--features`), or a bare module (`clue build foo.nim`) with every installed package on the import path
- Opt-in binary builds: `clue install <pkg> --build` compiles a package's binaries (and those of its dependencies) into `~/.clue/bin`; release by default, never done implicitly since building runs the package's code
- Develop mode: `clue develop` links the current package into `~/.clue/develop` for live library discovery (`import pkg/<name>` resolves against your working tree, never copied, never deleted)
- Local installs: `clue install` inside a package directory copies it into the local registry
- Install / uninstall / dump / versions / prune with a local package registry
- Nim SDK management (`choosenim`): install/activate prebuilt Nim toolchains into `~/.clue/toolchains` (choosenim installs under `~/.choosenim` are also honored)
- Virtual environments (`venv`) for per-version Nim toolchains
- Supports flags forwarding (`-d:xxx`, `--features`, `--mm:arc`, `--passL`, etc.) to Nim compiler
- Local documentation: build and browse versioned `nim doc` output right from the command line

> [!NOTE]
> Clue used to be the home for generating native extensions, C wrappers and
> OpenAPI 3.x clients. That codebase now lives in
> [nimbase](https://github.com/nimbase/nimbase) and ships as the `nimbase`
> package. Clue stays focused on making local package management a joy.

## Usage

Installed binaries land in `~/.clue/bin` (add it to your `PATH` once). Develop-mode
packages live as symlinks under `~/.clue/develop`; clue will never delete anything
outside `~/.clue/packages`.

Command reference (`clue -h`):
```text
clue 0.3.13 - A DFS package manager for Nim development

MIT License | Made by Humans from OpenPeeps
  https://github.com/openpeeps/clue

usage: clue <command> [args] [options]

Package Management:
  build [file]              Build the current package or a single module
  bump [pkg|version] [ver]  Bump version in .nimble or a dep constraint
  check [file]              Check the project for syntax and semantics
  develop                   Editable install for live library discovery
  dump [pkg]                Dump package info in JSON format
  init [name]               Initialize a new nimble project
  install [pkg]             Install a package (or local); --depsOnly installs deps only
  test [files]              Compile and run test modules in tests/
  update [pkg]              Upgrade a package and its dependencies
  uninstall <pkg>           Uninstall a package
  versions <pkg>            List available versions
  prune                     Remove orphaned packages
  publish                   Publish the current package to nim-lang/packages

Directories:
  source add <name> <url>   Add a registry source
  source fetch [name]       Fetch packages.json for a source (or all)
  source list               List configured sources
  source remove <name>      Remove a registry source

Environment Management:
  choosenim [ver]           Install/activate a prebuilt Nim SDK; no arg lists installed
  venv                      Manage virtual environments for Nim projects

Deployment:
  deploy init               Scaffold clue.deploy.yaml
  deploy dir                Sync a directory profile (static sites)
  deploy web                Deploy the web target over rsync/ssh

Documentation:
  docs gen <pkg>            Build documentation for an installed package
  docs open <pkg>           Serve local docs over HTTP (default port 11000)

Code Quality & Maintenance:
  doctor                    Analyze code quality with nimalyzer
  task [taskName]           List or run nimscript tasks
  dbcheck [query]           REPL for clue database (read-only SELECT)
  upgrade                   Self-update clue from GitHub releases

options:
  -h, --help                show this help
  -v, --version             show version

Run `clue -h` to show flags, `clue <command> -h` for command details.
```

### Package Management

```sh
# Build the current package from its nimble file
clue build
clue build --release
clue build --features:ssl,jwt

# Build a single module with all installed packages on the import path
clue build mymodule.nim

# Install / uninstall packages from the registry
clue install spry
clue install spry@1.2.0
clue install ssl#master
clue install https://github.com/user/repo
clue install --build        # build the current dir's package into the registry
clue install spry --build   # install, then compile its binaries to ~/.clue/bin
clue uninstall spry

# Develop mode: link the current package for live library discovery
# (never copies source; uninstalling only removes the entry, never your files)
clue develop

# Inspect the registry
clue dump spry
clue dump spry --refresh    # also re-read versions
clue versions spry --refresh
clue prune
```

### Environment Management
```sh
# List installed Nim toolchains (* = active), or install + activate one
clue choosenim
clue choosenim 2.4.4

# Create a virtual environment pinned to a specific Nim version
clue venv --nim:2.2.0

source .env/activate     # or: source .env/deactivate
```

### Documentation
```sh
# Build documentation for an installed package (latest version by default)
clue docs.gen spry
clue docs.gen spry@1.2.0

# Serve local docs over HTTP (default port 11000, opens the browser)
clue docs.open spry
clue docs.open spry --port:8080
```

### GitHub Actions

Run clue in CI with the reusable workflows from
[nimbase/setup-nim-action](https://github.com/nimbase/setup-nim-action).
The `*_clue.yml` variants preinstall clue and use `clue install` /
`clue test` / `clue build --release` under the hood.

```yaml
# .github/workflows/test.yml — test on Linux, Windows and macOS
name: test
on: [push, pull_request]
jobs:
  test:
    uses: nimbase/setup-nim-action/.github/workflows/test_clue.yml@main
    # with:
    #   nim-version: '2.2.10'
    #   os: '[{"os":"ubuntu-latest"},{"os":"windows-latest"}]'
```

```yaml
# .github/workflows/release.yml — build per OS/arch and attach to a GitHub release
name: release
on:
  push:
    tags: ['*.*.*']
jobs:
  release:
    permissions:
      contents: write
    uses: nimbase/setup-nim-action/.github/workflows/release_clue.yml@main
    with:
      app-name: myapp # binary name; built with `clue build --release`
```

See the [action's README](https://github.com/nimbase/setup-nim-action) for
all inputs (Nim version, OS matrix, `~/.clue` caching, docs to Pages).

### Supported Constraint Operators

| Operator | Meaning | Example |
|----------|---------|---------|
| `*` | any version | `requires "pkg *"` |
| `=` or `==` | exact match | `requires "pkg = 1.2.3"` |
| `>=` | greater or equal | `requires "pkg >= 1.2.0"` |
| `>` | strictly greater | `requires "pkg > 1.2.0"` |
| `<=` | less or equal | `requires "pkg <= 2.0.0"` |
| `<` | strictly less | `requires "pkg < 2.0.0"` |
| `^` | caret (compatible) | `requires "pkg ^ 1.2.0"` → `>=1.2.0 <2.0.0` |
| `~` or `~>` | tilde (approx) | `requires "pkg ~> 1.2.0"` → `>=1.2.0 <1.3.0` |

> [!NOTE]
> **Version resolution** — Clue resolves dependencies with a lazy, depth-first
> search (no SAT solver): constraints declared closest to the root are *hard*,
> deeper ones are *soft* tie-breakers ("nearest wins"), dependencies are only
> expanded for versions actually explored, and failed choices backtrack
> chronologically (bounded by a probe limit) until a satisfiable set is found,
> or a clear conflict error is raised.

## Documentation Builder
Clue offers a local documentation generator built on top of the built-in Nim
`doc` system. Because most of the time package authors focus on writing code and
don't provide an easy way to access documentation for their packages, Clue lets
you build & serve docs for any clue-installed package right from the terminal.

- Versioned `nim doc` output stored under `~/.clue/docs/<pkg>/<version>`
- Auto-generated overview page for everything you've documented
- `clue docs.open <pkg>` serves the latest build over a minimal in-memory HTTP
  server (stdlib only) at `http://127.0.0.1:11000/`, opening it in your browser
- Optional `--port` to override the default port


## Deployment

See [docs/deploy.md](docs/deploy.md) for the full reference:
`deploy.init` scaffolding, the `clue.deploy.yaml` keys and defaults,
`deploy.dir` directory sync and `deploy.web` remote deploys, with a
worked example.


### Tell your LLM about Clue

Save the block below as a skill file — e.g. `~/.config/opencode/skills/nim-clue/SKILL.md`
for OpenCode, `CLAUDE.md` or `.cursor/rules/clue.mdc` for other agents, and
your LLM assistant will automatically prefer `clue build`, `clue test`, and
`clue install` over raw `nim c` / `nimble` commands when working on Nim projects.

```md
---
name: nim-clue
description: Use when working on Nim projects (.nim files, .nimble files) — build, test, install packages, and manage the environment with the `clue` package manager instead of nimble or raw `nim c`.
---

# Nim development with clue

## Core rule

In Nim projects, use `clue` as the primary toolchain wrapper. Do NOT use raw
`nim c`, `nimble build`, or `nimble install` unless the user explicitly asks.

Why: clue's depth-first search resolves per-package compiler configuration,
including native C dependencies and header paths (e.g., a package shipping
`spf.h`), which plain `nim c` misses outside the package's own build context.
A build that fails with `fatal error: 'xyz.h' file not found` under `nim c`
usually succeeds under `clue build`.

## Command reference

Full reference (`clue -h`): build 0.3.1. Every flag below mirrors that output.

### Package management
- `clue build <?file:string>` — Build the current package or a single module.
  Default way to compile. Binaries land in `bin/` (or the nimble `binDir`);
  redirect with `--out:<path>` / `-o:<path>`. Resolved deps are cached in
  `clue.lock` and reused on the next build (auto re-resolved when stale).
  - `--release:bool` / `--debug:bool` — optimization mode
  - `--features:string` — enable nimble features
  - `--verbose:bool` — verbose output
  - `--useNimony:bool` — compile with the Nimony toolchain (`nimony c`,
    the Nim 3 compiler) instead of `nim`. Only the `c` backend maps cleanly;
    nim-only flags (`--colors`, `--debugger:native`) are dropped and nimble
    `requires nim` constraints are demoted to warnings.
  - `-b:c|cpp|objc|js` — target backend
  - Example: `clue build src/meowmail.nim --out:bin/meowmail`
- `clue bump <?pkgOrVersion:string> <?version:string>` — Bump version in the
  current `.nimble` file, or a root dependency's constraint
  (`clue bump 1.3.0`, `clue bump nim 2.2.0` with `--level:major|minor|patch`).
- `clue check <?file:string>` — Check project for syntax and semantics
  (`--features:string`, `--useNimony:bool` to check with the Nimony toolchain).
- `clue develop` — Editable install for live library discovery (symlink under
  `~/.clue/develop`, never copied).
- `clue dump <?pkg:string>` — Dump package info in JSON format
  (`--refresh:bool` re-reads versions).
- `clue init <?name:string> -Y:bool` — Initialize a new nimble project in the
  current directory (`-Y` non-interactive defaults).
- `clue install <?pkg:string>` — Install from registry or local path/URL
  (`pkg@version`, `pkg#branch`, `https://...`). Flags: `--refresh:bool`,
  `--features:string`, `--verbose:bool`, `--build:bool`, `--debug:bool`,
  `--source:string`, `--depsOnly:bool` (install only the dependency closure,
  never the package itself), `--useNimony:bool` (build with the Nimony
  toolchain when `--build` is set), `-b:c|cpp|objc|js`. Registry caches older than
  24h are re-fetched automatically before resolving (failures only warn).
- `clue test <?files:string>` — Compile and run test modules in `tests/`
  (optional comma-separated filter, e.g. `clue test "foo, bar"`)
  (`-b:c|cpp|objc|js`, `--parallel:bool`, `--useNimony:bool` to compile and
  run the modules with the Nimony toolchain). `--parallel` runs the modules on a
  worker pool sized to the CPU count and reports only the verdict per test
  (`Success: <name>` / `Error: <name>`) as each one lands. Use it when the
  tests are independent and the interleaved output is not useful.
- `clue update <?pkg:string>` — Upgrade a package and its dependencies
  (`--verbose:bool`).
- `clue uninstall <pkg:string>` — Remove a package.
- `clue versions <pkg:string>` — List available versions (`--refresh:bool`).
- `clue prune` — Remove orphaned packages.
- `clue publish` — Publish the current package to nim-lang/packages (forks the
  index, appends the entry, opens a PR).
  - `--tags:string` — comma/space-separated tags for `packages.json`
  - `--web:string` — homepage URL (defaults to the repo URL)
  - `--dry-run:bool` — print the entry, touch nothing
  - `--yes:bool` / `-Y` — skip the confirmation prompt

### Directories (registry sources)
- `clue source.add <name:string> <url:string>` — Add a registry source.
- `clue source.fetch <?name:string>` — Fetch `packages.json` for a source (or all).
- `clue source.list` — List configured sources.
- `clue source.remove <name:string>` — Remove a registry source.

### Environment
- `clue choosenim` — List installed Nim toolchains (`*` = active).
- `clue choosenim <version>` — Download, install and activate a prebuilt Nim
  SDK from nimbase/nim-prebuilts into `~/.clue/toolchains`.
- `clue venv --nim:<version>` — Manage virtual environments for Nim projects
  (isolated Nim toolchains per project; clue and choosenim installs both work).

### Code quality & maintenance
- `clue doctor` — Analyze code quality with nimalyzer (lint-style checks).
- `clue task <?taskName:string>` — List or run nimscript tasks declared in the
  current `.nimble` file (no arg = list tasks).
- Nimble hooks (`before install:`, `after install:`, `before build:`,
  `after build:`) run per package actually installed or built, deps included,
  with the package dir as working directory. `before` runs in the checked-out
  source (install) or working tree (build); `after` runs in the installed
  version dir (install) after the copy. A failing `before` hook aborts;
  `after` hooks still run after a failed build, and their failure fails the
  command. Hooks always run through nimscript (`nim e`), even under
  `--useNimony`.
- `clue dbcheck <?query:string>` — REPL for the clue database, read-only
  SELECT (`--json:bool` for JSON output).
- `clue dbcheck.versions <?query:string>` — REPL for the versions database,
  read-only SELECT (`--json:bool`).
- `clue upgrade` — Self-update clue from GitHub releases.

### Documentation
- `clue docs.gen <pkg:string>` — Build documentation for an installed package.
- `clue docs.open <pkg:string>` — Serve local docs over HTTP (default port
  11000, override with `--port:port`).

### Deployment
- `clue deploy.init` — Scaffold `clue.deploy.yaml` (`--type:any[bin,static]`,
  `--yes:bool`, `--force:bool`).
- `clue deploy.dir` — Sync a directory profile (`from` to `to`, local
  path or remote over ssh); supports `--dry-run:bool`, `--yes:bool`,
  `--verbose:bool`, `--config:string`, `--key:string`, `--profile:string`.
- `clue deploy.web` — Deploy web target over rsync/ssh (systemd-managed);
  supports `--dry-run:bool`, `--yes:bool`, `--verbose:bool`, `--config:string`,
  `--key:string`, `--profile:string`, `--status:bool`.

Full reference with a worked example: [docs/deploy.md](docs/deploy.md).

## Agent recipes

- Build a binary: `clue build src/<main>.nim` (add `--release` for production)
- Run the test suite: `clue test` (add `--parallel` to run the tests on a
  worker pool, printing one verdict per test)
- Add a dependency: `clue install <pkg>` (then `import pkg/<name>` in code)
- Editable dev: `clue develop` then `import pkg/<name>` resolves to working tree
- Registry source: `clue source.add myfork https://.../packages.json` then
  `clue install pkg --source:myfork` or `clue source.fetch`
- Build failure mentioning a missing `.h` file: retry with `clue build` before
  touching include paths manually

### Official repo
When the user asks for more details about Clue (e.g., features, usage, contributing), fetch and read the full README before answering:
https://raw.githubusercontent.com/openpeeps/clue/refs/heads/main/README.md
```

## Roadmap
- [ ] Docs — LLM integration for RAG over your local documentation
- [ ] Docs — generate a local search index for command-line discovery

### ❤ Contributions & Support
- 🐛 Found a bug? [Create a new Issue](https://github.com/openpeeps/clue/issues)
- 👋 Wanna help? [Fork it!](https://github.com/openpeeps/clue/fork)

### 🎩 License
Clue | MIT license. [Made by humans from OpenPeeps](https://github.com/openpeeps).<br>
Copyright OpenPeeps & Contributors &mdash; All rights reserved.
