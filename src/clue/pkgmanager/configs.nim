# Clue - facade over datpkgr (app-agnostic library)
#
# (c) 2026 George Lemon | MIT License
# This file is now a thin wrapper that delegates to datpkgr.
# All filesystem is via flysystem single LocalDriver at ~/.clue,
# callbacks replace kapsis, and manifest is pluggable (.nimble for Clue).

import std/[os, osproc, strutils, options, terminal, locks, algorithm]
import pkg/boogie/stores/rdbms
import pkg/flysystem
import pkg/openparser/json
import pkg/semver
import ../cli/cliutils
import datpkgr/config as datpkgrConfig
import datpkgr/types as datpkgrTypes
import datpkgr/store as datpkgrStore
import ./nimbleparser as clueNimbleParser

export rdbms
export datpkgrTypes
export datpkgrConfig

# Global config for Clue - lazy init to avoid module init order segfault
var clueCfgImpl: DatpkgrConfig

var displayLock: Lock
displayLock.initLock()
## Serializes ALL display output (styling spans are not thread-safe):
## every clue callback below takes it, whether called from the main
## thread (log) or a malebolgia worker (fetch/clone/install starts).
## Leaf lock — display never calls back into datpkgr, so no inversion
## with datpkgr's emitLock (which is always the outer one).

