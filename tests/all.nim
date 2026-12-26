import std/[unittest, os, tables, strutils]

import neverwinter/[resman, resdir]
import newnw/resman_cmd

proc makeTempFixture(): string =
  result = getTempDir() / "newnw_test_resman_" & $getCurrentProcessId()
  if dirExists(result): removeDir(result)
  createDir(result)
  writeFile(result / "alpha.nss", "void main() {}")
  writeFile(result / "alpha.ncs", "x")
  writeFile(result / "beta.2da", "2DA V2.0\n")
  writeFile(result / "gamma.tga", "t")

suite "resman stats":
  test "counts synthetic fixture by extension":
    let dir = makeTempFixture()
    defer: removeDir(dir)
    let rm = newResMan()
    rm.add(newResDir(dir))
    let stats = collectStats(rm)
    check stats.total == 4
    check stats.byExt["nss"] == 1
    check stats.byExt["ncs"] == 1
    check stats.byExt["2da"] == 1
    check stats.byExt["tga"] == 1
    let txt = formatStats(stats)
    check txt.startsWith("total: 4\n")
    check txt.contains("  nss 1\n")

  test "formatStats sorts counts descending":
    var s = ResmanStats(total: 5,
      byExt: {"a": 1, "b": 3, "c": 1}.toTable)
    let txt = formatStats(s)
    check txt.find("  b 3\n") < txt.find("  a 1\n")
    check txt.find("  a 1\n") < txt.find("  c 1\n")

  test "data/base parity (local assets; skipped if absent)":
    const root = "data/base"
    if not dirExists(root):
      skip()
    else:
      let stats = collectStats(buildResman(root))
      check stats.total == 99857
      check stats.byExt["mdl"] == 32832
      check stats.byExt["tga"] == 28231
      check stats.byExt["2da"] == 601
