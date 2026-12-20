# Clue - An alternative package manager for Nim development
#
# (c) 2026 George Lemon | MIT License
#          Made by Humans from OpenPeeps
#          https://github.com/openpeeps/clue

## Choosenim-like Nim SDK management: install prebuilt Nim toolchains
## from nimbase/nim-prebuilts into `~/.clue/toolchains` and activate one.
##
## `clue choosenim` lists installed versions (`*` = active);
## `clue choosenim <X.Y.Z>` downloads, verifies, installs and activates
## that exact version. The active marker is `~/.clue/toolchains/current`
## (version string); `resolveNimBin` falls back to it after PATH.

import std/[os, osproc, strutils]
import ../cli/cliutils
import ../pkgmanager/configs
import ../deploy/releases

const prebuiltsRepo = "nimbase/nim-prebuilts"
const prebuiltsBase = "https://github.com/" & prebuiltsRepo & "/releases/download/"

proc assetName(version: string): string =
  ## Release asset for the current platform/arch, e.g.
  ## `nim-2.4.4-macosx_arm64.tar.xz`.
  let base = "nim-" & version & "-"
  when defined(linux):
    when defined(arm64):
      base & "linux_arm64.tar.xz"
    else:
      base & "linux_x64.tar.xz"
  elif defined(macosx):
    when defined(arm64):
      base & "macosx_arm64.tar.xz"
    else:
      base & "macosx_x64.tar.xz"
  elif defined(windows):
    when defined(arm64):
      base & "windows_arm64.zip"
    else:
      base & "windows_x64.zip"
  else:
    {.error: "unsupported platform for clue choosenim".}

proc availablePrebuiltVersions(): seq[string] =
  ## Exact versions with a prebuilts release, newest first (via git tags,
  ## no API rate limit). Empty when git/network is unavailable.
  let (output, code) = execCmdEx("git ls-remote --tags https://github.com/" &
    prebuiltsRepo & " 2>/dev/null")
  if code != 0:
    return
  for line in output.splitLines():
    let ls = line.strip()
    let tab = ls.find('\t')
    if tab < 0:
      continue
    let refname = ls[tab + 1 .. ^1].strip()
    if refname.startsWith("refs/tags/v"):
      let ver = refname["refs/tags/v".len .. ^1]
      if isExactNimVersion(ver):
        result.add(ver)
  sortNimVersionsDesc(result)

proc failWithAvailable(msg: string) =
  displayError(msg)
  let avail = availablePrebuiltVersions()
  if avail.len > 0:
    displayInfo("Available prebuilts: " & avail.join(", "))
  quit(1)

proc sha256Of(path: string): string =
  ## SHA-256 hex digest via the platform tool (`shasum` on macOS,
  ## `sha256sum` on Linux); scans for the first 64-char hex token.
  for tool in ["shasum -a 256 ", "sha256sum ", "openssl dgst -sha256 "]:
    let (output, code) = execCmdEx(tool & quoteShell(path) & " 2>/dev/null")
    if code != 0:
      continue
    for tok in output.splitWhitespace():
      let t = tok.toLowerAscii()
      if t.len == 64 and t.allCharsInSet({'0'..'9', 'a'..'f'}):
        return t
  ""

proc ensureToolchainsDir() =
  ## Create `~/.clue/toolchains` step by step (existsOrCreateDir cannot
  ## create nested paths whose intermediate dirs are missing).
  discard existsOrCreateDir(getHomeDir() / ".clue")
  discard existsOrCreateDir(clueToolchainsDir())

proc refreshClueBinShim(version: string) =
  ## Point `~/.clue/bin/nim` at the active toolchain (POSIX only), so a
  ## terminal with `~/.clue/bin` on PATH follows `clue choosenim` too.
  ## Never clobbers a regular file the user placed there.
  when defined(posix):
    let shimDir = getHomeDir() / ".clue" / "bin"
    discard existsOrCreateDir(shimDir)
    let shim = shimDir / "nim"
    let target = clueNimBinFor(version)
    if symlinkExists(shim):
      try:
        removeFile(shim)
        createSymlink(target, shim)
      except OSError:
        discard
    elif not fileExists(shim):
      try:
        createSymlink(target, shim)
      except OSError:
        discard

proc activateNim(version: string) =
  ensureToolchainsDir()
  writeFile(clueToolchainsDir() / "current", version & "\n")
  refreshClueBinShim(version)

