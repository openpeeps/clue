# Clue - An alternative package manager for Nim development
#
# (c) 2026 George Lemon | MIT License
#          Made by Humans from OpenPeeps
#          https://github.com/openpeeps/clue
import std/[os, osproc, strformat, strutils, algorithm, sets, tables, json, sequtils, options, locks]
import pkg/semver
import ../cli/cliutils

import ../pkgmanager/nimbleparser
import ../pkgmanager/configs
import ../pkgmanager/versions
import ../pkgmanager/resolver
import ../pkgmanager/lockfile
import pkg/threading/channels
import datpkgr/pool
import ./manager
import ./nimscript

proc writeRaw(s: string) =
  ## Write compiler output verbatim (preserves ANSI colors).
  if s.len == 0: return
  write(stdout, s)
  if s[^1] != '\n':
    write(stdout, "\n")

proc depNameOf(d: NimbleDependency): string =
  if d.name.len > 0: d.name
  elif d.url.len > 0:
    let refStr = if d.branch.len > 0: d.branch elif d.tag.len > 0: d.tag else: ""
    manager.pkgNameForUrl(d.url, refStr)
  else: ""

proc installedVersionSatisfies(depPath: string, constraint: VersionConstraint): bool =
  ## True when the installed version extracted from `depPath` satisfies the
  ## nimble constraint. Any/0.0.0 constraints always pass.
  if constraint.kind == vcAny: return true
  if constraint.kind == vcExact and constraint.version.major == 0 and
     constraint.version.minor == 0 and constraint.version.patch == 0:
    return true
  # path is like ~/.clue/packages/<name>/<version> — extract the last component
  let versionStr = depPath.lastPathPart
  try:
    let installedVer = parseVersion(versionStr)
    return installedVer.satisfies(constraint)
  except CatchableError:
    return true  # can't parse — assume OK, don't block the build

proc installedCoversFeatures(name: string, feats: seq[string]): bool =
  ## True when the installed manifest for `name` was resolved with every
  ## requested feature (so `-d:features.<name>.<feat>` is meaningful).
  if feats.len == 0:
    return true
  let map = installedFeatures()
  if not map.hasKey(name):
    return false
  for f in feats:
    if f notin map[name]:
      return false
  true

proc srcDirPath(verDir, depName: string): string =
  ## Nim resolves `import pkg/<name>` to `<path>/<name>/<name>.nim`.
  ## For clue-installed packages (raw repo copies) the module often lives in
  ## a `srcDir` subdir, so point `--path` at the source dir when present.
  let nimblePath = verDir / depName.changeFileExt("nimble")
  if fileExists(nimblePath):
    try:
      let srcDir = parseNimbleFile(nimblePath).srcDir
      if srcDir.len > 0 and dirExists(verDir / srcDir):
        return verDir / srcDir
    except CatchableError:
      discard
  verDir

proc resolveDepPath(depName: string, preferRef = ""): string =
  ## Locate an installed dependency, preferring the dir for `preferRef`
  ## (branch/tag) when given, else the latest semver version. Uses the recorded
  ## `--path` from the install index when available (falls back to scanning the
  ## filesystem for legacy installs).
  let recorded = resolveInstalledPath(depName, preferRef)
  if recorded.len > 0:
    return srcDirPath(recorded, depName)
  let clueInstall = cluePkgsPath / depName
  if dirExists(clueInstall):
    if preferRef.len > 0 and dirExists(clueInstall / preferRef):
      return srcDirPath(clueInstall / preferRef, depName)
    var dirs: seq[string] = @[]
    for entry in walkDir(clueInstall):
      if entry.kind == pcDir:
        dirs.add(entry.path.extractFilename)
    var best = ""
    var bestIsSemver = false
    for d in dirs:
      var isSemver = false
      try:
        discard parseVersion(d)
        isSemver = true
      except CatchableError:
        discard
      if best.len == 0:
        best = d
        bestIsSemver = isSemver
      elif isSemver and not bestIsSemver:
        best = d
        bestIsSemver = true
      elif isSemver == bestIsSemver:
        if isSemver:
          if parseVersion(d) > parseVersion(best): best = d
        elif d > best:
          best = d
    if best.len > 0:
      return srcDirPath(clueInstall / best, depName)
  ""

proc resolveDepVerDir(depName: string, preferRef = ""): string =
  ## Like `resolveDepPath` but returns the version dir itself (unmapped),
  ## so callers can read the resolved version via `lastPathPart` and tell
  ## develop checkouts apart before `srcDir` mapping.
  let recorded = resolveInstalledPath(depName, preferRef)
  if recorded.len > 0:
    return recorded
  let clueInstall = cluePkgsPath / depName
  if dirExists(clueInstall):
    if preferRef.len > 0 and dirExists(clueInstall / preferRef):
      return clueInstall / preferRef
    var dirs: seq[string] = @[]
    for entry in walkDir(clueInstall):
      if entry.kind == pcDir:
        dirs.add(entry.path.extractFilename)
    var best = ""
    var bestIsSemver = false
    for d in dirs:
      var isSemver = false
      try:
        discard parseVersion(d)
        isSemver = true
      except CatchableError:
        discard
      if best.len == 0:
        best = d
        bestIsSemver = isSemver
      elif isSemver and not bestIsSemver:
        best = d
        bestIsSemver = true
      elif isSemver == bestIsSemver:
        if isSemver:
          if parseVersion(d) > parseVersion(best): best = d
        elif d > best:
          best = d
    if best.len > 0:
      return clueInstall / best
  ""