proc clueLogImpl(level: LogLevel, msg: string) {.gcsafe.} =
  if msg == "":
    display("")
    return
  # indented package lines (e.g. "  semver@1.2.3") should be plain display, no Info prefix
  # color "#HEAD" suffix in blue; tree lines (with ├─/└─/│+ v) should be cyan
  if msg.len >= 2 and msg[0] == ' ' and msg[1] == ' ':
    let isCached = " (cached)" in msg or " using HEAD" in msg or " (cached" in msg or "fetched " in msg
    # tree has box chars or " v<digit>" (version) — plain " v" would misclassify "  valido@…" (v-name)
    var hasVersion = false
    var idx = 0
    while idx < msg.len - 1:
      if msg[idx] == ' ' and msg[idx+1] == 'v' and idx+2 < msg.len and msg[idx+2] in {'0'..'9'}:
        hasVersion = true
        break
      inc idx
    let isTree = not isCached and ("├─" in msg or "└─" in msg or "│" in msg or hasVersion)
    let headIdx = msg.find("#HEAD")
    if headIdx >= 0:
      let prefix = msg[0 ..< headIdx]
      let suffix = if headIdx + 5 < msg.len: msg[headIdx + 5 .. ^1] else: ""
      let baseFg = if isTree: terminal.fgCyan else: DefaultTextFg
      display(@[span(prefix, baseFg, indentSize = 0),
                span("#HEAD", terminal.fgBlue, indentSize = 0),
                span(suffix, baseFg, indentSize = 0)])
    else:
      if isTree:
        display(span(msg, terminal.fgCyan))
      else:
        # special styling for indented non-tree lines
        # 1) "  name (cached)" -> "(cached)" cyan
        let cachedIdx = msg.find(" (cached)")
        if cachedIdx >= 0:
          let prefix = msg[0 ..< cachedIdx]
          let suffix = msg[cachedIdx .. ^1]
          display(@[span(prefix, DefaultTextFg, indentSize = 0),
                    span(suffix, terminal.fgCyan, indentSize = 0)])
          return
        # 2) "  fetched <name> using HEAD" -> chevron prefix, HEAD green
        #    "  fetched <name> (N version(s))" -> chevron prefix, parenthesized part green
        let fetchedIdx = msg.find("fetched ")
        if fetchedIdx >= 0:
          let usingHeadIdx = msg.find(" using HEAD")
          if usingHeadIdx >= 0:
            let leading = msg[0 ..< fetchedIdx]
            let namePart = msg[fetchedIdx + "fetched ".len ..< usingHeadIdx]
            display(@[span(leading, DefaultTextFg, indentSize = 0),
                      span("→ ", DefaultTextFg, indentSize = 0),
                      span("fetched ", terminal.fgCyan, indentSize = 0),
                      span(namePart, DefaultTextFg, indentSize = 0),
                      span(" using ", terminal.fgCyan, indentSize = 0),
                      span("HEAD", terminal.fgGreen, indentSize = 0)])
            return
          let parenIdx = msg.find(" (", fetchedIdx)
          if parenIdx >= 0:
            let suffix = msg[parenIdx .. ^1]
            # chevron inserted after leading spaces, same shape as using HEAD
            let leading = msg[0 ..< fetchedIdx]
            let namePart = msg[fetchedIdx + "fetched ".len ..< parenIdx]
            display(@[span(leading, DefaultTextFg, indentSize = 0),
                      span("→ ", DefaultTextFg, indentSize = 0),
                      span("fetched ", terminal.fgCyan, indentSize = 0),
                      span(namePart, DefaultTextFg, indentSize = 0),
                      span(suffix, terminal.fgGreen, indentSize = 0)])
            return
          # fallback: just add chevron
          let leading = msg[0 ..< fetchedIdx]
          let rest = msg[fetchedIdx + "fetched ".len .. ^1]
          display(@[span(leading, DefaultTextFg, indentSize = 0),
                    span("→ ", DefaultTextFg, indentSize = 0),
                    span("fetched ", terminal.fgCyan, indentSize = 0),
                    span(rest, DefaultTextFg, indentSize = 0)])
          return
        # 3) "  pkg@version" -> version green
        let atIdx = msg.find("@")
        if atIdx >= 0:
          let prefix = msg[0 .. atIdx] # includes "@"
          let verPart = if atIdx + 1 < msg.len: msg[atIdx+1 .. ^1] else: ""
          display(@[span(prefix, DefaultTextFg, indentSize = 0),
                    span(verPart, indentSize = 0)])
          return
        display(msg)
    return
  # Dependency tree: header via displayInfo (cyan label), tree body cyan
  if msg == "Dependency tree":
    displayInfo(msg)
    return
  if level == lvlInfo and ("├─" in msg or "└─" in msg or "│" in msg or ( block:
    var hasV = false
    var ii = 0
    while ii < msg.len - 1:
      if msg[ii] == ' ' and msg[ii+1] == 'v' and ii+2 < msg.len and msg[ii+2] in {'0'..'9'}:
        hasV = true
        break
      inc ii
    hasV )):
    # keep entire tree line cyan, but keep #HEAD blue if present
    let headIdx = msg.find("#HEAD")
    if headIdx >= 0:
      let prefix = msg[0 ..< headIdx]
      let suffix = if headIdx + 5 < msg.len: msg[headIdx + 5 .. ^1] else: ""
      display(@[span(prefix, terminal.fgCyan, indentSize = 0),
                span("#HEAD", terminal.fgBlue, indentSize = 0),
                span(suffix, terminal.fgCyan, indentSize = 0)])
    else:
      display(span(msg, terminal.fgCyan))
    return
  if level == lvlInfo and (msg == "No orphaned packages to prune" or msg.startsWith("Pruned ")):
    displaySuccess(msg)
    return
  case level
  of lvlDebug: displayInfo(msg)
  of lvlInfo: displayInfo(msg)
  of datpkgrConfig.lvlSuccess: displaySuccess(msg)
  of lvlWarn: displayWarning(msg)
  of lvlError: displayError(msg)

proc clueLog*(level: LogLevel, msg: string) {.gcsafe.} =
  {.cast(gcsafe).}:
    withLock displayLock:
      clueLogImpl(level, msg)

proc displaySpans*(spans: varargs[Span]) {.gcsafe.} =
  ## Render styled slices as one line, exactly as composed, with no level
  ## prefix. Every slice is written at indent 0 so only the caller's own
  ## leading spaces affect the layout.
  {.cast(gcsafe).}:
    withLock displayLock:
      var parts: seq[Span]
      for s in spans:
        parts.add(s)
      display(parts)

