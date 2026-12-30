## Tests for nimble before/after hooks (`before install:`, `after build:`,
## and friends) across `clue build` and `clue install`.
##
## Hook bodies run through real nimscript (`nim e`), so fixtures are tiny
## real packages whose hooks echo markers (success paths) or `quit(3)`
## (failure paths). Install tests run under a sandbox HOME so the real
## registry is never touched.

import std/[os, osproc, strutils, unittest]
import cli_helpers
import clue/commands/nimscript

when not defined(windows):
  proc hookNimble(hooks: string): string =
    """# Package

version       = "0.1.0"
author        = "Test"
description   = "hooks fixture"
license       = "MIT"
srcDir        = "src"
bin           = @["demo"]

requires "nim >= 2.0.0"

""" & hooks & "\n"

  const okHooks = """before build:
  echo "MARKER buildBefore"

after build:
  echo "MARKER buildAfter"

before install:
  echo "MARKER installBefore"

after install:
  echo "MARKER installAfter"
"""

  const failHooks = """before build:
  echo "MARKER buildBefore"
  quit(3)

after build:
  echo "MARKER buildAfter"

before install:
  echo "MARKER installBefore"
  quit(3)

after install:
  echo "MARKER installAfter"
"""

  proc hookFixture(name, hooks: string): string =
    let d = getTempDir() / ("clue_cli_hooks_" & name & "_" & $getCurrentProcessId())
    removeDir(d)
    createDir(d / "src")
    writeFile(d / "demo.nimble", hookNimble(hooks))
    writeFile(d / "src" / "demo.nim", "echo \"hi\"\n")
    d

  proc withSandboxHome(d: string, body: proc()) =
    let home = d / "home"
    createDir(home)
    let prev = getEnv("HOME")
    putEnv("HOME", home)
    try:
      body()
    finally:
      if prev.len > 0:
        putEnv("HOME", prev)
      else:
        delEnv("HOME")

  suite "nimscript hooks: hasNimscriptHook scan":
    test "matches the canonical hook spellings":
      let d = hookFixture("scan", okHooks)
      defer: removeDir(d)
      let p = d / "demo.nimble"
      check hasNimscriptHook(p, "build", before = true)
      check hasNimscriptHook(p, "build", before = false)
      check hasNimscriptHook(p, "install", before = true)
      check hasNimscriptHook(p, "install", before = false)
      check not hasNimscriptHook(p, "test", before = true)

    test "tolerates spacing, indentation and comments":
      let d = getTempDir() / ("clue_cli_hooks_scan2_" & $getCurrentProcessId())
      removeDir(d)
      createDir(d)
      defer: removeDir(d)
      let p = d / "demo.nimble"
      writeFile(p, """# before install: (comment, must not match)
version = "0.1.0"
  before install :
    discard
after   build:
  discard
before test:
  discard
""")
      check hasNimscriptHook(p, "install", before = true)
      check hasNimscriptHook(p, "build", before = false)
      check not hasNimscriptHook(p, "install", before = false)
      check hasNimscriptHook(p, "test", before = true)
      let q = d / "empty.nimble"
      writeFile(q, "version = \"0.1.0\"\n")
      check not hasNimscriptHook(q, "install", before = true)
      check not hasNimscriptHook(q, "build", before = false)

  suite "cli hooks: build":
    test "runs before and after build hooks around the compile":
      let d = hookFixture("build", okHooks)
      defer: removeDir(d)
      let (code, outp) = runClue("build", dir = d)
      checkpoint outp
      check code == 0
      check outp.contains("MARKER buildBefore")
      check outp.contains("MARKER buildAfter")
      check fileExists(d / "bin" / "demo")

    test "aborts without building when the before build hook fails":
      let d = hookFixture("buildfail", failHooks)
      defer: removeDir(d)
      let (code, outp) = runClue("build", dir = d)
      checkpoint outp
      check code != 0
      check outp.contains("MARKER buildBefore")
      check not outp.contains("MARKER buildAfter")
      check not fileExists(d / "bin" / "demo")

  suite "cli hooks: install":
    test "install --build runs install hooks around build hooks":
      let d = hookFixture("install", okHooks)
      defer: removeDir(d)
      withSandboxHome(d):
        proc() =
          let (code, outp) = runClue("install", "--build", dir = d)
          checkpoint outp
          check code == 0
          check outp.contains("MARKER installBefore")
          check outp.contains("MARKER buildBefore")
          check outp.contains("MARKER buildAfter")
          check outp.contains("MARKER installAfter")
          let iBefore = outp.find("MARKER installBefore")
          let bBefore = outp.find("MARKER buildBefore")
          let bAfter = outp.find("MARKER buildAfter")
          let iAfter = outp.find("MARKER installAfter")
          check iBefore >= 0 and iBefore < bBefore and bBefore < bAfter and
            bAfter < iAfter

    test "aborts the install when the before install hook fails":
      let d = hookFixture("installfail", failHooks)
      defer: removeDir(d)
      withSandboxHome(d):
        proc() =
          let (code, outp) = runClue("install", dir = d)
          checkpoint outp
          check code != 0
          check outp.contains("MARKER installBefore")
          check not outp.contains("MARKER installAfter")
          check not outp.contains("Installed demo@")