proc collectResolvedPathsDetailed*(nimble: NimbleFile, activeRootFeatures: seq[string],
    pkgName: string, verbose: bool): tuple[pathFlags: seq[string],
    featureDefines: string, entries: seq[LockEntry]] =
  ## Resolve the dependency `--path` flags (and feature defines) for the given
  ## package, auto-installing anything missing. Used by `clue build` and
  ## `clue test`.
  # Effective direct deps = hard requires + requires of active root features.
  var directDeps: seq[NimbleDependency] = nimble.requires
  for f in activeRootFeatures:
    if nimble.features.hasKey(f):
      for d in nimble.features[f]:
        directDeps.add(d)

  # Verbose dep lines: registry copies print plain, develop checkouts print one
  # warning whose body carries the shadow detail `datpkgr` collected.
  proc reportDep(name, depPath: string) =
    if not verbose: return
    if isInsidePkgs(depPath):
      display("  dep " & name & " → " & depPath)
    else:
      displayWarning("dep " & name & " → " & depPath)
      let notes = devShadowNotes()
      if notes.hasKey(name):
        let detail = notes[name]
        displaySpans(span("  ", indentSize = 0),
          span(detail.text, detail.fg, detail.bg, indentSize = 0))

  var pathFlags: seq[string]
  var processed = initHashSet[string]()
  var lockEntries: seq[LockEntry] = @[]
  var lockEntryIdx = initTable[string, int]()

  proc trackEntry(name, constraintStr, verDir, importPath, url, refStr: string,
      feats: seq[string]) =
    # A live develop checkout (symlink present) must be re-validated on every
    # build, so it is flagged. A record pointing outside the registry without
    # a develop link (stale dev row) is just a pinned path — validated by
    # existence like any registry entry.
    let develop = isDevelopAvailable(name)
    let version = if develop or not isInsidePkgs(verDir): "" else: verDir.lastPathPart
    let e = LockEntry(name: name, version: version, constraint: constraintStr,
      features: feats, path: importPath, develop: develop, url: url,
      refStr: refStr)
    if lockEntryIdx.hasKey(name):
      lockEntries[lockEntryIdx[name]] = e
    else:
      lockEntryIdx[name] = lockEntries.len
      lockEntries.add(e)

  # 1. Ensure direct deps are installed with the right features, resolving
  #    their paths. A registry-installed dep lacking a requested feature is
  #    re-resolved so its manifest records the feature (→ defines). Develop-mode
  #    installs are authoritative — their live source defines the feature, so
  #    they're never re-installed for this purpose.
  var directNames: seq[string]
  var directFeats = initTable[string, seq[string]]()
  var directConstraints = initTable[string, string]()
  var directUrls = initTable[string, string]()
  var directRefs = initTable[string, string]()
  for dep in directDeps:
    if dep.isNim: continue
    let name = depNameOf(dep)
    if name.len == 0:
      if dep.url.len > 0:
        displayWarning("cannot derive package name from URL: " & dep.url & " - skipping")
      continue
    let refStr = if dep.branch.len > 0: dep.branch elif dep.tag.len > 0: dep.tag else: ""
    var depPath = resolveDepPath(name, refStr)
    if depPath.len > 0 and isInsidePkgs(depPath):
      var needsReinstall = false
      if not installedCoversFeatures(name, dep.features):
        if verbose: displayInfo("Refreshing " & name & " (features: " & dep.features.join(", ") & ")")
        needsReinstall = true
      elif not installedVersionSatisfies(depPath, dep.constraint):
        if verbose: displayInfo("Reinstalling " & name & " (constraint " & $dep.constraint & " not satisfied by " & depPath.lastPathPart & ")")
        needsReinstall = true
      if needsReinstall:
        installPackage(name, refStr, false, dep.features, verbose, constraint = dep.constraint, url = dep.url, suppressSummary = true, showTree = false)
        depPath = resolveDepPath(name, refStr)
    if depPath.len == 0 or not dirExists(depPath):
      installPackage(name, refStr, false, dep.features, verbose, constraint = dep.constraint, url = dep.url, suppressSummary = true, showTree = false)
      depPath = resolveDepPath(name, refStr)
    if depPath.len > 0 and dirExists(depPath):
      processed.incl(name)
      directNames.add(name)
      directFeats[name] = dep.features
      directConstraints[name] = $dep.constraint
      directUrls[name] = dep.url
      directRefs[name] = refStr
      trackEntry(name, $dep.constraint, resolveDepVerDir(name, refStr),
        depPath, dep.url, refStr, dep.features)
      pathFlags.add("--path:" & depPath)
      reportDep(name, depPath)
    else:
      displayWarning("Dependency not found: " & name)

  # 2. Ensure the whole transitive closure is on the path, installing
  #    any transitive deps that are missing. Loop until the closure
  #    stops growing (installing one dep may pull in more).
  var changed = true
  while changed:
    changed = false
    for name in collectInstalledDepNames(directNames):
      if name in processed:
        continue
      processed.incl(name)
      var depPath = resolveDepPath(name)
      if depPath.len == 0 or not dirExists(depPath):
        if verbose: displayInfo("Transitive dependency not installed, fetching: " & name)
        installPackage(name, "", false, @[], verbose, suppressSummary = true, showTree = false)
        depPath = resolveDepPath(name)
        changed = true
      if depPath.len > 0 and dirExists(depPath):
        trackEntry(name, "", resolveDepVerDir(name, ""), depPath, "", "", @[])
        pathFlags.add("--path:" & depPath)
        reportDep(name, depPath)
      else:
        displayWarning("Transitive dependency not found: " & name)

  # dedupe path flags while preserving order
  var seenFlags = initHashSet[string]()
  pathFlags = pathFlags.filterIt(block:
    if it in seenFlags:
      false
    else:
      seenFlags.incl(it)
      true)

  # feature defines so `when defined(features.<pkg>.<feat>)` works in code —
  # for the root package and every dependency with active features. Direct deps
  # use the features parsed from the nimble `requires` lines (authoritative,
  # covers develop-mode installs whose manifest records no features); the rest
  # of the closure uses the features recorded at install time.
  var featureDefines = ""
  var definedFeats = initHashSet[string]()
  for f in activeRootFeatures:
    let d = " -d:features." & pkgName & "." & f
    if d notin definedFeats:
      definedFeats.incl(d)
      featureDefines.add(d)
  for name, feats in directFeats:
    for f in feats:
      let d = " -d:features." & name & "." & f
      if d notin definedFeats:
        definedFeats.incl(d)
        featureDefines.add(d)
  let featsMap = installedFeatures()
  for name in collectInstalledDepNames(directNames):
    if featsMap.hasKey(name):
      for f in featsMap[name]:
        let d = " -d:features." & name & "." & f
        if d notin definedFeats:
          definedFeats.incl(d)
          featureDefines.add(d)
  # Backfill transitive lock entries with recorded features (direct entries
  # already carry the authoritative nimble features).
  for i in 0 ..< lockEntries.len:
    let n = lockEntries[i].name
    if not directFeats.hasKey(n) and featsMap.hasKey(n):
      lockEntries[i].features = featsMap[n]
  (pathFlags, featureDefines, lockEntries)

