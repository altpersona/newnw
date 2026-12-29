## Script host (M1.5): runs fixture scripts with resource-based ExecuteScript,
## logging natives, and graceful stop at unimplemented natives.

import std/[options, strutils]

import neverwinter/resman
import newnw/[ncs, nwvm, natives]

type
  ScriptHost* = ref object
    ctx*: EngineCtx
    vm*: Vm
    resolver*: proc (name: string): Option[string]
    lookup2da*: proc (sheet, column: string, row: int): string
    errors*: seq[string]
    stoppedAt*: string
    depth*: int
    maxDepth*: int

proc execScript*(host: ScriptHost, name: string, targetRaw: uint32)

proc newScriptHost*(resolver: proc (name: string): Option[string],
                    moduleName = "Module", moduleTag = "module",
                    withPlaceholderArea = true): ScriptHost =
  let ctx = newEngineCtx()
  discard ctx.addObject(okModule, moduleTag, moduleName, "module")
  if withPlaceholderArea:
    discard ctx.addObject(okArea, "area", "Area", "area")
  let vm = newVm()
  installV1Natives(vm, ctx)
  let host = ScriptHost(ctx: ctx, vm: vm, resolver: resolver, errors: @[],
                        maxDepth: 32,
                        lookup2da: proc (s, c: string, r: int): string = "")

  vm.defineNative(8'u16, "ExecuteScript", @[nkString, nkObject], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      host.execScript(args[0].strVal.toLowerAscii, args[1].objVal)
      vmInt(0))
  vm.defineNative(374'u16, "SendMessageToPC", @[nkObject, nkString], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue = vmInt(0))
  vm.defineNative(526'u16, "FloatingTextStringOnCreature",
    @[nkString, nkObject, nkInt, nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue = vmInt(0))
  vm.defineNative(560'u16, "WriteTimestampedLogEntry", @[nkString], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      host.ctx.logs.add args[0].strVal
      vmInt(0))
  vm.defineNative(710'u16, "Get2DAString",
    @[nkString, nkString, nkInt], nrString,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmString(host.lookup2da(args[0].strVal, args[1].strVal,
                              int(args[2].intVal))))
  vm.defineNative(61'u16, "GetStringLowerCase", @[nkString], nrString,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmString(args[0].strVal.toLowerAscii))
  vm.defineNative(230'u16, "IntToFloat", @[nkInt], nrFloat,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      vmFloat(float32(args[0].intVal)))
  vm.defineNative(233'u16, "StringToFloat", @[nkString], nrFloat,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      var f = 0.0'f32
      try: f = parseFloat(args[0].strVal.strip)
      except ValueError: discard
      vmFloat(f))
  vm.defineNative(561'u16, "GetModuleName", @[], nrString,
    proc (vm: Vm, args: seq[VmValue]): VmValue =
      let o = host.ctx.getObj(host.ctx.moduleId)
      vmString(o.name))
  vm.defineNative(881'u16, "SetAbilityBonusLimit", @[nkInt], nrVoid,
    proc (vm: Vm, args: seq[VmValue]): VmValue = vmInt(0))
  result = host

proc runBytes(host: ScriptHost, bytes: string, label: string,
              state = ScriptState()): VmValue =
  var prog: NcsProgram
  try:
    prog = loadNcs(bytes)
  except CatchableError as e:
    host.errors.add(label & ": decode: " & e.msg)
    return vmInt(0)
  try:
    let s = newScript(host.vm, prog)
    result = execute(host.vm, s, state)
  except VmError as e:
    host.errors.add(label & ": " & e.msg)
    host.stoppedAt = label
    result = vmInt(0)

proc execScript*(host: ScriptHost, name: string, targetRaw: uint32) =
  if host.depth >= host.maxDepth:
    host.errors.add("ExecuteScript depth exceeded: " & name)
    host.stoppedAt = name
    return
  let bytesOpt = host.resolver(name)
  if bytesOpt.isNone:
    # ExecuteScript on a missing script is a silent no-op in the engine
    # (module authors call optional hook scripts that may not exist).
    return
  let target = if targetRaw == 0: host.ctx.events.selfId
               else: resolveObj(host.ctx, targetRaw)
  let saved = host.ctx.events
  host.ctx.events = EventArgs(kind: saved.kind,
    selfId: (if target == 0: saved.selfId else: target),
    otherId: saved.otherId, spellTargetId: saved.spellTargetId,
    speakerId: saved.speakerId)
  inc host.depth
  try:
    discard host.runBytes(bytesOpt.get(), name)
  finally:
    dec host.depth
    host.ctx.events = saved

proc runNamed*(host: ScriptHost, name: string): bool =
  ## Runs a script by resref as a fresh script run under the current event
  ## context. False when the script does not exist.
  let bytesOpt = host.resolver(name.toLowerAscii)
  if bytesOpt.isNone:
    host.errors.add("script not found: " & name)
    return false
  discard host.runBytes(bytesOpt.get(), name)
  result = true

proc runNamedValue*(host: ScriptHost, name: string): tuple[found: bool,
                                                           value: VmValue] =
  ## Runs a script by resref and returns its VM result (condition scripts).
  ## `found` is false when the script does not exist; the error is recorded.
  let bytesOpt = host.resolver(name.toLowerAscii)
  if bytesOpt.isNone:
    host.errors.add("script not found: " & name)
    return (false, vmInt(0))
  (true, host.runBytes(bytesOpt.get(), name))

proc runAction*(host: ScriptHost, a: VmAction): VmValue =
  ## Runs a captured action (delayed or assigned) on its frame snapshot.
  try:
    result = executeAction(host.vm, a)
  except VmError as e:
    host.errors.add("action@" & $a.entryOffset & ": " & e.msg)
    host.stoppedAt = "action@" & $a.entryOffset
    result = vmInt(0)

proc runEntry*(host: ScriptHost, scriptName: string,
               selfId: uint32 = 0): VmValue =
  ## Runs a script entry on the host (self defaults to the module object).
  let target = if selfId == 0: host.ctx.moduleId else: selfId
  host.ctx.events = EventArgs(kind: evModuleLoad, selfId: target)
  let bytesOpt = host.resolver(scriptName.toLowerAscii)
  if bytesOpt.isNone:
    host.errors.add("entry script not found: " & scriptName)
    host.stoppedAt = scriptName
    return vmInt(0)
  host.runBytes(bytesOpt.get(), scriptName)
