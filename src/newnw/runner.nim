## Script runner shared by CLI (`newnw script run`, `newnw verify`) and tests.

import std/json

import newnw/[ncs, nwvm, natives]

type
  RunResult* = object
    ctx*: EngineCtx
    vm*: Vm
    result*: VmValue
    events*: seq[string]

proc runNcsBytes*(bytes: string, moduleTag = "module",
                  moduleName = "Module", moduleResRef = "module",
                  areaTag = "area", areaName = "Area",
                  areaResRef = "area"): RunResult =
  ## Runs an NCS image as a module event with a default module + area and
  ## v1 natives; returns VM result, ctx and captured log events.
  let ctx = newEngineCtx()
  let modId = ctx.addObject(okModule, moduleTag, moduleName, moduleResRef)
  discard ctx.addObject(okArea, areaTag, areaName, areaResRef)
  let vm = newVm()
  installV1Natives(vm, ctx)
  let prog = loadNcs(bytes)
  let ev = EventArgs(kind: evModuleLoad, selfId: modId)
  let res = runEvent(ctx, vm, prog, ev, ScriptState())
  RunResult(ctx: ctx, vm: vm, result: res, events: ctx.logs)

proc runNcsFile*(path: string, moduleTag = "module",
                 moduleName = "Module", moduleResRef = "module",
                 areaTag = "area", areaName = "Area",
                 areaResRef = "area"): RunResult =
  runNcsBytes(readFile(path), moduleTag, moduleName, moduleResRef,
              areaTag, areaName, areaResRef)

proc eventsJsonl*(events: seq[string]): string =
  result = ""
  for i, e in events:
    result.add $(%* {"seq": i, "event": e}) & "\n"