proc collectResolvedPaths*(nimble: NimbleFile, activeRootFeatures: seq[string],
    pkgName: string, verbose: bool): tuple[pathFlags: seq[string], featureDefines: string] =
  ## Back-compat wrapper — new code should prefer `collectResolvedPathsDetailed`
  ## so the resolution can be persisted to `clue.lock`.
  let (flags, defines, _) =
    collectResolvedPathsDetailed(nimble, activeRootFeatures, pkgName, verbose)
  (flags, defines)

proc tryLockedFlags*(projectDir: string, nimble: NimbleFile,
    activeRootFeatures: seq[string], pkgName: string,
    verbose: bool, useNimony = false): tuple[hit: bool, pathFlags: seq[string], featureDefines: string] =
  ## Fast path: reuse `clue.lock` when it matches the current fingerprint and
  ## every recorded path is still on disk. No Boogie DB, no git, no resolver.
  let (ok, lock) = readLock(projectDir)
  if not ok:
    return (false, @[], "")
  let nimVersion =
    try: detectNimVersion(resolveNimBin(useNimony))
    except CatchableError: ""
  if not validateLock(lock, nimble, activeRootFeatures, nimVersion,
      getClueCfg().developPath()):
    return (false, @[], "")
  let (flags, defines) = lockToFlags(lock, pkgName, activeRootFeatures)
  if verbose:
    display("  using " & LockFileName & " (" & $lock.packages.len & " packages)")
  (true, flags, defines)

proc storeLock*(projectDir: string, nimble: NimbleFile,
    activeRootFeatures: seq[string], pkgName: string,
    entries: seq[LockEntry], useNimony = false) =
  ## Persist a fresh resolution. Failures are silent — a missing lock only
  ## costs speed, never correctness.
  try:
    let nimVersion =
      try: detectNimVersion(resolveNimBin(useNimony))
      except CatchableError: ""
    var active = activeRootFeatures
    active.sort()
    writeLock(projectDir, newLockFile(pkgName,
      computeNimbleHash(nimble, activeRootFeatures, nimVersion),
      nimVersion, active, entries))
  except CatchableError:
    discard

proc collectPathsWithLock*(projectDir: string, nimble: NimbleFile,
    activeRootFeatures: seq[string], pkgName: string,
    verbose: bool, useNimony = false): tuple[pathFlags: seq[string], featureDefines: string] =
  ## Lock-aware resolution for `build`/`check`: fast path on hit, slow
  ## resolve + lock rewrite on miss.
  let (hit, flags, defines) =
    tryLockedFlags(projectDir, nimble, activeRootFeatures, pkgName, verbose,
      useNimony)
  if hit:
    return (flags, defines)
  let (slowFlags, slowDefines, entries) =
    collectResolvedPathsDetailed(nimble, activeRootFeatures, pkgName, verbose)
  storeLock(projectDir, nimble, activeRootFeatures, pkgName, entries, useNimony)
  (slowFlags, slowDefines)

proc resolveBackend(v: Values): string =
  if v.has("-b"): v.get("-b").getAny
  else: "c"

proc pkgVersionDefine(nimble: NimbleFile, userFlags: string): string =
  ## Nimble parity: package builds compile with
  ## `-d:NimblePkgVersion=<version>` so source code can read it via
  ## `const NimblePkgVersion {.strdefine.}: string`.
  ## 
  ## Skipped when the nimble file declares no version or the user
  ## already passed their own `-d:NimblePkgVersion` (theirs wins)
  ## Related: https://github.com/openpeeps/clue/issues/6
  if nimble.version.len == 0: return ""
  if userFlags.contains("NimblePkgVersion"): return ""
  " -d:NimblePkgVersion=" & nimble.version

