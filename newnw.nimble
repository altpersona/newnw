version       = "0.10.0"
author        = "altpersona"
description   = "Ground-up Neverwinter Nights engine replacement (content-first)"

requires "nim >= 2.0.0"
requires "db_connector >= 0.1.0"

srcDir = "src"
binDir = "bin"
bin = @["newnw"]

task test, "Run tests":
  exec "nim c -r tests/all.nim"