proc clueLogStyled(level: LogLevel, spans: seq[LogSpan]) {.gcsafe.} =
  ## Styled counterpart of `clueLog`: datpkgr's span overloads send their
  ## colors through here instead of flattening to a plain string. The level
  ## only picks the prefix, so the composed slices keep their own colors.
  {.cast(gcsafe).}:
    withLock displayLock:
      var parts: seq[Span]
      case level
      of lvlWarn:
        parts.add(span("Warning:", terminal.fgYellow, indentSize = 0))
        parts.add(span(" ", indentSize = 0))
      of lvlError:
        parts.add(span("Error:", terminal.fgRed, indentSize = 0))
        parts.add(span(" ", indentSize = 0))
      else: discard
      for s in spans:
        parts.add(span(s.text, s.fg, s.bg, indentSize = 0))
      display(parts)
      try: flushFile(stdout) except: discard

proc clueSubmodules*(name, dest: string) {.gcsafe.} =
  ## Notice printed under a package line when it ships git submodules.
  {.cast(gcsafe).}:
    withLock displayLock:
      display("→ Cloning submodules", indent = 4)

proc clueFetchStart*(name: string) {.gcsafe.} =
  ## Version discovery for `name` started on the *local* path — the package's
  ## clone is already in `_cache` and no network is involved. Deliberately
  ## silent: a line here reads as "going remote", which is exactly wrong.
  ## `clueCloneStart` is the signal for real clone/fetch work.
  {.cast(gcsafe).}:
    discard

proc clueCloneStart*(name, url: string) {.gcsafe.} =
  ## Immediate mode: a `git clone`/`fetch` for `name` started.
  {.cast(gcsafe).}:
    withLock displayLock:
      displayInfo(span(name), cyanSpan("→"), span(url))
      try: flushFile(stdout) except: discard

proc clueInstallStart*(label: string) {.gcsafe.} =
  ## Immediate mode: installation of one resolved package started
  ## (`label` is e.g. `name@1.2.3`).
  {.cast(gcsafe).}:
    withLock displayLock:
      display("  " & label)
      try: flushFile(stdout) except: discard

const checkSpinFrames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]

proc clueCheckProgress*(done, total: int, name: string) {.gcsafe.} =
  ## Single-line `done/total packages checked` counter for `clue update`'s
  ## check phase. Wired only when stdout is a tty (see `getClueCfg`); one
  ## animated frame per finished package. The line is cleared once the check
  ## completes so the `Updating...` summary starts on a fresh line.
  {.cast(gcsafe).}:
    withLock displayLock:
      stdout.write("\r\x1b[2K")
      if done < total:
        let frame = checkSpinFrames[done mod checkSpinFrames.len]
        stdout.write(frame & " " & $done & "/" & $total & " packages checked")
      try: flushFile(stdout) except: discard

proc getClueCfg*(): DatpkgrConfig =
  if clueCfgImpl.isNil:
    clueCfgImpl = newDatpkgrConfig("clue",
      callbacks = Callbacks(log: clueLog, logStyled: clueLogStyled,
        onSubmodules: clueSubmodules,
        onFetchStart: clueFetchStart, onCloneStart: clueCloneStart,
        onInstallStart: clueInstallStart,
        onCheckProgress: (if isatty(stdout): clueCheckProgress else: nil)),
      allowSubmodules = true)
    clueCfgImpl.withNimbleSupport(clueNimbleParser.nimbleManifestParser)
  clueCfgImpl

template clueCfg*(): DatpkgrConfig = getClueCfg()

proc newProjectDisk*(dir = getCurrentDir()): Filesystem =
  ## Temporary readonly disk for the local project at `dir`.
  ## Created once per command that needs `getCurrentDir()`.
  ## Must be run from the package root (where .nimble lives).
  result = newFilesystem("project")
  result.addDisk("project", newLocalDriver(dir), PolicyRules(readOnly: true))