proc buildCommand*(v: Values) =
  ## Kapsis CLI handler for build command
  let file =
    if v.has("file"): v.get("file").getStr.changeFileExt("nim")
    else: ""
  let isRelease = v.has("--release")
  let isDebug = v.has("--debug")
  let verbose = v.has("--verbose")
  devShadowWarningsEnabled = verbose
  # Fold the shadow warning into the per-dep warning line below instead of
  # printing it as a separate warning of its own.
  devShadowNotesOnly = verbose
  let outPath =
    if v.has("--out"): v.get("--out").getStr
    elif v.has("-o"): v.get("-o").getStr
    else: ""
  let backend = resolveBackend(v)
  let useNimony = v.has("--useNimony")
  warnNimonyBackend(backend, useNimony)
  let nimBin = resolveNimBin(useNimony)
  let nimFlags = extras.join(" ")
  let toolchainFlags = defaultToolchainFlags(nimFlags)

  # Module mode: `clue build foo.nim` — no nimble file needed; every installed
  # package is put on the import path so any `import xyz` resolves.
  if file.len > 0:
    let pathFlags = allInstalledPaths().mapIt("--path:" & it)
    var flags = " " & pathFlags.join(" ") & defaultColorsFlag(nimFlags, useNimony) & " " & nimFlags & toolchainFlags
    if isRelease:
      flags.add(" -d:release --opt:size")
    elif isDebug and not useNimony:
      flags.add(" --debugger:native")
    let outFile =
      if outPath.len > 0: outPath
      else: file.extractFilename.changeFileExt("")
    let cmd = nimBin & " " & backend & flags & " --out:" & outFile & " " & file
    if verbose:
      display("  " & cyan(cmd))
    let (output, exitCode) = execCmdEx(cmd)
    if exitCode != 0:
      writeRaw(output)
      displayError("Build failed for " & file, quitProcess = true)
    else:
      if verbose:
        writeRaw(output)
      else:
        displaySuccess("Built " & file & " → " & outFile)
    return

  # Project mode: build the current package from its nimble file.

  # Active root features: `--features:foo,bar` + the implicit `dev` feature
  # (always active when building a package, matching nimble).
  var activeRootFeatures: seq[string]
  if v.has("--features"):
    activeRootFeatures = parseFeatureFlags(v.get("--features").getStr)
  if "dev" notin activeRootFeatures:
    activeRootFeatures.add("dev")

  let pkgDir = getCurrentDir()
  let projectFs = newProjectDisk()
  let nimblePath = findNimbleFile(pkgDir, getClueCfg(), projectFs)

  if nimblePath.len == 0:
    displayError("No .nimble file found in " & pkgDir, quitProcess = true)
    return

  # Before build hook (nimble parity: a failing pre-hook aborts the build).
  # Runs through nimscript even under --useNimony (nimony has no `e` command).
  if not runNimscriptHook(nimblePath, "build", before = true, verbose = verbose):
    displayError("Build aborted: before build hook failed", quitProcess = true)

  let nimble = parseNimbleFile(nimblePath)
  let pkgName = nimblePath.extractFilename.changeFileExt("")

  checkNimConstraint(nimble, useNimony)

  if nimble.bin.len == 0:
    displayInfo("No binaries defined in " & nimblePath)
    if not runNimscriptHook(nimblePath, "build", before = false, verbose = verbose):
      displayError("Build failed: after build hook failed", quitProcess = true)
    return

  let srcDir =
    if nimble.srcDir.len > 0: nimble.srcDir
    else: "src"

  let binDir =
    if outPath.len > 0: outPath
    elif nimble.binDir.len > 0: nimble.binDir
    else: "bin"

  let (depPathFlags, featureDefines) =
    collectPathsWithLock(nimblePath.parentDir(), nimble, activeRootFeatures,
      pkgName, verbose, useNimony)

  # Self first: the working tree shadows same-named installed copies, so
  # `import pkgname/mod` works from any file in the project.
  var pathFlags = selfImportPaths(pkgDir, nimble).mapIt("--path:" & it)
  
  for f in depPathFlags:
    if f notin pathFlags:
      pathFlags.add(f)

  if outPath.len > 0:
    discard existsOrCreateDir(outPath)
  else:
    discard existsOrCreateDir(pkgDir / binDir)

  # 3. Compile each binary. `--colors:on` keeps nim's ANSI colors in the
  #    captured output; errors are always printed (raw, colored), and with
  #    --verbose the warnings/hints are shown too.
  var buildFailed = false
  for bin in nimble.bin:
    let srcFile = pkgDir / srcDir / bin.addFileExt("nim")
    let outFile = if outPath.len > 0: outPath / bin
                  else: pkgDir / binDir / bin
    var flags = " " & pathFlags.join(" ") & featureDefines &
                      pkgVersionDefine(nimble, nimFlags) &
                      defaultColorsFlag(nimFlags, useNimony) & " " &
                      nimFlags & toolchainFlags
    if isRelease:
      flags.add(" -d:release --opt:size")
    elif isDebug and not useNimony:
      flags.add(" --debugger:native")

    let cmd = &"{nimBin} {backend}{flags} --out:{outFile} {srcFile}"
    if verbose:
      display("  " & cyan(cmd))

    let (output, exitCode) = execCmdEx(cmd)
    if exitCode != 0:
      writeRaw(output)
      displayError("Build failed for " & bin)
      buildFailed = true
    else:
      if verbose:
        writeRaw(output)
      else:
        displaySuccess("Built → " & outFile)

  # After build hook (runs even if build failed, for cleanup). Its failure
  # fails the build even when every binary compiled.
  let afterOk = runNimscriptHook(nimblePath, "build", before = false,
    verbose = verbose)

  if buildFailed or not afterOk:
    quit(1)

proc normalizeTestFilter*(raw: string): string =
  ## `sometest`, `sometest.nim`, `tests/sometest` and `tests/sometest.nim`
  ## all resolve to `sometest`.
  var s = raw.strip().extractFilename().strip()
  if s.toLowerAscii.endsWith(".nim"):
    s = s[0 ..< ^5]
  s.strip()

type
  TestJob = tuple
    name: string
      ## Module name without extension, used for reporting.
    path: string
      ## Absolute path to the test module.
    projectRoot: string
    backend: string
    useNimony: bool
      ## Nimony rejects `--verbosity` (usage text, exit 0), so the quiet
      ## flag is added for plain nim only; see `defaultVerbosityFlag`.
    extraArgs: seq[string]
      ## `--path:` entries plus feature defines, shared by every job.

var runningTests: seq[Process]
var runningTestsLock: Lock
runningTestsLock.initLock()
## Child compilers/tests currently alive, so Ctrl-C can reap them instead of
## leaving a pool of `nim c` processes behind.

proc trackTestProcess(p: Process) =
  acquire(runningTestsLock)
  runningTests.add(p)
  release(runningTestsLock)

proc untrackTestProcess(p: Process) =
  ## Drop exactly this handle. The reap order does not match the spawn order,
  ## so popping the last entry would strand the others on Ctrl-C.
  acquire(runningTestsLock)
  for i, t in runningTests:
    if t == p:
      runningTests.delete(i)
      break
  release(runningTestsLock)

proc killRunningTests() {.noconv.} =
  {.cast(gcsafe).}:
    acquire(runningTestsLock)
    for p in runningTests:
      try: p.kill()
      except CatchableError: discard
    release(runningTestsLock)
    quit(1)