proc listNimToolchains() =
  let versions = installedClueNimVersions()
  let active = activeClueNimVersion()
  if versions.len == 0:
    displayInfo("No Nim toolchains installed in " & clueToolchainsDir())
    displayInfo("Install one with: clue choosenim <version>")
    return
  echo label("Nim toolchains") & grey(" (" & clueToolchainsDir() & ")")
  for ver in versions:
    if ver == active:
      echo "* " & ver
    else:
      echo "  " & ver

proc findExtractedRoot(extractedDir, version: string): string =
  ## Toolchain root inside the extracted archive: normally the top-level
  ## `nim-<ver>/` dir; otherwise the grandparent of the nim binary.
  let expected = extractedDir / ("nim-" & version)
  if dirExists(expected):
    return expected
  for f in walkDirRec(extractedDir):
    if f.extractFilename == nimExeName():
      return f.parentDir.parentDir
  ""

proc installNim(version: string) =
  var ver = version.strip()
  if ver.len > 1 and ver[0] == 'v' and ver[1] in {'0'..'9'}:
    ver = ver[1 .. ^1]
  if not isExactNimVersion(ver):
    displayError("choosenim needs an exact version like 2.4.4, got: " &
      version)
    quit(1)

  let dest = clueToolchainDir(ver)
  let destBin = clueNimBinFor(ver)
  if fileExists(destBin):
    activateNim(ver)
    displaySuccess("Nim " & ver & " already installed, now active")
    return
  if dirExists(dest):
    # Partial/corrupt install from an interrupted run: start clean.
    removeDir(dest)

  let asset = assetName(ver)
  let url = prebuiltsBase & "v" & ver & "/" & asset
  ensureToolchainsDir()
  let stage = clueToolchainsDir() / (".staging-" & ver & "-" &
    $getCurrentProcessId())
  discard existsOrCreateDir(stage)
  defer: removeDir(stage)

  let archive = stage / asset
  displayInfo("Downloading Nim " & ver & " from " & url)
  if not downloadFile(url, archive):
    failWithAvailable("Failed to download " & url)

  # Verify against the release sha256sums.txt before extracting.
  let sumsPath = stage / "sha256sums.txt"
  if not downloadFile(prebuiltsBase & "v" & ver & "/sha256sums.txt", sumsPath):
    failWithAvailable("Failed to download sha256sums.txt for Nim " & ver)
  var expectedHash = ""
  for line in readFile(sumsPath).splitLines():
    let t = line.strip()
    if t.endsWith(asset):
      for tok in t.splitWhitespace():
        if tok.len == 64:
          expectedHash = tok.toLowerAscii()
  let actualHash = sha256Of(archive)
  if expectedHash.len == 0:
    failWithAvailable("No sha256 entry for " & asset & " in sha256sums.txt")
  if actualHash.len == 0 or actualHash != expectedHash:
    failWithAvailable("SHA-256 mismatch for " & asset &
      " (expected " & expectedHash & ", got " &
      (if actualHash.len > 0: actualHash else: "unavailable tool") & ")")

  let extractedDir = stage / "extracted"
  discard existsOrCreateDir(extractedDir)
  if not extractArchive(extractedDir, archive):
    displayError("Failed to extract " & archive, quitProcess = true)
  let root = findExtractedRoot(extractedDir, ver)
  if root.len == 0 or not fileExists(root / "bin" / nimExeName()):
    displayError("Archive " & asset & " contains no nim binary",
      quitProcess = true)

  when defined(posix):
    discard execCmdEx("chmod +x " & quoteShell(root / "bin" / nimExeName()) &
      " 2>/dev/null")

  # Sanity: the toolchain must run and report the requested version.
  let (verOut, verCode) = execCmdEx(quoteShell(root / "bin" / nimExeName()) &
    " --version 2>/dev/null")
  if verCode != 0:
    failWithAvailable("Installed Nim " & ver & " does not run on this machine")
  if ver notin verOut:
    displayWarning("Nim binary reports a different version: " &
      verOut.strip().splitLines()[0])

  try:
    moveDir(root, dest)
  except OSError as e:
    displayError("Failed to install toolchain to " & dest & ": " & e.msg,
      quitProcess = true)

  activateNim(ver)
  displaySuccess("Installed Nim " & ver & " -> " & dest & " (active)")
  displayInfo("Compiler: " & destBin)
  displayInfo("Pin a project with: clue venv --nim:" & ver)

proc choosenimCommand*(v: Values) =
  if v.has("version"):
    installNim(v.get("version").getStr())
  else:
    listNimToolchains()
