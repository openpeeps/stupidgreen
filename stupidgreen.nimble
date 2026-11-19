# Package

version       = "0.1.0"
author        = "OpenPeeps"
description   = "A fast static site generator for cool kids!"
license       = "MIT"
srcDir        = "src"
bin           = @["stupidgreen"]
binDir        = "build"

# Dependencies

requires "nim >= 2.0.0"
requires "supranim >= 0.1.11"
requires "tim >= 0.2.10"
requires "marvdown >= 0.1.2"
requires "sweetsyntax >= 0.2.1"
requires "openparser >= 0.3.5"
requires "watchout >= 0.2.2"
requires "iconim >= 0.1.0"
requires "activitypub >= 0.1.0"
requires "squeezy >= 0.1.1"
requires "striptease >= 0.2.0"
requires "image >= 0.1.0"
requires "checksums >= 0.2.0"
requires "ogimage >= 0.1.0"

# Supra is not really a dependency but we want to ensure
# it's available when building the release version of StupidGreen
# so we can use Supra's CLI `bundle` command to bundle static
# assets into the executable.
requires "supra >= 0.1.2"