proc testJobArgs(job: TestJob): seq[string] =
  ## The `nim` invocation for one test module.
  ##
  ## Each job gets a private `--nimcache` and `--out`. Without the first,
  ## concurrent `nim` processes share a cache directory and corrupt each other's
  ## artifacts. Child output is left unredirected: in parallel mode the only
  ## per-test line is the pass/fail verdict, so compiler chatter is noise.
  ## `--verbosity:0` keeps that chatter (hints, config files) out of the
  ## stream while compile errors still print; a user `--verbosity` wins.
  result = @[job.backend, "-r", "--path:" & job.projectRoot]
  let verbosityFlag = defaultVerbosityFlag(job.extraArgs.join(" "),
    job.useNimony).strip()
  if verbosityFlag.len > 0:
    result.add(verbosityFlag)
  for a in job.extraArgs:
    result.add(a)
  result.add("--nimcache:" & (getTempDir() / ("clue_test_nc_" & job.name)))
  result.add("--out:" & (getTempDir() / ("clue_test_" & job.name)))
  result.add(job.path)

proc reportTestResult(name: string, code: int): bool =
  ## Print one verdict and return whether the test passed. Called on the main
  ## thread as each job lands, so a long pool run shows progress.
  ##
  ## Flushed explicitly: `display` does not, and a redirected stdout is block
  ## buffered, which would hold every verdict back until the end and make a
  ## working pool look hung.
  if code == 0:
    displaySuccess(name)
  else:
    displayError(name)
  try: flushFile(stdout) except: discard
  code == 0

var testNimBin: string
  ## Resolved once by `runTestsParallel`: the pool workers may not close over
  ## their state, so they read it from here.

proc testWorker(job: TestJob, progress: Sender[ProgressEvent]): int {.gcsafe.} =
  ## Pool worker: compile and run one test module, returning its exit code.
  ## Must be total — `runPoolStreaming` has no way to recover a worker that
  ## raises, so every failure maps to a non-zero code.
  {.cast(gcsafe).}:
    try:
      let p = startProcess(testNimBin, args = testJobArgs(job),
        workingDir = job.projectRoot)
      trackTestProcess(p)
      let code = p.waitForExit()
      p.close()
      untrackTestProcess(p)
      return code
    except CatchableError:
      discard
    1

proc runTestsParallel(jobs: seq[TestJob], useNimony = false): seq[string] =
  ## Run every test module on a bounded pool (`min(cpus, tests)`, see
  ## `poolSizeFor`), drained from a queue: a new test starts as soon as a slot
  ## frees up, so slow tests do not hold up the ones behind them. Prints one
  ## verdict per test as it lands and returns the names that failed.
  setControlCHook(killRunningTests)
  testNimBin = resolveNimBin(useNimony)
  var failed: seq[string] = @[]
  discard runPoolStreaming(jobs, testWorker,
    proc (idx: int, code: int) =
      if not reportTestResult(jobs[idx].name, code):
        failed.add(jobs[idx].name))
  # Report in module order regardless of the order they finished in.
  failed.sort()
  failed

