## CLI tests for `clue choosenim` — install/activate prebuilt Nim SDKs.
##
## A fake `curl` on PATH serves fixture archives (and a matching
## sha256sums.txt) built in-test, and a fake `git` answers `ls-remote`
## with canned tags, so no network is needed. HOME points at a temp dir
## so toolchains land in <tmp>/.clue/toolchains.

import std/[os, osproc, strutils, sequtils, unittest]
import cli_helpers

when not defined(windows):
  proc assetSuffix(): string =
    when defined(linux):
      when defined(arm64): "linux_arm64.tar.xz"
      else: "linux_x64.tar.xz"
    elif defined(macosx):
      when defined(arm64): "macosx_arm64.tar.xz"
      else: "macosx_x64.tar.xz"
    else: "unknown.tar.xz"

  proc assetName(version: string): string =
    "nim-" & version & "-" & assetSuffix()

  proc buildFixture(d, version: string) =
    ## Fake toolchain archive `fixtures/nim-<ver>-<suffix>.tar.xz` holding
    ## a stub `bin/nim` that reports its version.
    let root = d / "src" / ("nim-" & version)
    createDir(root / "bin")
    let stub = root / "bin" / "nim"
    writeFile(stub, "#!/bin/sh\necho \"Nim Compiler Version " & version &
      "\"\nexit 0\n")
    inclFilePermissions(stub, {fpUserExec, fpGroupExec, fpOthersExec})
    createDir(d / "fixtures")
    let archive = d / "fixtures" / assetName(version)
    let (outp, code) = execCmdEx("tar cJf " & archive.quoteShell &
      " -C " & (d / "src").quoteShell & " " & ("nim-" & version).quoteShell)
    doAssert code == 0, "tar cJf failed: " & outp

  proc choosenimFixture(name: string): tuple[dir, home, log: string] =
    let d = getTempDir() / ("clue_cli_choosenim_" & name & "_" &
      $getCurrentProcessId())
    removeDir(d)
    createDir(d)
    let shimDir = d / "shims"
    createDir(shimDir)
    let log = d / "calls.log"
    writeFile(log, "")
    # Fake curl: copies fixtures/<asset> beside -o; for sha256sums.txt
    # emits the correct hash of the requested version's archive.
    writeFile(shimDir / "curl", """#!/bin/sh
out=""
url=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
  esac
done
echo "curl $url" >> LOGPATH
base=$(basename "$url")
if [ "$base" = "sha256sums.txt" ]; then
  ver=$(printf "%s" "$url" | sed -n 's|.*/v\([0-9][0-9.]*\)/.*|\1|p')
  asset="nim-${ver}-SUFFIX"
  hash=$(shasum -a 256 "FIXDIR/$asset" 2>/dev/null | awk '{print $1}')
  if [ -z "$hash" ]; then hash=$(sha256sum "FIXDIR/$asset" | awk '{print $1}'); fi
  printf "%s  %s\n" "$hash" "$asset" > "$out"
else
  cp "FIXDIR/$base" "$out"
fi
""".replace("LOGPATH", log.quoteShell)
      .replace("FIXDIR", (d / "fixtures"))
      .replace("SUFFIX", assetSuffix()))
    inclFilePermissions(shimDir / "curl", {fpUserExec, fpGroupExec, fpOthersExec})
    # Fake git: canned ls-remote tags for the available-versions error.
    writeFile(shimDir / "git", """#!/bin/sh
if [ "$1" = "ls-remote" ]; then
  printf "aaa\trefs/tags/v9.9.8\nbbb\trefs/tags/v9.9.9\n"
  exit 0
fi
exit 1
""")
    inclFilePermissions(shimDir / "git", {fpUserExec, fpGroupExec, fpOthersExec})
    let home = d / "home"
    createDir(home)
    buildFixture(d, "9.9.9")
    buildFixture(d, "9.9.8")
    (d, home, log)

  proc withChoosenimEnv(d, home: string, body: proc()) =
    let prevPath = getEnv("PATH")
    let prevHome = getEnv("HOME")
    putEnv("PATH", d / "shims" & PathSep & prevPath)
    putEnv("HOME", home)
    try:
      body()
    finally:
      putEnv("PATH", prevPath)
      putEnv("HOME", prevHome)

  proc calls(log: string): seq[string] =
    readFile(log).splitLines().filterIt(it.len > 0)

  proc toolchains(home: string): string =
    home / ".clue" / "toolchains"

  suite "cli choosenim — prebuilt Nim SDKs":
    test "lists nothing installed on a fresh HOME":
      let (d, home, _) = choosenimFixture("empty")
      defer: removeDir(d)
      withChoosenimEnv(d, home):
        proc() =
          let (code, outp) = runClue("choosenim", dir = d)
          checkpoint outp
          check code == 0
          check "No Nim toolchains installed" in outp
          check "clue choosenim <version>" in outp

    test "installs, activates, shims and lists with *":
      let (d, home, _) = choosenimFixture("install")
      defer: removeDir(d)
      withChoosenimEnv(d, home):
        proc() =
          let (code, outp) = runClue("choosenim", "9.9.9", dir = d)
          checkpoint outp
          check code == 0
          check fileExists(toolchains(home) / "nim-9.9.9" / "bin" / "nim")
          check readFile(toolchains(home) / "current").strip() == "9.9.9"
          check fileExists(home / ".clue" / "bin" / "nim")
          let (lcode, lout) = runClue("choosenim", dir = d)
          checkpoint lout
          check lcode == 0
          check "* 9.9.9" in lout

    test "switches versions and does not re-download":
      let (d, home, log) = choosenimFixture("switch")
      defer: removeDir(d)
      withChoosenimEnv(d, home):
        proc() =
          let (c1, _) = runClue("choosenim", "9.9.9", dir = d)
          check c1 == 0
          let (c2, _) = runClue("choosenim", "9.9.8", dir = d)
          check c2 == 0
          check readFile(toolchains(home) / "current").strip() == "9.9.8"
          let downloads998 = calls(log).filterIt(
            it.contains(assetName("9.9.8"))).len
          check downloads998 == 1
          # Re-running the active version switches only, no new download.
          let (c3, out3) = runClue("choosenim", "9.9.8", dir = d)
          checkpoint out3
          check c3 == 0
          check calls(log).filterIt(
            it.contains(assetName("9.9.8"))).len == downloads998
          let (_, lout) = runClue("choosenim", dir = d)
          checkpoint lout
          check "* 9.9.8" in lout
          check "  9.9.9" in lout

    test "rejects non-exact versions":
      let (d, home, _) = choosenimFixture("alias")
      defer: removeDir(d)
      withChoosenimEnv(d, home):
        proc() =
          let (code, outp) = runClue("choosenim", "stable", dir = d)
          checkpoint outp
          check code != 0
          check "exact version" in outp

    test "missing prebuilt lists available versions":
      let (d, home, _) = choosenimFixture("missing")
      defer: removeDir(d)
      withChoosenimEnv(d, home):
        proc() =
          let (code, outp) = runClue("choosenim", "8.8.8", dir = d)
          checkpoint outp
          check code != 0
          check "Failed to download" in outp
          check "Available prebuilts: 9.9.9, 9.9.8" in outp
