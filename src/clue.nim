# Clue - An alternative package manager for Nim development
#
# (c) 2026 George Lemon | MIT License
#          Made by Humans from OpenPeeps
#          https://github.com/openpeeps/clue

when isMainModule:
  # Stdlib-only CLI (no kapsis), modeled on tim's `src/tim.nim` CLI.
  import std/[os, strutils, net, tables]
  import clue/cli/cliutils
  import clue/commands/[manager, build, docs, doctor,
              deploy, upgrade, bump, nimscript, init,
              sources, dbcheck, publish, choosenim]

  const validBackends = ["c", "cpp", "objc", "js"]
  const validDeployTypes = ["bin", "static"]

  proc printShortHelp() =
    echo grey("clue " & clueVersion & " - A DFS package manager for Nim development") & "\n"
    echo grey("MIT License | Made by Humans from OpenPeeps\n  https://github.com/openpeeps/clue")
    echo ""
    echo "usage: clue <command> [args] [options]"
    echo ""
    echo label("Package Management:")
    echo "  build [file]              " & grey("Build the current package or a single module")
    echo "  bump [pkg|version] [ver]  " & grey("Bump version in .nimble or a dep constraint")
    echo "  check [file]              " & grey("Check the project for syntax and semantics")
    echo "  develop                   " & grey("Editable install for live library discovery")
    echo "  dump [pkg]                " & grey("Dump package info in JSON format")
    echo "  init [name]               " & grey("Initialize a new nimble project")
    echo "  install [pkg]             " & grey("Install a package (or local); --depsOnly installs deps only")
    echo "  test [files]              " & grey("Compile and run test modules in tests/")
    echo "  update [pkg]              " & grey("Upgrade a package and its dependencies")
    echo "  uninstall <pkg>           " & grey("Uninstall a package")
    echo "  versions <pkg>            " & grey("List available versions")
    echo "  prune                     " & grey("Remove orphaned packages")
    echo "  publish                   " & grey("Publish the current package to nim-lang/packages")
    echo ""
    echo label("Directories:")
    echo "  source add <name> <url>   " & grey("Add a registry source")
    echo "  source fetch [name]       " & grey("Fetch packages.json for a source (or all)")
    echo "  source list               " & grey("List configured sources")
    echo "  source remove <name>      " & grey("Remove a registry source")
    echo ""
    echo label("Environment Management:")
    echo "  choosenim [ver]           " & grey("Install/activate a prebuilt Nim SDK; no arg lists installed")
    echo "  venv                      " & grey("Manage virtual environments for Nim projects")
    echo ""
    echo label("Deployment:")
    echo "  deploy init               " & grey("Scaffold clue.deploy.yaml")
    echo "  deploy dir                " & grey("Sync a directory profile (static sites)")
    echo "  deploy web                " & grey("Deploy the web target over rsync/ssh")
    echo ""
    echo label("Documentation:")
    echo "  docs gen <pkg>            " & grey("Build documentation for an installed package")
    echo "  docs open <pkg>           " & grey("Serve local docs over HTTP (default port 11000)")
    echo ""
    echo label("Code Quality & Maintenance:")
    echo "  doctor                    " & grey("Analyze code quality with nimalyzer")
    echo "  task [taskName]           " & grey("List or run nimscript tasks")
    echo "  dbcheck [query]           " & grey("REPL for clue database (read-only SELECT)")
    echo "  upgrade                   " & grey("Self-update clue from GitHub releases")
    echo ""
    echo label("options:")
    echo "  -h, --help                " & grey("show this help")
    echo "  -v, --version             " & grey("show version")
    echo ""
    echo grey("Run `clue -h` to show flags, `clue <command> -h` for command details.")

  proc printFullHelp() =
    echo grey("clue " & clueVersion & " - A DFS package manager for Nim development") & "\n"
    echo grey("MIT License | Made by Humans from OpenPeeps\n  https://github.com/openpeeps/clue")
    echo ""
    echo "usage: clue <command> [args] [options]"
    echo ""
    echo label("Package Management:")
    echo "  build [file]              " & grey("Build the current package or a single module")
    echo "    --release               " & grey("release build (-d:release --opt:size)")
    echo "    --debug                 " & grey("debug build (--debugger:native)")
    echo "    --features:<s>          " & grey("comma-separated root features")
    echo "    --verbose               " & grey("verbose output")
    echo "    --out:<dir>, -o:<dir>   " & grey("output dir")
    echo "    --useNimony             " & grey("build with nimony instead of nim")
    echo "    -b:<c|cpp|objc|js>      " & grey("backend (default: c)")
    echo "  bump [pkgOrVersion] [version]  " & grey("Bump version in .nimble or a dep constraint")
    echo "    --level:<s>             " & grey("major|minor|patch (default: patch)")
    echo "  check [file]              " & grey("Check the project for syntax and semantics")
    echo "    --features:<s>          " & grey("comma-separated root features")
    echo "    --useNimony             " & grey("check with nimony")
    echo "  develop                   " & grey("Editable install for live library discovery")
    echo "  dump [pkg]                " & grey("Dump package info in JSON format")
    echo "    --refresh               " & grey("re-read versions from remote")
    echo "  init [name]               " & grey("Initialize a new nimble project")
    echo "    -Y, --yes               " & grey("non-interactive, defaults")
    echo "  install [pkg]             " & grey("Install a package (or local); --depsOnly installs deps only")
    echo "    --refresh               " & grey("force registry refresh")
    echo "    --features:<s>          " & grey("features to resolve with")
    echo "    --verbose               " & grey("print dependency tree")
    echo "    --build                 " & grey("also build binaries")
    echo "    --debug                 " & grey("debug build")
    echo "    --source:<s>            " & grey("only consider this source")
    echo "    --depsOnly              " & grey("install only dependencies")
    echo "    --useNimony             " & grey("use nimony toolchain")
    echo "    -b:<c|cpp|objc|js>      " & grey("backend (default: c)")
    echo "  test [files]              " & grey("Compile and run test modules in tests/")
    echo "    --parallel              " & grey("run on a worker pool")
    echo "    --useNimony             " & grey("run tests with nimony")
    echo "    -b:<c|cpp|objc|js>      " & grey("backend (default: c)")
    echo "  update [pkg]              " & grey("Upgrade a package and its dependencies")
    echo "    --verbose               " & grey("verbose output")
    echo "  uninstall <pkg>           " & grey("Uninstall a package (@version optional)")
    echo "  versions <pkg>            " & grey("List available versions")
    echo "    --refresh               " & grey("re-read versions from remote")
    echo "  prune                     " & grey("Remove orphaned packages")
    echo "  publish                   " & grey("Publish the current package to nim-lang/packages")
    echo "    --tags:<s>              " & grey("comma/space separated tags")
    echo "    --web:<url>             " & grey("package website URL")
    echo "    --dry-run               " & grey("no network, git, or secret changes")
    echo "    --yes, -Y               " & grey("skip confirmation prompts")
    echo ""
    echo label("Directories:")
    echo "  source add <name> <url>   " & grey("Add a registry source")
    echo "  source fetch [name]       " & grey("Fetch packages.json for a source (or all)")
    echo "  source list               " & grey("List configured sources")
    echo "  source remove <name>      " & grey("Remove a registry source")
    echo ""
    echo label("Environment Management:")
    echo "  choosenim [version]  " & grey("Install/activate a prebuilt Nim SDK; no arg lists installed")
    echo "    no arg                  " & grey("list installed Nim toolchains (* = active)")
    echo "    <version>               " & grey("download prebuilt, install to ~/.clue/toolchains, activate")
    echo "  venv --nim:<version>      " & grey("Manage virtual environments for Nim projects")
    echo ""
    echo label("Deployment:")
    echo "  deploy init               " & grey("Scaffold clue.deploy.yaml")
    echo "    --type:<bin|static>     " & grey("template kind (default: bin)")
    echo "    --yes                   " & grey("skip prompts where possible")
    echo "    --force                 " & grey("overwrite existing config")
    echo "  deploy dir                " & grey("Sync a directory profile (static sites)")
    echo "    --dry-run               " & grey("print without syncing")
    echo "    --yes                   " & grey("skip confirmation")
    echo "    --verbose               " & grey("print rsync command")
    echo "    --config:<f>            " & grey("config path (default: auto-find)")
    echo "    --key:<f>               " & grey("ssh key override")
    echo "    --profile:<s>           " & grey("profile name (default: production)")
    echo "  deploy web                " & grey("Deploy the web target over rsync/ssh")
    echo "    --dry-run               " & grey("print without deploying")
    echo "    --yes                   " & grey("skip confirmation")
    echo "    --verbose               " & grey("verbose output")
    echo "    --config:<f>            " & grey("config path")
    echo "    --key:<f>               " & grey("ssh key override")
    echo "    --profile:<s>           " & grey("profile name (default: production)")
    echo "    --status                " & grey("only show systemd status")
    echo ""
    echo label("Documentation:")
    echo "  docs gen <pkg>            " & grey("Build documentation for an installed package")
    echo "  docs open <pkg> [--port:<n>]  " & grey("Serve local docs over HTTP (default port 11000)")
    echo ""
    echo label("Code Quality & Maintenance:")
    echo "  doctor                    " & grey("Analyze code quality with nimalyzer")
    echo "  task [taskName]           " & grey("List or run nimscript tasks")
    echo "  dbcheck [query] [--json]  " & grey("REPL for clue database (read-only SELECT)")
    echo "  dbcheck versions [query] [--json]  " & grey("REPL for versions database (read-only SELECT)")
    echo "  upgrade                   " & grey("Self-update clue from GitHub releases")
    echo ""
    echo label("options:")
    echo "  -h, --help                " & grey("show this help")
    echo "  -v, --version             " & grey("show version")

  proc printCommandHelp(cmd, sub: string) =
    let full = if sub.len > 0: cmd & " " & sub else: cmd
    case full
    of "build":
      echo label("clue build") & " - Build the current package or a single module"
      echo ""
      echo "usage: clue build [file] [options]"
      echo "       clue build foo.nim -o:bin/foo --release"
      echo ""
      echo label("args:")
      echo "  [file]                  " & grey("optional Nim module; without it builds .nimble bins")
      echo ""
      echo label("options:")
      echo "  --release               " & grey("release build (-d:release --opt:size)")
      echo "  --debug                 " & grey("debug build (--debugger:native, nim only)")
      echo "  --features:<s>          " & grey("comma-separated root features, plus implicit dev")
      echo "  --verbose               " & grey("print compile commands and dep paths")
      echo "  --out:<dir>, -o:<dir>   " & grey("output dir (default: bin/ or --out file for modules)")
      echo "  --useNimony             " & grey("compile with nimony instead of nim")
      echo "  -b:<c|cpp|objc|js>      " & grey("backend (default: c)")
      echo "  extra nim flags         " & grey("any unknown --flag is forwarded to nim (e.g. --passC, --mm)")
      echo ""
      echo label("examples:")
      echo "  clue build"
      echo "  clue build --release --verbose"
      echo "  clue build src/main.nim -o:bin/main -b:cpp"
    of "bump":
      echo label("clue bump") & " - Bump the version in .nimble or a dep constraint"
      echo ""
      echo "usage: clue bump [--level:<major|minor|patch>]"
      echo "       clue bump 1.2.3"
      echo "       clue bump <dep> [--level:<lvl>]"
      echo "       clue bump <dep> <version>"
      echo "       clue bump nim 2.2.0"
      echo ""
      echo label("args:")
      echo "  [pkgOrVersion]          " & grey("self version (semver) or a root dependency name")
      echo "  [version]               " & grey("explicit version for a dependency")
      echo ""
      echo label("options:")
      echo "  --level:<s>             " & grey("major|minor|patch (default: patch)")
      echo ""
      echo label("examples:")
      echo "  clue bump --level:patch"
      echo "  clue bump --level:minor"
      echo "  clue bump 1.1.1"
      echo "  clue bump mypkg --level:major"
    of "check":
      echo label("clue check") & " - Check the project for syntax and semantics"
      echo ""
      echo "usage: clue check [file] [--features:<s>] [--useNimony]"
      echo ""
      echo label("args:")
      echo "  [file]                  " & grey("single file; default: every .nimble bin")
      echo ""
      echo label("options:")
      echo "  --features:<s>          " & grey("comma-separated root features")
      echo "  --useNimony             " & grey("check with nimony")
      echo "  --verbose               " & grey("show compiler output (nim check quirk: only with --verbose)")
      echo ""
      echo label("examples:")
      echo "  clue check"
      echo "  clue check src/main.nim"
    of "develop":
      echo label("clue develop") & " - Editable install for live library discovery"
      echo ""
      echo "usage: clue develop"
      echo ""
      echo grey("Links the current directory into the local source so dependents")
      echo grey("resolve it live. No flags.")
    of "dump":
      echo label("clue dump") & " - Dump package info in JSON format"
      echo ""
      echo "usage: clue dump [pkg] [--refresh]"
      echo ""
      echo label("args:")
      echo "  [pkg]                   " & grey("registry package; empty dumps cwd .nimble")
      echo ""
      echo label("options:")
      echo "  --refresh               " & grey("re-read versions from remote instead of cache")
      echo ""
      echo label("examples:")
      echo "  clue dump"
      echo "  clue dump semver --refresh"
    of "init":
      echo label("clue init") & " - Initialize a new nimble project"
      echo ""
      echo "usage: clue init [name] [-Y]"
      echo ""
      echo label("args:")
      echo "  [name]                  " & grey("scaffold into ./<name>/; empty uses cwd (must be empty)")
      echo ""
      echo label("options:")
      echo "  -Y, --yes               " & grey("non-interactive: library defaults (git author, 0.1.0, MIT)")
      echo ""
      echo label("examples:")
      echo "  clue init -Y"
      echo "  clue init mypkg -Y"
    of "install":
      echo label("clue install") & " - Install a package from the registry (or local)"
      echo ""
      echo "usage: clue install [pkg] [options]"
      echo "       clue install semver"
      echo "       clue install semver@1.2.3"
      echo "       clue install https://github.com/user/repo[#ref]"
      echo "       clue install gh:user/repo"
      echo "       clue install               (installs cwd project)"
      echo ""
      echo label("args:")
      echo "  [pkg]                   " & grey("name, name@ref, URL[#ref], or forge alias; empty = cwd")
      echo ""
      echo label("options:")
      echo "  --refresh               " & grey("force registry refresh")
      echo "  --features:<s>          " & grey("comma-separated features")
      echo "  --verbose               " & grey("print dependency tree")
      echo "  --build                 " & grey("also build binaries (default: no build)")
      echo "  --debug                 " & grey("debug build (with --build)")
      echo "  --source:<s>            " & grey("only consider this source")
      echo "  --depsOnly              " & grey("install only dependencies, never the package itself")
      echo "  --useNimony             " & grey("use nimony toolchain")
      echo "  -b:<c|cpp|objc|js>      " & grey("backend (default: c)")
      echo ""
      echo label("examples:")
      echo "  clue install semver --verbose"
      echo "  clue install --depsOnly"
      echo "  clue install --build --release (via extras: --passC etc. forwarded)"
    of "test":
      echo label("clue test") & " - Compile and run test modules in tests/"
      echo ""
      echo "usage: clue test [files] [--parallel] [--useNimony] [-b:<backend>]"
      echo "       clue test sometest"
      echo "       clue test \"one, two\""
      echo ""
      echo label("args:")
      echo "  [files]                 " & grey("optional comma-separated filter (name, name.nim, tests/name)")
      echo ""
      echo label("options:")
      echo "  --parallel              " & grey("run on a worker pool, verdicts only")
      echo "  --useNimony             " & grey("compile tests with nimony")
      echo "  -b:<c|cpp|objc|js>      " & grey("backend (default: c)")
      echo "  --verbose is forwarded  " & grey("custom task test reads nim flags via extras")
      echo ""
      echo label("examples:")
      echo "  clue test"
      echo "  clue test --parallel"
      echo "  clue test mytest -b:cpp"
    of "update":
      echo label("clue update") & " - Upgrade a package and its dependencies"
      echo ""
      echo "usage: clue update [pkg] [--verbose]"
      echo ""
      echo label("args:")
      echo "  [pkg]                   " & grey("single package; empty = cwd project deps, else everything")
      echo ""
      echo label("options:")
      echo "  --verbose               " & grey("verbose output")
      echo ""
      echo label("examples:")
      echo "  clue update"
      echo "  clue update semver --verbose"
    of "uninstall":
      echo label("clue uninstall") & " - Uninstall a package"
      echo ""
      echo "usage: clue uninstall <pkg>[@version]"
      echo ""
      echo label("args:")
      echo "  <pkg>                   " & grey("required; @version narrows to one version")
      echo ""
      echo label("examples:")
      echo "  clue uninstall semver"
      echo "  clue uninstall semver@1.2.3"
    of "versions":
      echo label("clue versions") & " - List available versions"
      echo ""
      echo "usage: clue versions <pkg> [--refresh]"
      echo ""
      echo label("args:")
      echo "  <pkg>                   " & grey("required package name")
      echo ""
      echo label("options:")
      echo "  --refresh               " & grey("re-read versions from remote")
    of "prune":
      echo label("clue prune") & " - Remove orphaned packages"
      echo ""
      echo "usage: clue prune"
    of "publish":
      echo label("clue publish") & " - Publish the current package to nim-lang/packages"
      echo ""
      echo "usage: clue publish [--tags:<s>] [--web:<url>] [--dry-run] [--yes]"
      echo ""
      echo label("options:")
      echo "  --tags:<s>              " & grey("comma/space separated tags (prompted if missing)")
      echo "  --web:<url>             " & grey("website URL (default: repo URL)")
      echo "  --dry-run               " & grey("no network, git, or secret changes")
      echo "  --yes, -Y               " & grey("skip confirmation prompts")
      echo ""
      echo label("auth:")
      echo "  Uses NIMBLE_GITHUB_API_TOKEN or ~/.nimble/github_api_token."
      echo ""
      echo label("examples:")
      echo "  clue publish --dry-run"
      echo "  clue publish --tags:\"web library\" --yes"
    of "source", "source add":
      echo label("clue source") & " - Manage package registry sources"
      echo ""
      echo "usage: clue source add <name> <url>"
      echo "       clue source fetch [name]"
      echo "       clue source list"
      echo "       clue source remove <name>"
      echo "       (dot form also works: clue source.add ...)"
      echo ""
      echo label("examples:")
      echo "  clue source list"
      echo "  clue source add myreg https://example.com/packages.json"
      echo "  clue source fetch myreg"
    of "source fetch":
      echo label("clue source fetch") & " - Fetch packages.json for a source (or all)"
      echo ""
      echo "usage: clue source fetch [name]"
    of "source list":
      echo label("clue source list") & " - List configured sources"
      echo ""
      echo "usage: clue source list"
    of "source remove":
      echo label("clue source remove") & " - Remove a registry source"
      echo ""
      echo "usage: clue source remove <name>"
    of "choosenim":
      echo label("clue choosenim") & " - Install and activate prebuilt Nim SDKs"
      echo ""
      echo "usage: clue choosenim               (list installed, * = active)"
      echo "       clue choosenim <version>     (download, install, activate)"
      echo ""
      echo label("args:")
      echo "  [version]               " & grey("exact semver, e.g. 2.4.4 (leading v optional)")
      echo ""
      echo grey("Toolchains live in ~/.clue/toolchains/nim-<ver>/; downloads")
      echo grey("come from nimbase/nim-prebuilts (SHA-256 verified). Only the")
      echo grey("newest few releases are kept upstream, so older versions may")
      echo grey("not be available. choosenim-installed toolchains still work")
      echo grey("via venv and the resolveNimBin fallback.")
      echo ""
      echo label("examples:")
      echo "  clue choosenim"
      echo "  clue choosenim 2.4.4"
    of "venv":
      echo label("clue venv") & " - Manage virtual environments for Nim projects"
      echo ""
      echo "usage: clue venv --nim:<version>"
      echo ""
      echo label("options:")
      echo "  --nim:<version>         " & grey("required; installed via clue choosenim or choosenim")
      echo ""
      echo label("examples:")
      echo "  clue venv --nim:2.2.0"
      echo "  source .env/activate"
    of "deploy", "deploy init":
      echo label("clue deploy init") & " - Scaffold clue.deploy.yaml"
      echo ""
      echo "usage: clue deploy init [--type:<bin|static>] [--yes] [--force]"
      echo ""
      echo label("options:")
      echo "  --type:<bin|static>     " & grey("template kind (default: bin)")
      echo "  --yes                   " & grey("skip prompts where possible")
      echo "  --force                 " & grey("overwrite existing config")
    of "deploy dir":
      echo label("clue deploy dir") & " - Sync a directory profile (static sites)"
      echo ""
      echo "usage: clue deploy dir [--dry-run] [--yes] [--verbose] [--config:<f>] [--key:<f>] [--profile:<s>]"
      echo ""
      echo label("options:")
      echo "  --dry-run               " & grey("print without syncing")
      echo "  --yes                   " & grey("skip confirmation")
      echo "  --verbose               " & grey("print rsync command")
      echo "  --config:<f>            " & grey("config path (default: auto-find)")
      echo "  --key:<f>               " & grey("ssh key override")
      echo "  --profile:<s>           " & grey("profile name (default: production)")
    of "deploy web":
      echo label("clue deploy web") & " - Deploy the web target over rsync/ssh"
      echo ""
      echo "usage: clue deploy web [--dry-run] [--yes] [--verbose] [--config:<f>] [--key:<f>] [--profile:<s>] [--status]"
      echo ""
      echo label("options:")
      echo "  --dry-run               " & grey("print without deploying")
      echo "  --yes                   " & grey("skip confirmation")
      echo "  --verbose               " & grey("verbose output")
      echo "  --config:<f>            " & grey("config path")
      echo "  --key:<f>               " & grey("ssh key override")
      echo "  --profile:<s>           " & grey("profile name (default: production)")
      echo "  --status                " & grey("only show systemd status")
    of "docs", "docs gen":
      echo label("clue docs gen") & " - Build documentation for an installed package"
      echo ""
      echo "usage: clue docs gen <pkg>"
      echo "       (dot form: clue docs.gen <pkg>)"
    of "docs open":
      echo label("clue docs open") & " - Serve local docs over HTTP"
      echo ""
      echo "usage: clue docs open <pkg> [--port:<n>]"
      echo ""
      echo label("options:")
      echo "  --port:<n>              " & grey("port (default: 11000)")
    of "doctor":
      echo label("clue doctor") & " - Analyze code quality with nimalyzer"
      echo ""
      echo "usage: clue doctor"
      echo ""
      echo grey("Generates .nimalyzer.cfg on first run, then runs nimalyzer.")
    of "task":
      echo label("clue task") & " - List or run nimscript tasks"
      echo ""
      echo "usage: clue task [taskName]"
      echo "       clue task test"
      echo ""
      echo label("args:")
      echo "  [taskName]              " & grey("empty lists tasks; otherwise runs it with hooks")
    of "dbcheck":
      echo label("clue dbcheck") & " - Inspect clue database with read-only SQL"
      echo ""
      echo "usage: clue dbcheck [query] [--json]"
      echo "       clue dbcheck versions [query] [--json]"
      echo "       clue dbcheck               (enters REPL)"
      echo ""
      echo label("args:")
      echo "  [query]                 " & grey("optional SELECT; without it enters REPL (.help, .tables, .quit)")
      echo ""
      echo label("options:")
      echo "  --json                  " & grey("JSON output instead of text table")
      echo ""
      echo label("examples:")
      echo "  clue dbcheck \"SELECT * FROM packages LIMIT 5;\""
      echo "  clue dbcheck versions \"SELECT * FROM versions LIMIT 5;\" --json"
    of "dbcheck versions":
      echo label("clue dbcheck versions") & " - REPL for versions database (read-only SELECT)"
      echo ""
      echo "usage: clue dbcheck versions [query] [--json]"
    of "upgrade":
      echo label("clue upgrade") & " - Self-update clue from GitHub releases"
      echo ""
      echo "usage: clue upgrade"
    else:
      echo errPrefix() & " unknown command: " & full
      printShortHelp()

  proc splitFlagTok(tok: string): tuple[name, val: string, hasSep: bool] =
    let c = tok.find(':')
    let e = tok.find('=')
    var sep = -1
    if c >= 0 and e >= 0: sep = min(c, e)
    elif c >= 0: sep = c
    elif e >= 0: sep = e
    if sep >= 0:
      (tok[0 ..< sep], tok[sep + 1 .. ^1], true)
    else:
      (tok, "", false)

  proc main(): int =
    let raw = commandLineParams()
    var positionals: seq[string] = @[]
    var boolFlags = initTable[string, bool]()
    var strFlags = initTable[string, string]()
    extras = @[]

    const boolLongs = ["help", "version", "release", "debug", "verbose",
      "usenimony", "use-nimony", "refresh", "build", "depsonly", "deps-only",
      "parallel", "dry-run", "yes", "force", "status", "json"]
    const strLongs = ["features", "out", "level", "source", "tags", "web",
      "nim", "config", "key", "profile", "type", "port"]
    const boolShorts = ['h', 'v', 'Y']
    const strShorts = ['b', 'o']

    proc normLong(n: string): string =
      # normalize aliases to canonical keys used in Values (n is lowercased)
      case n
      of "use-nimony", "usenimony": "--useNimony"
      of "deps-only", "depsonly": "--depsOnly"
      of "dry-run": "--dry-run"
      of "help", "h": "--help"
      of "version", "v": "--version"
      of "yes", "Y": "--yes"
      of "release": "--release"
      of "debug": "--debug"
      of "verbose": "--verbose"
      of "refresh": "--refresh"
      of "build": "--build"
      of "parallel": "--parallel"
      of "force": "--force"
      of "status": "--status"
      of "json": "--json"
      of "features": "--features"
      of "out": "--out"
      of "level": "--level"
      of "source": "--source"
      of "tags": "--tags"
      of "web": "--web"
      of "nim": "--nim"
      of "config": "--config"
      of "key": "--key"
      of "profile": "--profile"
      of "type": "--type"
      of "port": "--port"
      else: "--" & n

    var i = 0
    var endOfFlags = false
    while i < raw.len:
      let tok = raw[i]
      if endOfFlags:
        positionals.add(tok)
        inc i
        continue
      if tok == "--":
        endOfFlags = true
        inc i
        continue
      if tok.len >= 3 and tok[0] == '-' and tok[1] == '-':
        let body = tok[2 .. ^1]
        let (name, val, hasSep) = splitFlagTok(body)
        let lname = name.toLowerAscii()
        if lname in boolLongs:
          let key = normLong(lname)
          boolFlags[key] = true
          if hasSep and val.len > 0:
            # bool with explicit value: --verbose:false etc.
            case val.toLowerAscii()
            of "", "true", "1", "yes", "y", "on": boolFlags[key] = true
            of "false", "0", "no", "n", "off": boolFlags.del(key)
            else: boolFlags[key] = true
          inc i
          continue
        elif lname in strLongs:
          var v = val
          if not hasSep or v.len == 0:
            if i + 1 < raw.len and not raw[i+1].startsWith("-"):
              v = raw[i+1]
              inc i
          strFlags[normLong(lname)] = v
          inc i
          continue
        else:
          # unknown long -> extras (forward to nim)
          extras.add(tok)
          # also consume space-separated value? e.g. --passC -I/x is two tokens;
          # the value token will be picked up as positional otherwise. Keep it
          # as extras too if it looks like a value.
          if not hasSep and i + 1 < raw.len and not raw[i+1].startsWith("-"):
            # conservative: only swallow when the flag name looks like a nim flag
            extras.add(raw[i+1])
            inc i
          inc i
          continue
      elif tok.len >= 2 and tok[0] == '-' and tok != "-":
        # short cluster or short with value
        let rest = tok[1 .. ^1]
        # exact bool shorts
        if rest.len == 1 and rest[0] in boolShorts:
          case rest[0]
          of 'h': boolFlags["--help"] = true
          of 'v': boolFlags["--version"] = true
          of 'Y': boolFlags["-Y"] = true
          else: discard
          inc i
          continue
        # -b / -o with value forms: -b:cpp, -b=cpp, -b cpp, -bcpp
        if rest.len >= 1 and rest[0] in strShorts:
          let key = "-" & $rest[0]
          var v = ""
          if rest.len > 1:
            var tail = rest[1 .. ^1]
            if tail[0] == ':' or tail[0] == '=':
              tail = tail[1 .. ^1]
            v = tail
          if v.len == 0:
            if i + 1 < raw.len and not raw[i+1].startsWith("-"):
              v = raw[i+1]
              inc i
          strFlags[key] = v
          inc i
          continue
        # unknown short (e.g. -d:release for nim) -> extras verbatim
        extras.add(tok)
        inc i
        continue
      else:
        positionals.add(tok)
        inc i

    proc hasFlag(k: string): bool =
      if boolFlags.hasKey(k): return true
      if strFlags.hasKey(k): return true
      false

    proc getStrFlag(k: string): string =
      if strFlags.hasKey(k): strFlags[k] else: ""

    let showHelp = boolFlags.hasKey("--help")
    let showVersion = boolFlags.hasKey("--version")

    if showVersion and positionals.len == 0:
      echo clueVersion
      return 0

    # `clue help [cmd]` alias
    if positionals.len > 0 and positionals[0].toLowerAscii == "help":
      if positionals.len == 1:
        if showHelp: printFullHelp() else: printShortHelp()
        return 0
      var hcmd = positionals[1].toLowerAscii()
      var hsub = ""
      if "." in hcmd:
        let parts = hcmd.split(".", 1)
        hcmd = parts[0]
        hsub = parts[1]
      elif positionals.len > 2 and not positionals[2].startsWith("-"):
        hsub = positionals[2].toLowerAscii()
      printCommandHelp(hcmd, hsub)
      return 0

    # normalize dot notation: source.add -> source + add
    var cmd = ""
    var sub = ""
    var args: seq[string] = @[]
    if positionals.len > 0:
      var first = positionals[0]
      if "." in first:
        let parts = first.split(".", 1)
        cmd = parts[0].toLowerAscii()
        let rest = parts[1].toLowerAscii()
        # dbcheck.versions, docs.gen, source.add, deploy.init ...
        sub = rest
        args = positionals[1 .. ^1]
      else:
        cmd = first.toLowerAscii()
        # space form subcommand?
        if cmd in ["source", "deploy", "docs", "dbcheck"] and
            positionals.len > 1 and
            not positionals[1].startsWith("-"):
          let cand = positionals[1].toLowerAscii()
          let validSubs: seq[string] = case cmd
            of "source": @["add", "fetch", "list", "remove"]
            of "deploy": @["init", "dir", "web"]
            of "docs": @["gen", "open"]
            of "dbcheck": @["versions"]
            else: @[]
          if cand in validSubs:
            sub = cand
            args = if positionals.len > 2: positionals[2 .. ^1] else: @[]
          else:
            args = positionals[1 .. ^1]
        else:
          args = if positionals.len > 1: positionals[1 .. ^1] else: @[]

    if showVersion and cmd.len > 0:
      echo clueVersion
      return 0

    if cmd.len == 0:
      if showHelp:
        printFullHelp()
      else:
        printShortHelp()
      return 0

    if showHelp:
      printCommandHelp(cmd, sub)
      return 0

    if cmd in ["version", "--version", "-v"]:
      echo clueVersion
      return 0

    proc need(n: int, what: string): bool =
      if args.len < n:
        echo errPrefix() & " " & cmd &
          (if sub.len > 0: " " & sub else: "") & " needs " & what
        printCommandHelp(cmd, sub)
        return false
      true

    proc rejectExtra(maxn: int): bool =
      if args.len > maxn:
        echo errPrefix() & " unexpected positional argument: " & args[^1]
        return false
      true

    proc mkValues(): Values =
      result = newValues()
      for k, v in boolFlags:
        # map --yes to -Y as well for publish/init compat
        result.setBool(k)
        if k == "--yes":
          result.setBool("-Y")
      for k, v in strFlags:
        if k == "-b" or k == "--type":
          result.setAny(k, v)
        elif k == "--port":
          try:
            result.setPort(k, Port(v.strip().parseInt()))
          except ValueError:
            echo errPrefix() & " invalid --port: " & v
            quit(1)
        else:
          result.setStr(k, v)
      # -Y alias -> --yes
      if boolFlags.hasKey("-Y"):
        result.setBool("-Y")
        result.setBool("--yes")

    proc checkBackend(b: string) =
      if b.len > 0 and b notin validBackends:
        echo errPrefix() & " invalid backend '" & b & "'. Expected one of: " &
          validBackends.join(", ")
        quit(1)

    proc checkDeployType(t: string) =
      if t.len > 0 and t notin validDeployTypes:
        echo errPrefix() & " invalid --type '" & t & "'. Expected one of: " &
          validDeployTypes.join(", ")
        quit(1)

    # normalize --use-nimony alias already mapped; warn helper handles backend
    case cmd
    of "build":
      if not rejectExtra(1): return 1
      let v = mkValues()
      if args.len == 1: v.setStr("file", args[0])
      checkBackend(getStrFlag("-b"))
      if hasFlag("--verbose") and getStrFlag("--verbose").len > 0:
        discard # bool with value already normalized
      buildCommand(v)
    of "bump":
      if args.len > 2:
        echo errPrefix() & " unexpected positional argument: " & args[^1]
        return 1
      let v = mkValues()
      if args.len >= 1: v.setStr("pkgOrVersion", args[0])
      if args.len >= 2: v.setStr("version", args[1])
      bumpCommand(v)
    of "check":
      if not rejectExtra(1): return 1
      let v = mkValues()
      if args.len == 1: v.setStr("file", args[0])
      checkCommand(v)
    of "develop":
      if not rejectExtra(0): return 1
      developCommand(mkValues())
    of "dump":
      if not rejectExtra(1): return 1
      let v = mkValues()
      if args.len == 1: v.setStr("pkg", args[0])
      dumpCommand(v)
    of "init":
      if not rejectExtra(1): return 1
      let v = mkValues()
      if args.len == 1: v.setStr("name", args[0])
      initCommand(v)
    of "install":
      if not rejectExtra(1): return 1
      let v = mkValues()
      if args.len == 1: v.setStr("pkg", args[0])
      checkBackend(getStrFlag("-b"))
      installCommand(v)
    of "test":
      if not rejectExtra(1): return 1
      let v = mkValues()
      if args.len == 1: v.setStr("files", args[0])
      checkBackend(getStrFlag("-b"))
      testCommand(v)
    of "update":
      if not rejectExtra(1): return 1
      let v = mkValues()
      if args.len == 1: v.setStr("pkg", args[0])
      updateCommand(v)
    of "uninstall":
      if not need(1, "a package name"): return 1
      if not rejectExtra(1): return 1
      let v = mkValues()
      v.setStr("pkg", args[0])
      uninstallCommand(v)
    of "versions":
      if not need(1, "a package name"): return 1
      if not rejectExtra(1): return 1
      let v = mkValues()
      v.setStr("pkg", args[0])
      versionsCommand(v)
    of "prune":
      if not rejectExtra(0): return 1
      pruneCommand(mkValues())
    of "publish":
      if not rejectExtra(0): return 1
      publishCommand(mkValues())
    of "source":
      let s = sub.toLowerAscii()
      if s == "" or s notin ["add", "fetch", "list", "remove"]:
        if s.len > 0:
          echo errPrefix() & " unknown source subcommand: " & s
        printCommandHelp("source", "")
        return 1
      case s
      of "add":
        if args.len != 2:
          echo errPrefix() & " source add needs <name> <url>"
          printCommandHelp("source", "add")
          return 1
        let v = newValues()
        v.setStr("name", args[0])
        v.setStr("url", args[1])
        sourceAddCommand(v)
      of "fetch":
        if args.len > 1:
          echo errPrefix() & " unexpected positional argument: " & args[^1]
          return 1
        let v = newValues()
        if args.len == 1: v.setStr("name", args[0])
        sourceFetchCommand(v)
      of "list":
        if args.len > 0:
          echo errPrefix() & " unexpected positional argument: " & args[^1]
          return 1
        sourceListCommand(newValues())
      of "remove":
        if args.len != 1:
          echo errPrefix() & " source remove needs <name>"
          printCommandHelp("source", "remove")
          return 1
        let v = newValues()
        v.setStr("name", args[0])
        sourceRemoveCommand(v)
      else: return 1
    of "choosenim":
      if not rejectExtra(1): return 1
      let v = newValues()
      if args.len == 1: v.setStr("version", args[0])
      choosenimCommand(v)
    of "venv":
      if args.len > 0:
        echo errPrefix() & " unexpected positional argument: " & args[^1]
        return 1
      let nimVer = getStrFlag("--nim")
      if nimVer.len == 0:
        echo errPrefix() & " venv needs --nim:<version>"
        printCommandHelp("venv", "")
        return 1
      let v = newValues()
      v.setStr("--nim", nimVer)
      venvCommand(v)
    of "deploy":
      let s = sub.toLowerAscii()
      if s == "" or s notin ["init", "dir", "web"]:
        if s.len > 0:
          echo errPrefix() & " unknown deploy subcommand: " & s
        printCommandHelp("deploy", "")
        return 1
      let v = mkValues()
      checkDeployType(getStrFlag("--type"))
      case s
      of "init": deployInitCommand(v)
      of "dir": deployDirCommand(v)
      of "web": deployWebCommand(v)
      else: return 1
    of "docs":
      let s = sub.toLowerAscii()
      if s == "" or s notin ["gen", "open"]:
        if s.len > 0:
          echo errPrefix() & " unknown docs subcommand: " & s
        printCommandHelp("docs", "")
        return 1
      case s
      of "gen":
        if args.len != 1:
          echo errPrefix() & " docs gen needs <pkg>"
          printCommandHelp("docs", "gen")
          return 1
        let v = newValues()
        v.setStr("pkg", args[0])
        docsGenCommand(v)
      of "open":
        if args.len != 1:
          echo errPrefix() & " docs open needs <pkg>"
          printCommandHelp("docs", "open")
          return 1
        let v = mkValues()
        v.setStr("pkg", args[0])
        docsOpenCommand(v)
      else: return 1
    of "doctor":
      if not rejectExtra(0): return 1
      doctorCommand(mkValues())
    of "task":
      if not rejectExtra(1): return 1
      let v = mkValues()
      if args.len == 1: v.setStr("taskName", args[0])
      taskCommand(v)
    of "dbcheck":
      let s = sub.toLowerAscii()
      if s != "" and s != "versions":
        echo errPrefix() & " unknown dbcheck subcommand: " & s
        printCommandHelp("dbcheck", "")
        return 1
      let v = mkValues()
      # query may contain spaces: join remaining args (collectQuery also
      # handles raw tail, but Values path covers the common quoted case)
      if args.len > 0:
        # don't clobber an explicit --json-looking token; manual parse already
        # split flags out, so args here are pure positionals
        v.setStr("query", args.join(" "))
      if s == "versions":
        dbcheckVersionsCommand(v)
      else:
        dbcheckCommand(v)
    of "upgrade":
      if not rejectExtra(0): return 1
      upgradeCommand(mkValues())
    else:
      echo errPrefix() & " unknown command: " & cmd
      printShortHelp()
      return 1
    0

  quit(main())
