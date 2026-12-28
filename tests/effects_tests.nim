import std/[options, strutils, tables, unittest]

import neverwinter/nwscript/nwasm
import newnw/[ncs, nwvm, natives, rules, effects, combat, world]

proc mk2da(cols: openArray[string], rows: openArray[seq[string]]): string =
  result = "2DA V2.0\n\n" & cols.join(" ") & "\n"
  for i, row in rows:
    result.add $i
    for j in 0 ..< cols.len:
      let v = if j < row.len and row[j].len > 0: row[j] else: "****"
      result.add " " & v
    result.add "\n"

proc effectRules(): Rules

proc effectWorld(): World =
  newWorld(proc (name: string): Option[string] = none(string),
           rules = effectRules())

proc effectRules(): Rules =
  var tables = initTable[string, string]()
  var skills: seq[seq[string]] = @[]
  for i in 0 .. 16: skills.add @[]
  skills[5] = @["Hide", "DEX", "1", "1"]
  tables["skills"] = mk2da(["Label", "KeyAbility", "Untrained",
    "AllClassesCanUse"], skills)
  var icons: seq[seq[string]] = @[]
  for i in 0 .. 135:
    if i == 0: icons.add @[]
    else: icons.add @["ICON_" & $i, "ief_" & $i]
  tables["effecticons"] = mk2da(["Label", "Icon", "StrRef"], icons)
  newRules(proc (name: string): Option[string] =
    if tables.hasKey(name): some(tables[name]) else: none(string))

