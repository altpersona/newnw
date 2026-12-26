## newnw CLI entry point.

import std/[os, strutils]

import newnw/resman_cmd

const AppName = "newnw"
const AppVersion = "0.1.0"

const Usage = """
newnw - Neverwinter Nights engine replacement (content pipeline)

Usage:
  newnw --version
  newnw --help
  newnw resman stats --root <dir> [--language <lang>]
                     [--dirs <a,b,...>] [--erfs <a,b,...>]
"""

proc usage() =
  echo Usage.strip()

proc takeOption(args: seq[string], i: var int): string =
  ## Returns the value for a --flag that requires one, or "" if missing.
  if i + 1 < args.len:
    inc i
    return args[i]
  return ""

proc runResmanStats(args: seq[string]): int =
  var root = ""
  var language = "en"
  var extraDirs: seq[string] = @[]
  var extraErfs: seq[string] = @[]

  var i = 0
  while i < args.len:
    case args[i]
    of "--root": root = takeOption(args, i)
    of "--language": language = takeOption(args, i)
    of "--dirs":
      let v = takeOption(args, i)
      if v.len > 0:
        for d in v.split(","):
          if d.len > 0: extraDirs.add d
    of "--erfs":
      let v = takeOption(args, i)
      if v.len > 0:
        for e in v.split(","):
          if e.len > 0: extraErfs.add e
    else:
      stderr.writeLine("unknown option: " & args[i])
      return 2
    inc i

  if root.len == 0:
    if getEnv("NWN_ROOT").len > 0:
      root = getEnv("NWN_ROOT")
    else:
      stderr.writeLine("--root is required (or set NWN_ROOT)")
      return 2

  try:
    let rm = buildResman(root, language, extraDirs, extraErfs)
    let stats = collectStats(rm)
    echo "root: ", root
    stdout.write(formatStats(stats))
    stdout.write(formatContainers(rm))
    result = 0
  except CatchableError as e:
    stderr.writeLine("newnw: ", e.msg)
    result = 1

proc main(): int =
  let args = commandLineParams()
  if args.len == 0 or args[0] in ["-h", "--help"]:
    usage()
    return 0
  if args[0] in ["-v", "--version"]:
    echo AppName & " " & AppVersion
    return 0
  if args[0] == "resman" and args.len >= 2 and args[1] == "stats":
    return runResmanStats(args[2 .. ^1])
  stderr.writeLine("unknown command; try --help")
  return 2

when isMainModule:
  quit(main())
