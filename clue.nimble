# Package

version       = "0.3.15"
author        = "OpenPeeps"
description   = "A DFS package manager for Nim development"
license       = "MIT"
srcDir        = "src"
binDir        = "bin"
bin           = @["clue"]

installDirs = @["clue"]

# Dependencies

requires "nim >= 2.2.12"
requires "semver >= 1.2.3"
requires "threading >= 0.3.0"
requires "boogie >= 0.2.2"
requires "openparser >= 0.4.8"
requires "sweetsyntax >= 0.2.5"
requires "datpkgr >= 0.1.16"
requires "flysystem >= 0.2.3"