proc testCommand*(v: Values) =
  ## Compile and run test modules via nimscript. If the .nimble file defines
  ## a `task test`, it is executed directly. Otherwise a built-in default
  ## discovers `tests/t*.nim` and compiles each with `nim <backend> -r`.
  ## With `clue test <name>` / `clue test "a, b"` only the given
  ## `tests/*.nim` modules are compiled and run.
  let pkgDir = getCurrentDir()
  let projectFs = newProjectDisk()
  let nimblePath = findNimbleFile(pkgDir, getClueCfg(), projectFs)
  if nimblePath.len == 0:
    displayError("No .nimble file found in " & pkgDir, quitProcess = true)
    return
  # Package root — tests are compiled and executed from here (nimble-style),
  # even when `clue test` runs from a subdirectory.
  let projectRoot = nimblePath.parentDir()

  let backend = if v.has("-b"): v.get("-b").getAny else: "c"
  let useNimony = v.has("--useNimony")
  warnNimonyBackend(backend, useNimony)
  let nimBin = resolveNimBin(useNimony)
  checkNimConstraint(parseNimbleFile(nimblePath), useNimony)
  let nimFlags = extras
  let parallel = v.has("--parallel")

  # Optional test filter: `clue test sometest` or
  # `clue test "test_one, test_two"`. Each entry accepts `name`,
  # `name.nim` or `tests/name[.nim]`.
  var testFilters: seq[string] = @[]
  var testFiltersRaw: seq[string] = @[]
  if v.has("files"):
    for part in v.get("files").getStr.split(","):
      let raw = part.strip()
      if raw.len == 0: continue
      testFiltersRaw.add(raw)
      testFilters.add(normalizeTestFilter(raw))
    if testFilters.len == 0:
      displayError("Empty test name: " & v.get("files").getStr, quitProcess = true)
      return

  # Resolve self + dependency paths and feature defines so both custom
  # nimscript tasks and the built-in default runner compile with the same
  # flags as `clue build`. Custom tasks read them via getPathsClause(); the
  # default runner receives them as a CLI argument.
  nimscript.ensureNimscriptEnv(nimblePath)
  # NOTE: getPathsClause lives inside the nimscript wrapper template, not as a
  # real proc — build the same clause here from the env ensureNimscriptEnv set.
  var testPathParts: seq[string] = @[]
  for p in getEnv("__NIMBLE_PATHS").split("|"):
    let q = p.strip()
    if q.len > 0:
      testPathParts.add("--path:" & q)
  let depFlags = testPathParts.join(" ") & " " & getEnv("__CLUE_DEFINES")

  # Check if the .nimble file defines a custom `task test`
  let tasks = listTasks(nimblePath)
  for (name, _) in tasks:
    if name.toLowerAscii == "test":
      if useNimony:
        # Nimscript only evaluates under `nim e` — nimony has no `e`
        # command, so a custom task always runs on nim.
        displayWarning("--useNimony ignored: " & nimblePath.extractFilename() &
          " defines its own task 'test', which runs under nim")
      if parallel:
        # A custom task owns its own scheduling; there is no per-module work
        # for the pool to hand out.
        displayWarning("--parallel ignored: " & nimblePath.extractFilename() &
          " defines its own task 'test'")
      if testFilters.len > 0:
        displayInfo("Running task 'test' from " & nimblePath.extractFilename() &
          " (filter: " & testFilters.join(", ") & ")...")
      else:
        displayInfo("Running task 'test' from " & nimblePath.extractFilename() & "...")
      let beforeCode = execNimscript(nimblePath, "testBefore", passNim = nimFlags)
      if beforeCode != 0:
        displayWarning("before hook for 'test' failed (exit " & $beforeCode & ")")
      let exitCode = execNimscript(nimblePath, "test", args = testFilters, passNim = nimFlags)
      let afterCode = execNimscript(nimblePath, "testAfter", passNim = nimFlags)
      if afterCode != 0:
        displayWarning("after hook for 'test' failed (exit " & $afterCode & ")")
      if exitCode != 0:
        displayError("Task 'test' failed (exit " & $exitCode & ")")
        quit(1)
      return

  # Filtered mode: `clue test <name>` or `clue test "a, b"` compiles and
  # runs only the given `tests/*.nim` modules from the package root.
  # Missing names are reported via displayError but don't block the
  # ones that were found.
  if testFilters.len > 0:
    let testsDir = projectRoot / "tests"
    var available: seq[string] = @[]
    if dirExists(testsDir):
      for kind, path in walkDir(testsDir):
        if kind == pcFile and path.endsWith(".nim"):
          available.add(path.extractFilename.changeFileExt(""))
      available.sort()
    var found: seq[tuple[name, raw, path: string]] = @[]
    var missing: seq[string] = @[]
    for i, f in testFilters:
      let testPath = testsDir / (f & ".nim")
      if fileExists(testPath):
        found.add((f, testFiltersRaw[i], testPath))
      else:
        missing.add(testFiltersRaw[i])
    for m in missing:
      if available.len > 0:
        displayError("Test \"" & m & "\" not found" &
          " (available: " & available.join(", ") & ")")
      else:
        displayError("Test \"" & m & "\" not found" &
          " (no .nim files in " & testsDir & ")")
    if found.len == 0:
      quit(1)
    discard runNimscriptHook(nimblePath, "test", before=true)
    let singleDefines = getEnv("__CLUE_DEFINES")
    var failed: seq[string] = @[]
    if parallel:
      var sharedArgs: seq[string] = @[]
      for f in testPathParts:
        sharedArgs.add(f)
      for f in singleDefines.split(" "):
        if f.len > 0: sharedArgs.add(f)
      for f in nimFlags:
        sharedArgs.add(f)
      var jobs: seq[TestJob]
      for (name, raw, testPath) in found:
        jobs.add((name: name, path: testPath, projectRoot: projectRoot,
          backend: backend, useNimony: useNimony, extraArgs: sharedArgs))
      failed = runTestsParallel(jobs, useNimony)
    else:
      var passed = 0
      for (name, raw, testPath) in found:
        displayInfo("Compiling " & name & ".nim (" & backend & " backend)...")
        let outFile = getTempDir() / ("clue_test_" & name)
        var args = @[backend, "-r", "--path:" & projectRoot]
        let verbosityFlag = defaultVerbosityFlag(nimFlags.join(" "),
          useNimony).strip()
        if verbosityFlag.len > 0:
          args.add(verbosityFlag)
        for f in testPathParts:
          args.add(f)
        if singleDefines.strip().len > 0:
          for f in singleDefines.split(" "):
            if f.len > 0: args.add(f)
        for f in nimFlags:
          args.add(f)
        args.add("--out:" & outFile)
        args.add(testPath)
        var singleProcess = startProcess(nimBin, args = args,
          workingDir = projectRoot, options = {poParentStreams})
        let singleCode = singleProcess.waitForExit()
        singleProcess.close()
        if singleCode != 0:
          displayError("Test '" & name & "' failed (exit " & $singleCode & ")")
          failed.add(name)
        else:
          displaySuccess("OK: " & name)
          inc passed
    discard runNimscriptHook(nimblePath, "test", before=false)
    if failed.len > 0:
      displayError($failed.len & " test(s) failed: " & failed.join(", "))
      quit(1)
    if missing.len > 0:
      quit(1)
    displaySuccess("All " & $(found.len - failed.len) & " test(s) passed!")
    return

  # No custom task — run built-in default via a compiled test runner
  displayInfo("Running default test task...")

  # Before test hook
  discard runNimscriptHook(nimblePath, "test", before=true)

  if parallel:
    # The generated runner is a serial one-process-per-test loop, so the pool
    # takes over here: discover the same `tests/t*.nim` set and hand each one
    # to a worker. Same compile flags as the runner below, so the modules see
    # an identical environment.
    let testsDir = projectRoot / "tests"
    if not dirExists(testsDir):
      displayError("No tests directory in " & projectRoot)
      quit(1)
    var testFiles: seq[string] = @[]
    for kind, path in walkDir(testsDir):
      if kind == pcFile and path.endsWith(".nim") and
          path.extractFilename.startsWith("t"):
        testFiles.add(path)
    testFiles.sort()
    if testFiles.len == 0:
      displayError("No test modules found in " & testsDir)
      quit(1)
    var sharedArgs: seq[string] = @[]
    for f in testPathParts:
      sharedArgs.add(f)
    for f in getEnv("__CLUE_DEFINES").split(" "):
      if f.len > 0: sharedArgs.add(f)
    let colorFlag = defaultColorsFlag(nimFlags.join(" "), useNimony).strip()
    if colorFlag.len > 0: sharedArgs.add(colorFlag)
    for f in nimFlags:
      sharedArgs.add(f)
    var jobs: seq[TestJob]
    for testPath in testFiles:
      jobs.add((name: testPath.extractFilename.changeFileExt(""),
        path: testPath, projectRoot: projectRoot, backend: backend,
        useNimony: useNimony, extraArgs: sharedArgs))
    let failed = runTestsParallel(jobs, useNimony)
    discard runNimscriptHook(nimblePath, "test", before=false)
    if failed.len > 0:
      displayError($failed.len & " test(s) failed: " & failed.join(", "))
      quit(1)
    displaySuccess("All " & $jobs.len & " test(s) passed!")
    return

  if useNimony:
    # No generated runner: it is compiled with Nim 2 stdlib idioms that
    # nimony does not guarantee. Compile each test module directly with
    # nimony instead, serially, with the same flags the runner would use.
    let testsDir = projectRoot / "tests"
    if not dirExists(testsDir):
      displayError("No tests directory in " & projectRoot)
      quit(1)
    var testFiles: seq[string] = @[]
    for kind, path in walkDir(testsDir):
      if kind == pcFile and path.endsWith(".nim") and
          path.extractFilename.startsWith("t"):
        testFiles.add(path)
    testFiles.sort()
    if testFiles.len == 0:
      displayError("No test modules found in " & testsDir)
      quit(1)
    var sharedArgs: seq[string] = @[]
    for f in testPathParts:
      sharedArgs.add(f)
    for f in getEnv("__CLUE_DEFINES").split(" "):
      if f.len > 0: sharedArgs.add(f)
    for f in nimFlags:
      sharedArgs.add(f)
    var failed: seq[string] = @[]
    var passed = 0
    for testPath in testFiles:
      let name = testPath.extractFilename.changeFileExt("")
      displayInfo("Compiling " & name & ".nim (" & backend & " backend)...")
      let outFile = getTempDir() / ("clue_test_" & name)
      var args = @[backend, "-r", "--path:" & projectRoot]
      for f in sharedArgs:
        args.add(f)
      args.add("--out:" & outFile)
      args.add(testPath)
      var nimonyProcess = startProcess(nimBin, args = args,
        workingDir = projectRoot, options = {poParentStreams})
      let nimonyCode = nimonyProcess.waitForExit()
      nimonyProcess.close()
      if nimonyCode != 0:
        displayError("Test '" & name & "' failed (exit " & $nimonyCode & ")")
        failed.add(name)
      else:
        displaySuccess("OK: " & name)
        inc passed
    discard runNimscriptHook(nimblePath, "test", before=false)
    if failed.len > 0:
      displayError($failed.len & " test(s) failed: " & failed.join(", "))
      quit(1)
    displaySuccess("All " & $passed & " test(s) passed!")
    return

  let testRunnerCode = """import os, osproc, strutils, terminal, algorithm, json

# Mirrors nimble's tester contract: compile and run every test binary with
# the package root as working directory, so tests can open fixtures via
# relative paths like "tests"/"data". $projectDir stays the test file's own
# directory, letting nim pick up tests/config.nims plus the root config.nims.
proc resolveNimBin(root: string): string =
  let venvConfig = root / ".env" / "venv.json"
  if fileExists(venvConfig):
    try:
      let config = parseFile(venvConfig)
      let nimBin = config["nim_bin"].getStr()
      if nimBin.len > 0 and dirExists(nimBin):
        let nimExe = nimBin / "nim"
        if fileExists(nimExe):
          return nimExe
    except CatchableError:
      discard
  let nimPath = findExe("nim")
  if nimPath.len > 0:
    return nimPath
  # clue-managed active toolchain (~/.clue/toolchains/current holds a version)
  let clueCurrent = getHomeDir() / ".clue" / "toolchains" / "current"
  if fileExists(clueCurrent):
    try:
      let ver = readFile(clueCurrent).strip()
      when defined(windows):
        let clueBin = getHomeDir() / ".clue" / "toolchains" /
          ("nim-" & ver) / "bin" / "nim.exe"
      else:
        let clueBin = getHomeDir() / ".clue" / "toolchains" /
          ("nim-" & ver) / "bin" / "nim"
      if fileExists(clueBin):
        return clueBin
    except CatchableError:
      discard
  # choosenim active toolchain (~/.choosenim/current holds a path)
  let choosenimCurrent = getHomeDir() / ".choosenim" / "current"
  if fileExists(choosenimCurrent):
    try:
      let p = readFile(choosenimCurrent).strip()
      when defined(windows):
        let choosenimBin = p / "bin" / "nim.exe"
      else:
        let choosenimBin = p / "bin" / "nim"
      if fileExists(choosenimBin):
        return choosenimBin
    except CatchableError:
      discard
  "nim"

var currentProcess: Process

proc handleSigint() {.noconv.} =
  if currentProcess != nil:
    currentProcess.kill()
  quit(1)

setControlCHook(handleSigint)

let parts = commandLineParams()
let extraFlags = if parts.len > 0: parts[0] else: ""
let nimFlags = if parts.len > 1: parts[1] else: ""
let backend = if parts.len > 2: parts[2] else: "c"
let projectRoot = if parts.len > 3: parts[3] else: getCurrentDir()
let nimBin = if parts.len > 4: parts[4] else: resolveNimBin(projectRoot)
let testsDir = projectRoot / "tests"
var failed: seq[string]
var passed: int

var testFiles: seq[string]
for kind, path in walkDir(testsDir):
  if kind == pcFile and path.endsWith(".nim") and path.extractFilename.startsWith("t"):
    testFiles.add(path)
testFiles.sort()

for testPath in testFiles:
  let name = testPath.extractFilename.changeFileExt("")
  styledEcho fgCyan, "Compiling ", name, ".nim (" & backend & " backend)"
  let outFile = getTempDir() / ("clue_test_" & name)
  var args = @[backend, "-r", "--path:" & projectRoot]
  if extraFlags.len > 0:
    for f in extraFlags.split(" "):
      if f.len > 0: args.add(f)
  if nimFlags.len > 0:
    for f in nimFlags.split(" "):
      if f.len > 0: args.add(f)
  args.add("--out:" & outFile)
  args.add(testPath)
  currentProcess = startProcess(nimBin, args = args,
    workingDir = projectRoot, options = {poParentStreams})
  let code = currentProcess.waitForExit()
  currentProcess.close()
  if code != 0:
    styledEcho fgRed, "FAILED: ", name
    failed.add(name)
  else:
    styledEcho fgGreen, "OK: ", name
    inc passed

if failed.len > 0:
  styledEcho fgRed, $failed.len & " test(s) failed: " & failed.join(", ")
  quit(1)
else:
  styledEcho fgGreen, "All " & $passed & " test(s) passed!"
"""
  let projectName = pkgDir.lastPathPart()
  let buildTempDir = clueBuildTempPath / projectName
  discard existsOrCreateDir(clueBuildTempPath)
  discard existsOrCreateDir(buildTempDir)

  # Copy config.nims and nimble.paths so the Nim compiler resolves imports
  let srcConfig = pkgDir / "config.nims"
  let srcPaths = pkgDir / "nimble.paths"
  if fileExists(srcConfig):
    copyFile(srcConfig, buildTempDir / "config.nims")
  if fileExists(srcPaths):
    copyFile(srcPaths, buildTempDir / "nimble.paths")

  let runnerNim = buildTempDir / "clue_test_runner.nim"
  let runnerOut = buildTempDir / "clue_test_runner"
  writeFile(runnerNim, testRunnerCode)
  let (buildOutput, buildCode) = execCmdEx(
    nimBin & " c" & defaultVerbosityFlag() & " --out:" & runnerOut & " " & runnerNim)
  removeFile(runnerNim)
  if buildCode != 0:
    removeDir(buildTempDir)
    displayError("Failed to compile test runner: " & buildOutput)
    quit(1)
  let runnerNimFlags = nimFlags.join(" ") & defaultColorsFlag(nimFlags.join(" ")) &
    defaultVerbosityFlag(nimFlags.join(" "))
  let exitCode = execCmd(runnerOut.quoteShell & " " & depFlags.quoteShell &
    " " & runnerNimFlags.quoteShell & " " & backend.quoteShell &
    " " & projectRoot.quoteShell & " " & nimBin.quoteShell)
  when defined(windows):
    # Windows (and especially emulated ARM/Prism + AV/indexer) may briefly
    # hold the image lock after the process exits: retry instead of failing
    # a green run. Nim appends .exe to --out on Windows, so delete it
    # explicitly; the extensionless removeFile below is a no-op there.
    let runnerExe = runnerOut.addFileExt("exe")
    for i in 0 .. 40:
      try:
        if fileExists(runnerExe): removeFile(runnerExe)
        break
      except OSError:
        if i == 40: raise
        sleep(250)
    try: removeFile(runnerOut) except OSError: discard
    for i in 0 .. 40:
      try:
        removeDir(buildTempDir)
        break
      except OSError:
        if i == 40: raise
        sleep(250)
  else:
    removeFile(runnerOut)
    removeDir(buildTempDir)

  # After test hook (runs even if tests failed)
  discard runNimscriptHook(nimblePath, "test", before=false)

  if exitCode != 0:
    displayError("Tests failed (exit " & $exitCode & ")", quitProcess = true)