proc addHero(w: World, hp: int32 = 20, withRules: bool = false): uint32 =
  let ctx = w.host.ctx
  result = ctx.addObject(okCreature, "hero", "Hero", "hero", isPC = true)
  var ch = Character(race: 6,
    baseAbilities: [14'i32, 12, 12, 10, 10, 10],
    baseSkills: initTable[int32, int32](),
    effectSkills: initTable[int32, int32](),
    feats: @[], classes: @[], maxHp: hp, currentHp: hp,
    sizeCategory: SizeMedium)
  if withRules:
    ch.baseSkills[5] = 2
  ctx.chars[result] = ch

proc call(w: World, id: uint16, args: varargs[VmValue]): VmValue =
  w.host.vm.natives[id].handler(w.host.vm, @args)

proc effHandle(w: World, id: uint16, args: varargs[VmValue]): uint32 =
  let v = call(w, id, args)
  check v.kind == vkEffect
  v.effectVal

proc applyEff(w: World, tpl: uint32, target: uint32, durationType: int32,
              durationSec: float32 = 0.0'f32) =
  discard call(w, 220'u16, vmInt(durationType), vmEffect(tpl), vmObject(target),
               vmFloat(durationSec))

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

proc act(a: var Asm, cmd: uint16, argc: uint8): int =
  a.emit(EXECUTE_COMMAND, TYPE_VOID, u16be(cmd) & chr(argc))

proc ret(a: var Asm) = discard a.emit(RET)

proc runAsm(w: World, a: Asm) =
  let prog = loadNcs(a.bytes)
  w.dispatch(EventArgs(kind: evModuleLoad, selfId: w.host.ctx.moduleId),
             proc () = discard execute(w.host.vm, newScript(w.host.vm, prog),
                                       ScriptState()))

suite "effects core (M2.4)":

  test "templates: constructors, integer/string/tag/subtype queries":
    let w = effectWorld()
    let dmg = effHandle(w, 79'u16, vmInt(7), vmInt(8), vmInt(0))
    check dmg != 0
    check call(w, 170'u16, vmEffect(dmg), vmInt(1)).intVal == EffectTypeDamage
    check call(w, 170'u16, vmEffect(dmg), vmInt(0)).intVal ==
      EffectTypeInvalid  # legacy hidden type unless bAllTypes
    check call(w, 939'u16, vmEffect(dmg), vmInt(0)).intVal == 7
    check call(w, 939'u16, vmEffect(dmg), vmInt(1)).intVal == 8
    check call(w, 939'u16, vmEffect(dmg), vmInt(9)).intVal == 0

    check call(w, 90'u16, vmEffect(dmg)).intVal == SubtypeMagical
    let sn = call(w, 113'u16, vmEffect(dmg)).effectVal
    check sn == dmg
    check call(w, 90'u16, vmEffect(dmg)).intVal == SubtypeSupernatural
    check call(w, 114'u16, vmEffect(dmg)).effectVal == dmg
    check call(w, 90'u16, vmEffect(dmg)).intVal == SubtypeExtraordinary

    check call(w, 850'u16, vmEffect(dmg), vmString("curse")).effectVal == dmg
    check call(w, 849'u16, vmEffect(dmg)).strVal == "curse"
    check call(w, 1125'u16, vmEffect(dmg), vmInt(42)).effectVal == dmg
    check call(w, 305'u16, vmEffect(dmg)).intVal == 42
    check call(w, 88'u16, vmEffect(dmg)).intVal == 0   # template not applied
    check call(w, 89'u16, vmEffect(dmg)).intVal == -1

    let ic = effHandle(w, 959'u16, vmInt(12))
    check call(w, 170'u16, vmEffect(ic), vmInt(1)).intVal == EffectTypeIcon
    check call(w, 939'u16, vmEffect(ic), vmInt(0)).intVal == 12
    check call(w, 959'u16, vmInt(0)).effectVal == 0
    check call(w, 959'u16, vmInt(256)).effectVal == 0

    let heal = effHandle(w, 78'u16, vmInt(5))
    check call(w, 170'u16, vmEffect(heal), vmInt(1)).intVal == EffectTypeHeal
    let regen = effHandle(w, 164'u16, vmInt(2), vmFloat(3.0'f32))
    check call(w, 170'u16, vmEffect(regen), vmInt(1)).intVal ==
      EffectTypeRegenerate
    check call(w, 940'u16, vmEffect(regen), vmInt(0)).floatVal == 3.0'f32
    let summon = effHandle(w, 83'u16, vmString("wolf"), vmInt(0),
                           vmFloat(0.0'f32), vmInt(0), vmInt(0),
                           vmObject(ObjInvalidRaw2))
    check call(w, 170'u16, vmEffect(summon), vmInt(1)).intVal ==
      EffectTypeSummonCreature
    check call(w, 941'u16, vmEffect(summon), vmInt(0)).strVal == "wolf"
    check call(w, 942'u16, vmEffect(summon), vmInt(0)).objVal ==
      ObjInvalidRaw2
    check call(w, 958'u16, vmEffect(regen)).effectVal == regen
    check effectIconId(
      Effect(effectType: EffectTypeAcIncrease, hideIcon: true)) == 0

  test "instant effects: damage, heal, death, resurrection, visual event":
    let w = effectWorld()
    let ctx = w.host.ctx
    let hero = addHero(w, hp = 10)
    let dmg = effHandle(w, 79'u16, vmInt(4), vmInt(DamageTypeMagical),
                        vmInt(0))
    applyEff(w, dmg, hero, DurationTypeInstant)
    check ctx.chars[hero].currentHp == 6
    check call(w, 85'u16, vmObject(hero)).effectVal == 0   # instant not stored

    # Linked instant heal + visual effect both execute.
    let heal = effHandle(w, 78'u16, vmInt(5))
    let vis = effHandle(w, 180'u16, vmInt(321), vmInt(0), vmFloat(1.0'f32),
                        vmVector(0, 0, 0), vmVector(0, 0, 0))
    let linked = call(w, 199'u16, vmEffect(vis), vmEffect(heal))
    check linked.effectVal == heal
    applyEff(w, linked.effectVal, hero, DurationTypeInstant)
    check ctx.chars[hero].currentHp == 10   # capped at max
    check ctx.visualEvents.len == 1
    check ctx.visualEvents[0].vfxId == 321 and
          ctx.visualEvents[0].targetId == hero

    let death = effHandle(w, 133'u16, vmInt(0), vmInt(0))
    applyEff(w, death, hero, DurationTypeInstant)
    check creatureDead(ctx, hero)
    check call(w, 140'u16, vmObject(hero)).intVal == 1
    let res = effHandle(w, 82'u16)
    applyEff(w, res, hero, DurationTypeInstant)
    check not creatureDead(ctx, hero)
    check ctx.chars[hero].currentHp == 1

  test "AC/attack/damage/save/ability/skill modifiers and RemoveEffect":
    let w = effectWorld()
    let ctx = w.host.ctx
    let rules = effectRules()
    let hero = addHero(w, hp = 20, withRules = true)

    let acTpl = effHandle(w, 115'u16, vmInt(4), vmInt(0), vmInt(4103))
    applyEff(w, acTpl, hero, DurationTypeTemporary, 60.0'f32)
    # base 10 + DEX 12 (+1) + effect 4 = 15
    check ctx.armorClass(rules, hero) == 15
    # Same stack key (type/dodge/all) replaces, does not add.
    let acTpl2 = effHandle(w, 115'u16, vmInt(2), vmInt(0), vmInt(4103))
    applyEff(w, acTpl2, hero, DurationTypeTemporary, 60.0'f32)
    check ctx.activeEffects(hero).len == 1
    check ctx.armorClass(rules, hero) == 13
    # Different modifier type stacks.
    let natTpl = effHandle(w, 115'u16, vmInt(3), vmInt(1), vmInt(4103))
    applyEff(w, natTpl, hero, DurationTypeTemporary, 60.0'f32)
    check ctx.activeEffects(hero).len == 2
    check ctx.armorClass(rules, hero) == 16

    # Priority: higher subtype replaces; lower subtype is rejected.
    let sup = effHandle(w, 115'u16, vmInt(5), vmInt(0), vmInt(4103))
    discard call(w, 113'u16, vmEffect(sup))  # SupernaturalEffect
    applyEff(w, sup, hero, DurationTypeTemporary, 60.0'f32)
    check ctx.activeEffects(hero).len == 2   # replaced dodge 2 with 5
    check ctx.armorClass(rules, hero) == 19
    let low = effHandle(w, 115'u16, vmInt(9), vmInt(0), vmInt(4103))
    applyEff(w, low, hero, DurationTypeTemporary, 60.0'f32)
    check ctx.activeEffects(hero).len == 2
    check ctx.armorClass(rules, hero) == 19  # lower priority rejected

    # Ability increases: same ability replaces, different abilities stack.
    let strTpl = effHandle(w, 80'u16, vmInt(0), vmInt(2))
    applyEff(w, strTpl, hero, DurationTypePermanent)
    check ctx.chars[hero].abilityScore(0) == 16
    let strBigger = effHandle(w, 80'u16, vmInt(0), vmInt(4))
    applyEff(w, strBigger, hero, DurationTypePermanent)
    check ctx.chars[hero].abilityScore(0) == 18
    let conTpl = effHandle(w, 80'u16, vmInt(2), vmInt(2))
    applyEff(w, conTpl, hero, DurationTypePermanent)
    check ctx.chars[hero].abilityScore(2) == 14
    check ctx.chars[hero].abilityScore(0) == 18

    let atkTpl = effHandle(w, 118'u16, vmInt(2), vmInt(0))
    applyEff(w, atkTpl, hero, DurationTypePermanent)
    let dmgTpl = effHandle(w, 120'u16, vmInt(3), vmInt(8))
    applyEff(w, dmgTpl, hero, DurationTypePermanent)
    let saveTpl = effHandle(w, 117'u16, vmInt(1), vmInt(2), vmInt(0))
    applyEff(w, saveTpl, hero, DurationTypePermanent)
    let skillTpl = effHandle(w, 351'u16, vmInt(5), vmInt(4))
    applyEff(w, skillTpl, hero, DurationTypePermanent)
    check ctx.stateOf(hero).effectAttack == 2
    check ctx.stateOf(hero).effectDamage == 3
    check ctx.savingThrowTotal(rules, hero, stFort) ==
      abilityModifier(ctx.chars[hero].abilityScore(2)) + 2   # CON 14 +2, effect +2
    # Hide: 2 ranks + DEX 1 + effect 4 = 7
    check ctx.skillTotal(rules, hero, 5) == 7

    # RemoveEffect removes one instance and reverts derived bonuses.
    let skillH = ctx.appliedEffects[hero][^1]
    discard call(w, 87'u16, vmObject(hero), vmEffect(skillH))
    check ctx.skillTotal(rules, hero, 5) == 3   # 2 ranks + DEX 1
    check ctx.stateOf(hero).effectAttack == 2

    # Find and remove the attack effect by walking GetFirstEffect chain.
    var h = call(w, 85'u16, vmObject(hero)).effectVal
    var found = 0'u32
    while h != 0:
      check call(w, 88'u16, vmEffect(h)).intVal == 1
      if call(w, 170'u16, vmEffect(h), vmInt(1)).intVal ==
          EffectTypeAttackIncrease:
        found = h
      h = call(w, 86'u16, vmObject(hero)).effectVal
    check found != 0
    discard call(w, 87'u16, vmObject(hero), vmEffect(found))
    check ctx.stateOf(hero).effectAttack == 0
    check call(w, 88'u16, vmEffect(found)).intVal == 0

  test "linked effects share link id; removing parent removes children":
    let w = effectWorld()
    let ctx = w.host.ctx
    let hero = addHero(w)
    let ac = effHandle(w, 115'u16, vmInt(2), vmInt(0), vmInt(4103))
    let ab = effHandle(w, 80'u16, vmInt(0), vmInt(2))
    let link = call(w, 199'u16, vmEffect(ab), vmEffect(ac))
    check link.effectVal == ac
    applyEff(w, ac, hero, DurationTypePermanent)
    check ctx.activeEffects(hero).len == 2
    let h1 = ctx.activeEffects(hero)[0]
    let h2 = ctx.activeEffects(hero)[1]
    check h1.linkId.len > 0
    check h1.linkId == h2.linkId
    check call(w, 1096'u16, vmEffect(h1.id)).strVal == h1.linkId
    # Remove parent (ac template applied first -> its applied handle is h1).
    discard call(w, 87'u16, vmObject(hero), vmEffect(ctx.appliedEffects[hero][0]))
    check ctx.activeEffects(hero).len == 0
    check ctx.armorClass(nil, hero) == 11
    check ctx.chars[hero].abilityScore(0) == 14

  test "temporary durations expire at sim time; permanent and zero persist":
    let w = effectWorld()
    let ctx = w.host.ctx
    let hero = addHero(w)
    let rules = effectRules()
    let ac = effHandle(w, 115'u16, vmInt(4), vmInt(0), vmInt(4103))
    applyEff(w, ac, hero, DurationTypeTemporary, 10.0'f32)
    let perm = effHandle(w, 80'u16, vmInt(0), vmInt(2))
    applyEff(w, perm, hero, DurationTypePermanent)
    let forever = effHandle(w, 80'u16, vmInt(1), vmInt(2))
    applyEff(w, forever, hero, DurationTypeTemporary, 0.0'f32)
    check ctx.armorClass(rules, hero) == 16   # 10 + DEX 14 (+2) + 4
    check call(w, 89'u16, vmEffect(ctx.appliedEffects[hero][0])).intVal ==
      DurationTypeTemporary
    check call(w, 852'u16, vmEffect(ctx.appliedEffects[hero][0])).intVal == 10
    w.advance(5_000)
    check ctx.armorClass(rules, hero) == 16
    check call(w, 853'u16,
               vmEffect(ctx.appliedEffects[hero][0])).intVal == 5
    w.advance(5_000)
    check ctx.armorClass(rules, hero) == 12
    check ctx.activeEffects(hero).len == 2     # permanent + zero-duration
    w.advance(60_000)
    check ctx.activeEffects(hero).len == 2
    check ctx.chars[hero].abilityScore(0) == 16
    check ctx.chars[hero].abilityScore(1) == 14

  test "regeneration ticks on its interval and expires":
    let w = effectWorld()
    let ctx = w.host.ctx
    let hero = addHero(w, hp = 20)
    ctx.chars[hero].currentHp = 5
    let regen = effHandle(w, 164'u16, vmInt(3), vmFloat(2.0'f32))
    applyEff(w, regen, hero, DurationTypeTemporary, 7.0'f32)
    w.advance(2_000)
    check ctx.chars[hero].currentHp == 8
    w.advance(2_000)
    check ctx.chars[hero].currentHp == 11
    w.advance(3_000)
    check ctx.chars[hero].currentHp == 14   # ticks at 2s,4s,6s; expires at 7s
    check ctx.activeEffects(hero).len == 0

  test "damage mitigation effects: resistance, immunity, DR, temp HP":
    let w = effectWorld()
    let ctx = w.host.ctx
    let hero = addHero(w, hp = 30)
    let res = effHandle(w, 81'u16, vmInt(DamageTypeAcid), vmInt(5), vmInt(0),
                        vmInt(0))
    applyEff(w, res, hero, DurationTypePermanent)
    var r = ctx.applyDamage(hero, 10, DamageTypeAcid)
    check r.resisted == 5 and r.applied == 5
    check ctx.chars[hero].currentHp == 25

    let imm = effHandle(w, 275'u16, vmInt(DamageTypeFire), vmInt(100))
    applyEff(w, imm, hero, DurationTypePermanent)
    r = ctx.applyDamage(hero, 10, DamageTypeFire)
    check r.immune and r.applied == 0
    check ctx.chars[hero].currentHp == 25

    let dr = effHandle(w, 119'u16, vmInt(5), vmInt(1), vmInt(0), vmInt(0))
    applyEff(w, dr, hero, DurationTypePermanent)
    r = ctx.applyDamage(hero, 8, DamageTypeSlashing, power = 0)
    check r.resisted == 5 and r.applied == 3
    r = ctx.applyDamage(hero, 8, DamageTypeSlashing, power = 1)
    check r.resisted == 0 and r.applied == 8

    # Temporary hit points absorb before HP; removal drops what remains.
    ctx.chars[hero].currentHp = 30
    let thp = effHandle(w, 314'u16, vmInt(5))
    applyEff(w, thp, hero, DurationTypePermanent)
    check ctx.stateOf(hero).tempHp == 5
    r = ctx.applyDamage(hero, 3, DamageTypeMagical)
    check r.absorbed == 3 and r.applied == 3
    check ctx.chars[hero].currentHp == 30
    check ctx.stateOf(hero).tempHp == 2
    r = ctx.applyDamage(hero, 4, DamageTypeMagical)
    check r.absorbed == 2 and r.applied == 4
    check ctx.chars[hero].currentHp == 28
    check ctx.stateOf(hero).tempHp == 0
    discard call(w, 87'u16, vmObject(hero), vmEffect(ctx.appliedEffects[hero][^1]))
    check ctx.stateOf(hero).tempHp == 0

  test "immunity effect blocks matching effects and death":
    let w = effectWorld()
    let ctx = w.host.ctx
    let hero = addHero(w, hp = 10)
    let imm = effHandle(w, 273'u16, vmInt(32))  # IMMUNITY_TYPE_DEATH
    applyEff(w, imm, hero, DurationTypePermanent)
    check call(w, 274'u16, vmObject(hero), vmInt(32), vmObject(0)).intVal == 1
    let death = effHandle(w, 133'u16, vmInt(0), vmInt(0))
    applyEff(w, death, hero, DurationTypeInstant)
    check not creatureDead(ctx, hero)

    let paraImm = effHandle(w, 273'u16, vmInt(6))  # IMMUNITY_TYPE_PARALYSIS
    applyEff(w, paraImm, hero, DurationTypePermanent)
    let para = effHandle(w, 148'u16)
    applyEff(w, para, hero, DurationTypeTemporary, 10.0'f32)
    check ctx.activeEffects(hero).len == 2   # immunity + death immunity only
    discard call(w, 87'u16, vmObject(hero), vmEffect(paraImm))
    check ctx.activeEffects(hero).len == 1
    applyEff(w, para, hero, DurationTypeTemporary, 10.0'f32)
    check ctx.activeEffects(hero).len == 2

  test "subtype persistence: rest dispels magical+extraordinary only":
    let w = effectWorld()
    let ctx = w.host.ctx
    let hero = addHero(w)
    let eMag = effHandle(w, 80'u16, vmInt(0), vmInt(2))
    applyEff(w, eMag, hero, DurationTypePermanent)
    let eSup = effHandle(w, 80'u16, vmInt(1), vmInt(2))
    discard call(w, 113'u16, vmEffect(eSup))
    applyEff(w, eSup, hero, DurationTypePermanent)
    let eExt = effHandle(w, 80'u16, vmInt(2), vmInt(2))
    discard call(w, 114'u16, vmEffect(eExt))
    applyEff(w, eExt, hero, DurationTypePermanent)
    let eUny = effHandle(w, 80'u16, vmInt(3), vmInt(2))
    discard call(w, 1036'u16, vmEffect(eUny))
    applyEff(w, eUny, hero, DurationTypePermanent)
    check ctx.activeEffects(hero).len == 4
    check removeMagicalEffects(ctx, hero) == 1
    check ctx.activeEffects(hero).len == 3
    check ctx.chars[hero].abilityScore(0) == 14
    check removeEffectsForRest(ctx, hero) == 1   # extraordinary removed
    check ctx.activeEffects(hero).len == 2
    check ctx.chars[hero].abilityScore(1) == 14  # supernatural persists
    check ctx.chars[hero].abilityScore(2) == 12  # extraordinary gone
    check ctx.chars[hero].abilityScore(3) == 12  # unyielding persists

    # Moving areas and destroying the target keep/cleanup effects cleanly.
    let area2 = ctx.addObject(okArea, "a2", "Area2", "a2")
    check ctx.moveToArea(hero, area2)
    check ctx.activeEffects(hero).len == 2
    discard ctx.destroyObject(hero)
    check ctx.appliedEffects.len == 0

  test "icons resolve through effecticons.2da":
    let rules = effectRules()
    let ac = Effect(effectType: EffectTypeAcIncrease, subtype: SubtypeMagical,
                    ints: @[4'i32, 0, 4103])
    check effectIconId(ac) == 35
    check rules.effectIconResref(ac) == "ief_35"
    let regen = Effect(effectType: EffectTypeRegenerate, ints: @[3'i32],
                       floats: @[2.0'f32])
    check rules.effectIconResref(regen) == "ief_2"
    let ab = Effect(effectType: EffectTypeAbilityIncrease, ints: @[1'i32, 2])
    check effectIconId(ab) == 59
    check rules.effectIconResref(ab) == "ief_59"
    let custom = Effect(effectType: EffectTypeIcon, ints: @[9'i32])
    check rules.effectIconResref(custom) == "ief_9"
    let visual = Effect(effectType: EffectTypeVisualEffect,
                        ints: @[123'i32, 0])
    check effectIconId(visual) == 0

  test "VM passes effect values between natives (bytecode)":
    let w = effectWorld()
    # EffectAbilityIncrease(0, 2) -> GetEffectSubType(e) -> PrintInteger
    var a: Asm
    discard a.cI(2)
    discard a.cI(0)
    discard a.act(80, 2)
    discard a.act(90, 1)
    discard a.act(4, 1)
    a.ret
    runAsm(w, a)
    check w.host.ctx.logs == @["8"]

    # RUNSTACK_ADD TYPE_ENGST0 yields a valid effect value 0 -> GetIsEffectValid
    var b: Asm
    discard b.emit(RUNSTACK_ADD, TYPE_ENGST0)
    discard b.act(88, 1)
    discard b.act(4, 1)
    b.ret
    runAsm(w, b)
    check w.host.ctx.logs[^1] == "0"