# Back-compat globals expected by existing clue code (as templates for lazy)
template cluePath*: string = getClueCfg().rootPath
template clueDBPath*: string = getClueCfg().dbPath()
template versionsDBPath*: string = getClueCfg().versionsDBPath()
template cluePkgsPath*: string = getClueCfg().pkgsPath()
template cluePkgsCachePath*: string = getClueCfg().pkgsCachePath()
template clueBinPath*: string = getClueCfg().binPath()
template clueBuildTempPath*: string = getClueCfg().buildTempPath()
template clueDevelopPath*: string = getClueCfg().developPath()
template clueSourcesPath*: string = getClueCfg().rootPath / "sources.json"
template clueRegistriesDir*: string = getClueCfg().rootPath / "registries"
template nimbleLocalPackages*: string = getClueCfg().legacyRegistryPath
template nimblePackagesUrl*: string = getClueCfg().defaultRegistryUrl
template defaultSourceName*: string = getClueCfg().defaultSourceName

# Re-export Store handles for direct DB access (used by a few places)
template clueDB*: Store = getClueCfg().stores.db
template versionsDB*: Store = getClueCfg().stores.versionsDB

template debugEnabled*: untyped = getClueCfg().debugEnabled

proc debugLog*(msg: string) =
  if getClueCfg().debugEnabled:
    getClueCfg().logDebug(msg)

# Delegated helpers - keep original signatures so existing code compiles
proc isInsidePkgs*(dir: string): bool = clueCfg.isInsidePkgs(dir)
proc safeRemoveDir*(dir: string) = clueCfg.safeRemoveDir(dir)
proc safeRemoveSymlink*(p: string) = clueCfg.safeRemoveSymlink(p)

proc isValidSourceName*(s: string): bool = datpkgrStore.isValidSourceName(s)
proc sourceCachePath*(name: string): string = clueCfg.sourceCachePath(name)
proc ensureSourcesFile*() = clueCfg.ensureSourcesFile()
proc loadSources*(): seq[Source] = clueCfg.loadSources()
proc saveSources*(sources: seq[Source]) = clueCfg.saveSources(sources)

proc resetClueForTests*() = clueCfg.resetDatpkgrForTests()
proc seedPackagesTable*(nimblePackages: JsonNode, source: string = defaultSourceName): int =
  clueCfg.seedPackagesTable(nimblePackages, source)

proc initClue*() = clueCfg.initDatpkgr()

proc refreshSource*(sourceName: string): bool = clueCfg.refreshSource(sourceName)
proc refreshAllSources*(): bool = clueCfg.refreshAllSources()
proc refreshRegistry*(): bool = clueCfg.refreshRegistry()

template withClueDB*(body: untyped) =
  clueCfg.withDatpkgrDB:
    body

proc fetchPkgMeta*(pkgName: string, sourceFilter: string = ""): Option[PkgRef] =
  clueCfg.fetchPkgMeta(pkgName, sourceFilter)

proc fetchAllPkgMetas*(pkgName: string): seq[PkgRef] =
  clueCfg.fetchAllPkgMetas(pkgName)

# Toolchain helpers — Nim-specific, owned by Clue (not datpkgr)
proc nimExeName*(): string =
  when defined(windows): "nim.exe" else: "nim"

proc isExactNimVersion*(s: string): bool =
  ## True for a full `X.Y.Z` numeric version (no `v`, `stable`, `#devel`).
  let parts = s.split('.')
  if parts.len != 3:
    return false
  for p in parts:
    if p.len == 0:
      return false
    for c in p:
      if c notin {'0'..'9'}:
        return false
  true

