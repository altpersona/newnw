import std/[unittest, os, tables, strutils]

import neverwinter/[resman, resdir, resref]
import newnw/layers
import newnw/resman_cmd
import contentdb_tests
import importer_tests
import dbcli_tests
import ncs_tests
import vm_tests
import natives_tests
import oracle_tests
import fixture_tests
import world_tests
import rules_tests
import combat_tests
import effects_tests
import items_tests
import bridge_tests
import save_tests
import space_tests
import interact_tests
import stats_tests
import cdkey_tests
import accounts_tests
import server_tests
import worldserver_tests
import soak_tests
import legacy_tests
import legacy_transport_tests
import legacy_objupdate_tests

proc newTempDir(tag: string): string =
  result = getTempDir() / ("newnw_test_" & tag & "_" & $getCurrentProcessId())
  if dirExists(result): removeDir(result)
  createDir(result)

proc makeTempFixture(): string =
  result = newTempDir("resman")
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

suite "resman layers":
  test "later hak wins; override beats hak":
    let base = newTempDir("priority")
    defer: removeDir(base)
    createDir(base / "hakA")
    createDir(base / "hakB")
    createDir(base / "ovr")
    writeFile(base / "hakA" / "probe.2da", "A")
    writeFile(base / "hakB" / "probe.2da", "B")
    writeFile(base / "ovr" / "probe.2da", "C")

    var s = newResStack()
    s.addLayer(dirLayer(base / "hakA", lkHak, 0))
    s.addLayer(dirLayer(base / "hakB", lkHak, 1))
    s.finish()
    let rr = newResolvedResRef("probe.2da")
    check s.rm[rr].isSome
    check s.rm[rr].get().readAll() == "B"
    check s.layers[0].kind == lkHak

    s.addLayer(dirLayer(base / "ovr", lkOverride, 0))
    s.finish()
    check s.layers[0].kind == lkOverride
    check s.rm[rr].get().readAll() == "C"

  test "layer signatures are stable and content-sensitive":
    let d = newTempDir("sig")
    defer: removeDir(d)
    createDir(d / "ovr")
    let f = d / "ovr" / "probe.2da"
    writeFile(f, "one")
    let l1 = dirLayer(d / "ovr", lkOverride, 0)
    let l2 = dirLayer(d / "ovr", lkOverride, 0)
    check l1.signature == l2.signature
    check l1.signature.len == 40
    check l1.sourceDate > 0

    writeFile(f, "two")
    let l3 = dirLayer(d / "ovr", lkOverride, 0)
    check l3.signature != l1.signature

    # files with unknown extensions are not part of the layer content
    writeFile(d / "ovr" / "notes.zzz", "junk")
    let l4 = dirLayer(d / "ovr", lkOverride, 0)
    check l4.signature == l3.signature

  test "user override shadows data/base (local assets; skipped if absent)":
    const root = "data/base"
    if not dirExists(root):
      skip()
    else:
      let plain = buildDefaultStack(root)
      let rr = newResolvedResRef("classes.2da")
      check plain.rm[rr].isSome
      check plain.rm[rr].get().readAll().startsWith("2DA")

      let ud = newTempDir("userdir")
      defer: removeDir(ud)
      createDir(ud / "override")
      writeFile(ud / "override" / "classes.2da", "OVERRIDE_MARKER\n")
      let shadowed = buildDefaultStack(root, userDir = ud)
      check shadowed.layers[0].kind == lkOverride
      check shadowed.layers[0].priority > plain.layers[0].priority
      check shadowed.rm[rr].isSome
      check shadowed.rm[rr].get().readAll() == "OVERRIDE_MARKER\n"
