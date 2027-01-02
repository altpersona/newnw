version       = "0.32.24"
author        = "altpersona"
description   = "Ground-up Neverwinter Nights engine replacement (content-first)"

requires "nim >= 2.0.0"
requires "db_connector >= 0.1.0"
requires "checksums >= 0.2.2"

srcDir = "src"
binDir = "bin"
bin = @["newnw"]

task test, "Run tests":
  exec "nim c -r tests/all.nim"