proc sortNimVersionsDesc*(versions: seq[string]): seq[string] =
  ## Semver-sort descending; non-exact names (e.g. `#devel`) keep their
  ## relative order after all exact versions.
  var valid: seq[tuple[v: Version, s: string]]
  var rest: seq[string]
  for s in versions:
    if isExactNimVersion(s):
      try:
        valid.add((parseVersion(s), s))
        continue
      except CatchableError:
        discard
    rest.add(s)
  valid.sort(proc(a, b: tuple[v: Version, s: string]): int =
    if a.v < b.v: 1 elif b.v < a.v: -1 else: 0)
  for t in valid:
    result.add(t.s)
  result.add(rest)

proc clueToolchainsDir*(): string =
  getHomeDir() / ".clue" / "toolchains"

proc clueToolchainDir*(version: string): string =
  clueToolchainsDir() / ("nim-" & version)

proc clueNimBinFor*(version: string): string =
  if version.len == 0:
    return ""
  clueToolchainDir(version) / "bin" / nimExeName()

proc activeClueNimVersion*(): string =
  ## Version named by the clue active marker (`~/.clue/toolchains/current`).
  let f = clueToolchainsDir() / "current"
  if fileExists(f):
    try:
      return readFile(f).strip()
    except CatchableError:
      discard
  ""

proc scanToolchainVersions*(root: string): seq[string] =
  ## Version names (`nim-<ver>` dirs containing a nim binary) under `root`,
  ## unsorted. Works for both clue's and choosenim's toolchain stores.
  if not dirExists(root):
    return
  for kind, path in walkDir(root):
    if kind != pcDir:
      continue
    let name = path.extractFilename
    if not name.startsWith("nim-"):
      continue
    if fileExists(path / "bin" / nimExeName()):
      result.add(name[4 .. ^1])

proc installedClueNimVersions*(): seq[string] =
  sortNimVersionsDesc(scanToolchainVersions(clueToolchainsDir()))

proc activeChoosenimNimBin*(): string =
  ## choosenim stores the active toolchain path in `~/.choosenim/current`.
  let f = getHomeDir() / ".choosenim" / "current"
  if fileExists(f):
    try:
      let p = readFile(f).strip()
      if p.len > 0:
        let cand = p / "bin" / nimExeName()
        if fileExists(cand):
          return cand
    except CatchableError:
      discard
  ""

proc resolveNimBin*(useNimony = false): string =
  ## Resolve the compiler binary. With `useNimony` the Nimony toolchain
  ## (Nim 3, `nimony c …`) is used instead of `nim`. A venv pins a Nim 2.x
  ## toolchain via choosenim, so it is deliberately ignored here — nimony
  ## is a separate toolchain, never a venv entry.
  if useNimony:
    let nimonyPath = findExe("nimony")
    if nimonyPath.len > 0:
      return nimonyPath
    return "nimony"
  let venvConfig = getCurrentDir() / ".env" / "venv.json"
  if fileExists(venvConfig):
    try:
      let cfg = parseFile(venvConfig)
      let nimBin = cfg["nim_bin"].getStr()
      if nimBin.len > 0 and dirExists(nimBin):
        let nimExe = nimBin / "nim"
        if fileExists(nimExe):
          return nimExe
    except CatchableError:
      discard
  let nimPath = findExe("nim")
  if nimPath.len > 0:
    return nimPath
  let clueBin = clueNimBinFor(activeClueNimVersion())
  if clueBin.len > 0 and fileExists(clueBin):
    return clueBin
  let choosenimBin = activeChoosenimNimBin()
  if choosenimBin.len > 0:
    return choosenimBin
  "nim"

proc defaultToolchainFlags*(userFlags = ""): string =
  if userFlags.contains("--passC") or userFlags.contains("--passL"):
    return ""
  var parts: seq[string]
  proc check(incDir, libDir: string) =
    if dirExists(incDir):
      parts.add(" --passC:-I" & incDir)
    if dirExists(libDir):
      parts.add(" --passL:-L" & libDir)
      parts.add(" --passL:-Wl,-rpath," & libDir)
  when defined(macosx):
    check("/opt/local/include", "/opt/local/lib")
    check("/opt/homebrew/include", "/opt/homebrew/lib")
    check("/usr/local/include", "/usr/local/lib")
  elif defined(linux):
    check("/usr/local/include", "/usr/local/lib")
  result = parts.join("")

