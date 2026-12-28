import std/[unittest, strutils]

import neverwinter/nwscript/nwasm
import newnw/[oracle, runner]

proc u16be(v: uint16): string =
  result = newString(2)
  result[0] = char(v shr 8)
  result[1] = char(v and 0xff)

proc i32be(v: int32): string =
  let u = cast[uint32](v)
  u16be(uint16(u shr 16)) & u16be(uint16(u and 0xffff))

type Asm = object
  bytes: string

proc emit(a: var Asm, op: Opcode, aux: Auxcode = Auxcode.NONE,
          extra = ""): int =
  result = a.bytes.len
  a.bytes.add chr(ord(op)) & chr(ord(aux)) & extra

proc cI(a: var Asm, v: int32): int =
  a.emit(CONSTANT, TYPE_INTEGER, i32be(v))

proc cS(a: var Asm, s: string): int =
  a.emit(CONSTANT, TYPE_STRING, u16be(uint16(s.len)) & s)

proc act(a: var Asm, cmd: uint16, argc: uint8): int =
  a.emit(EXECUTE_COMMAND, TYPE_VOID, u16be(cmd) & chr(argc))

const NwnxPrefix = "I [19:05:24] [NWNX_ServerLogRedirector] [ServerLogRedirector.cpp:29] (Server) "

proc nline(s: string): string = NwnxPrefix & s

suite "oracle normalization / diff / runner":
  test "normalizeOracleLog strips prefixes, headers, noise, duplicates":
    let text = "I [19:05:17] [NWNX_Core] [NWNXCore.cpp:673] Loading NWNX.\n" &
      NwnxPrefix & "--------------------------------------\n" &
      NwnxPrefix & "Messages for:\n" &
      NwnxPrefix & "Sat Dec 26 19:06:04 2026\n" &
      NwnxPrefix & "Module 2da cache fingerprint: X\n" &
      NwnxPrefix & "PersonalSwitch Running\n" &
      NwnxPrefix & "PersonalSwitch Running\n" &
      "[Sat Dec 26 19:05:25] PersonalSwitch Running\n" &
      NwnxPrefix & "Removing old PRC version databases\n" &
      NwnxPrefix & "Server shutting down\n"
    check normalizeOracleLog(text) == @[
      "PersonalSwitch Running",
      "Removing old PRC version databases",
      "Server shutting down"]

  test "annotations filter events by side":
    let anns = @[Annotation(contains: "PersonalSwitch", side: "oracle",
                            reason: "startup noise")]
    let ev = @["PersonalSwitch Running", "Removing old PRC version databases"]
    check filterAnnotated(ev, "oracle", anns) == @[
      "Removing old PRC version databases"]
    check filterAnnotated(ev, "newnw", anns) == ev

  test "diffEvents clean and mismatch report":
    check diffEvents(@["a", "b"], @["a", "b"]).clean
    let d = diffEvents(@["a", "b"], @["a", "c"])
    check not d.clean
    check d.report.contains("- oracle: b")
    check d.report.contains("+ newnw:  c")

  test "runner executes NCS and captures PrintString/PrintInteger events":
    var a: Asm
    discard a.cS("hi"); discard a.act(1, 1)
    discard a.cI(3); discard a.act(4, 1)
    discard a.emit(RET)
    let r = runNcsBytes(a.bytes)
    check r.events == @["hi", "3"]
    let jl = eventsJsonl(r.events)
    check jl.contains("\"seq\":0")
    check jl.contains("\"event\":\"hi\"")