proc checkCommand*(v: Values) =
  ## Checks the project for syntax and semantics
  let pkgDir = getCurrentDir()
  let projectFs = newProjectDisk()
  let nimblePath = findNimbleFile(pkgDir, getClueCfg(), projectFs)
  if nimblePath.len == 0:
    displayError("No .nimble file found in " & pkgDir, quitProcess = true)
    return

  let useNimony = v.has("--useNimony")
  let nimBin = resolveNimBin(useNimony)
  let nimFlags = extras.join(" ")
  let nimble = parseNimbleFile(nimblePath)
  let pkgName = nimblePath.extractFilename.changeFileExt("")
  checkNimConstraint(nimble, useNimony)

  var activeRootFeatures: seq[string]
  if v.has("--features"):
    activeRootFeatures = parseFeatureFlags(v.get("--features").getStr)
  if "dev" notin activeRootFeatures:
    activeRootFeatures.add("dev")

  let srcDir =
    if nimble.srcDir.len > 0: nimble.srcDir
    else: "src"

  # Target files: explicit argument, otherwise every declared binary.
  var targets: seq[string]
  if v.has("file"):
    targets.add(v.get("file").getStr)
  else:
    for bin in nimble.bin:
      targets.add(pkgDir / srcDir / bin.addFileExt("nim"))

  if targets.len == 0:
    displayInfo("Nothing to check")
    return

  let (depPathFlags, featureDefines) =
    collectPathsWithLock(nimblePath.parentDir(), nimble, activeRootFeatures,
      pkgName, false, useNimony)
  # Self first, same as `clue build` (see buildCommand).
  var pathFlags = selfImportPaths(pkgDir, nimble).mapIt("--path:" & it)
  for f in depPathFlags:
    if f notin pathFlags:
      pathFlags.add(f)
  let toolchainFlags = defaultToolchainFlags(nimFlags)

  var checkFailed = false
  for target in targets:
    let flags = " " & pathFlags.join(" ") & featureDefines &
      pkgVersionDefine(nimble, nimFlags) &
      defaultColorsFlag(nimFlags, useNimony) & " " & nimFlags & toolchainFlags
    let cmd = &"{nimBin} check{flags} {target}"
    let (output, exitCode) = execCmdEx(cmd)
    if exitCode != 0:
      writeRaw(output)
      displayError("Check failed for " & target)
      checkFailed = true
    elif v.has("--verbose") and v.get("--verbose").getBool:
      writeRaw(output)
    else:
      displaySuccess("Checked " & target)

  if checkFailed:
    quit(1)