proc defaultColorsFlag*(userFlags = "", useNimony = false): string =
  ## Nimony has no `--colors` switch (it prints its usage text and exits 0
  ## when it sees an unknown flag), so color control is nim-only.
  if useNimony:
    return ""
  if userFlags.contains("--colors"): "" else: " --colors:on"

proc defaultVerbosityFlag*(userFlags = "", useNimony = false): string =
  ## Quiet default for `nim c -r` test runs (hints and config chatter off,
  ## compile errors still print). Nimony has no `--verbosity` switch (it
  ## prints its usage text and exits 0 on unknown flags, which would fake
  ## a passing test), so this is nim-only, mirroring `defaultColorsFlag`.
  ## A user-supplied `--verbosity` wins.
  if useNimony:
    return ""
  if userFlags.contains("--verbosity"): "" else: " --verbosity:0"

proc warnNimonyBackend*(backend: string, useNimony: bool) =
  ## Nimony's CLI only mirrors `nim c` / `nim check`. Anything else
  ## (`cpp`, `js`, …) is the user's own experiment — say so once.
  if useNimony and backend != "c":
    displayWarning("--useNimony with backend '" & backend &
      "': only 'c' maps cleanly from nim to nimony")

proc detectNimVersion*(nimBin = ""): string =
  let bin = if nimBin.len > 0: nimBin else: resolveNimBin()
  let (outp, code) = execCmdEx(bin & " --version")
  if code != 0:
    return "2.2.10"
  for line in outp.splitLines():
    if "Nim Compiler Version" in line:
      for w in line.splitWhitespace():
        if w.len > 0 and w[0] in {'0'..'9'}:
          let parts = w.split('.')
          if parts.len >= 2:
            return if parts.len >= 3: parts[0] & "." & parts[1] & "." & parts[2]
                   else: parts[0] & "." & parts[1]
  # Anything else (`nimony --version` prints `0.6.3 [macosx; amd64]`):
  # first dotted numeric token in the output.
  for line in outp.splitLines():
    for w in line.splitWhitespace():
      let t = w.strip(chars = {'.', ',', ';', ':', '(', '[', ']', '"', '\''})
      if t.len == 0 or t[0] notin {'0'..'9'} or '.' notin t:
        continue
      let parts = t.split('.')
      if parts.len < 2:
        continue
      var numeric = true
      for p in parts:
        if p.len == 0:
          numeric = false
          break
        for c in p:
          if c notin {'0'..'9'}:
            numeric = false
            break
        if not numeric:
          break
      if numeric:
        return if parts.len >= 3: parts[0] & "." & parts[1] & "." & parts[2]
               else: parts[0] & "." & parts[1]
  "2.2.10"

proc checkNimConstraint*(nimble: clueNimbleParser.NimbleFile, useNimony = false) =
  for d in nimble.requires:
    if not d.isNim: continue
    if d.constraint.kind == vcAny: continue
    let currentNim = detectNimVersion(resolveNimBin(useNimony))
    try:
      let curVer = parseVersion(currentNim)
      if not curVer.satisfies(d.constraint):
        if useNimony:
          # nimble `requires nim` constraints pin Nim 2.x releases, which do
          # not map onto nimony versions — warn and carry on.
          displayWarning("Nimony " & currentNim & " does not satisfy Nim constraint " &
            $d.constraint & " — skipping the check under --useNimony")
        elif d.constraint.kind == vcExact:
          displayError("Nim " & currentNim & " does not satisfy exact constraint " &
            $d.constraint & " — required by nimble, cannot proceed", quitProcess = true)
        else:
          displayWarning("Nim " & currentNim & " does not satisfy constraint " &
            $d.constraint & " — build may fail")
    except CatchableError:
      discard
