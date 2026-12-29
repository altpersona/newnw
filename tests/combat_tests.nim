import std/[algorithm, options, os, strutils, tables, unittest]

import neverwinter/nwscript/nwasm
import neverwinter/[resman, resref]
import newnw/[ncs, nwvm, natives, rules, combat, world, layers]

# ---- synthetic 2DA fixtures ----

proc mk2da(cols: openArray[string], rows: openArray[seq[string]]): string =
  result = "2DA V2.0\n\n" & cols.join(" ") & "\n"
  for i, row in rows:
    result.add $i
    for j in 0 ..< cols.len:
      let v = if j < row.len and row[j].len > 0: row[j] else: "****"
      result.add " " & v
    result.add "\n"

proc combatTables(): Table[string, string] =
  result = initTable[string, string]()
  let classCols = ["Label", "HitDie", "AttackBonusTable", "FeatsTable",
    "SavingThrowTable", "SkillsTable", "BonusFeatsTable", "SkillPointBase",
    "SpellGainTable", "SpellKnownTable", "PlayerClass", "SpellCaster",
    "PrimaryAbil"]
  result["classes"] = mk2da(classCols, @[
    @["Fighter", "10", "cls_atk_1", "", "cls_sav_1", "", "", "2", "", "",
      "1", "0", "STR"]])

  var atk: seq[seq[string]] = @[]
  var sav: seq[seq[string]] = @[]
  for lv in 1 .. 20:
    atk.add @[$lv]
    sav.add @[$lv, $(2 + lv div 2), $(lv div 3), $(lv div 3)]
  result["cls_atk_1"] = mk2da(["BAB"], atk)
  result["cls_sav_1"] = mk2da(["Level", "FortSave", "RefSave", "WillSave"], sav)

  var skills: seq[seq[string]] = @[]
  for i in 0 .. 16: skills.add @[]
  skills[1] = @["Concentration", "CON", "1", "1"]
  skills[5] = @["Hide", "DEX", "1", "1"]
  result["skills"] = mk2da(["Label", "KeyAbility", "Untrained", "AllClassesCanUse"],
                           skills)

  result["baseitems"] = mk2da(
    ["Label", "NumDice", "DieToRoll", "CritThreat", "CritHitMult",
     "WeaponType", "RangedWeapon"],
    @[
      @["shortsword", "1", "6", "2", "2", "1", "****"],
      @["greatsword", "2", "6", "2", "2", "3", "****"],
      @["warmace", "1", "8", "1", "3", "2", "****"],
      @["crossbow", "1", "10", "2", "2", "1", "25"],
      @["armor", "****", "****", "****", "****", "0", "****"],
    ])

proc combatRules(): Rules =
  let tables = combatTables()
  newRules(proc (name: string): Option[string] =
    if tables.hasKey(name): some(tables[name]) else: none(string))

proc fighter(level: int32, abilities: array[6, int32] = [16'i32, 14, 14, 10, 10, 10],
             hp: int32 = 0): Character =
  result = Character(race: 6, baseAbilities: abilities, sizeCategory: SizeMedium,
                     baseSkills: initTable[int32, int32](), feats: @[],
                     classes: @[ClassLevel(classId: 0, level: level)])
  result.maxHp = if hp > 0: hp else: 10 * level
  result.currentHp = result.maxHp

proc findSeedWithFirstRoll(sides, target: int32): uint64 =
  for s in 1'u64 .. 200_000'u64:
    var rng = Rng(state: s)
    if rng.rollDie(sides) == target: return s
  doAssert false, "no seed found"

proc nextRng(rng: var Rng, n: int32): int32 = rng.nextInt(n)

# ---- minimal bytecode assembler ----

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

proc cO(a: var Asm, id: uint32): int =
  a.emit(CONSTANT, TYPE_OBJECT, i32be(cast[int32](id)))

proc act(a: var Asm, cmd: uint16, argc: uint8): int =
  a.emit(EXECUTE_COMMAND, TYPE_VOID, u16be(cmd) & chr(argc))

proc ret(a: var Asm) = discard a.emit(RET)

proc printStrBody(s: string): string =
  var a: Asm
  discard a.cS(s); discard a.act(1, 1)
  a.ret
  a.bytes

proc killerTagBody(): string =
  ## PrintString(GetTag(GetLastKiller()))
  var a: Asm
  discard a.act(437, 0)
  discard a.act(168, 1)
  discard a.act(1, 1)
  a.ret
  a.bytes

proc lastAttackerTagBody(): string =
  ## PrintString(GetTag(GetLastAttacker(OBJECT_SELF)))
  var a: Asm
  discard a.cO(ObjSelfRaw)
  discard a.act(36, 1)
  discard a.act(168, 1)
  discard a.act(1, 1)
  a.ret
  a.bytes

proc scriptWorld(scripts: Table[string, string],
                 rules: Rules = nil): World =
  newWorld(proc (name: string): Option[string] =
             if scripts.hasKey(name): some(scripts[name]) else: none(string),
           rules = rules)

proc call(w: World, id: uint16, args: varargs[VmValue]): VmValue =
  w.host.vm.natives[id].handler(w.host.vm, @args)

proc callAs(w: World, selfId: uint32, id: uint16,
            args: varargs[VmValue]): VmValue =
  var res: VmValue
  let vals = @args
  w.dispatch(EventArgs(kind: evUserDefined, selfId: selfId),
             proc () = res = w.host.vm.natives[id].handler(w.host.vm, vals))
  res

proc setState(ctx: EngineCtx, id: uint32, mutate: proc (st: var CombatState)) =
  var st = ctx.stateOf(id)
  mutate(st)
  ctx.combat[id] = st

proc simpleWorld(): World =
  scriptWorld(initTable[string, string](), combatRules())

suite "combat core (synthetic data)":

  test "deterministic RNG: same seed same stream, ranges and uniformity":
    var a = Rng(state: 42'u64)
    var b = Rng(state: 42'u64)
    var c = Rng(state: 43'u64)
    var same = true
    for i in 0 ..< 50:
      let x = a.nextU64()
      if x != b.nextU64(): same = false
    check same
    check a.nextU64() != c.nextU64()

    var rng = Rng(state: 7'u64)
    check rng.randomInt(0) == 0
    check rng.randomInt(-3) == 0
    check rng.randomInt(1) == 0
    for i in 0 ..< 200:
      let v = rng.randomInt(10)
      check v >= 0 and v < 10
    check rng.rollDice(0, 6) == 0
    check rng.rollDice(-1, 6) == 0
    check rng.rollDie(0) == 0
    for i in 0 ..< 100:
      let d = rng.rollDie(20)
      check d >= 1 and d <= 20
    for i in 0 ..< 100:
      let s = rng.rollDice(3, 6)
      check s >= 3 and s <= 18

    var counts: array[7, int]
    var d6 = Rng(state: 99'u64)
    for i in 0 ..< 6000:
      inc counts[d6.rollDie(6)]
    for face in 1 .. 6:
      check counts[face] > 800
      check counts[face] < 1200

  test "base-item weapon profiles: dice, crit, type and ranged":
    let r = combatRules()
    let short = r.weaponFromBaseItem(0).get()
    check short.diceCount == 1 and short.dieSides == 6
    check short.damageType == DamageTypePiercing
    check short.critRange == 2 and short.critMultiplier == 2
    check not short.ranged
    let great = r.weaponFromBaseItem(1).get()
    check great.diceCount == 2 and great.dieSides == 6
    check great.damageType == DamageTypeSlashing
    let mace = r.weaponFromBaseItem(2).get()
    check mace.damageType == DamageTypeBludgeoning
    check mace.critRange == 1 and mace.critMultiplier == 3
    let crossbow = r.weaponFromBaseItem(3).get()
    check crossbow.ranged and crossbow.dieSides == 10
    check r.weaponFromBaseItem(4).isNone       # armor row: no dice
    check r.weaponFromBaseItem(99).isNone
    check r.weaponFromBaseItem(-1).isNone
    check weaponFromBaseItem(nil, 0).isNone

    let ctx = newEngineCtx()
    let id = ctx.addObject(okCreature, "c", "C", "c")
    var st = ctx.stateOf(id)
    st.weapon = great
    ctx.combat[id] = st
    let eff = ctx.effectiveWeapon(id)
    check eff.dieSides == 6 and eff.diceCount == 2
    let bare = ctx.effectiveWeapon(ctx.addObject(okCreature, "d", "D", "d"))
    check bare.damageType == DamageTypeBludgeoning and bare.dieSides == 3
    let small = newEngineCtx()
    let sid = small.addObject(okCreature, "s", "S", "s")
    # sheetless creatures default to medium; unarmed profile by size helper:
    check unarmedProfile(SizeSmall).dieSides == 2
    check unarmedProfile(SizeLarge).dieSides == 4
    check unarmedProfile(SizeHuge).dieSides == 6
    check sizeModifier(SizeSmall) == 1
    check sizeModifier(SizeTiny) == 2
    check sizeModifier(SizeMedium) == 0
    check sizeModifier(SizeLarge) == -1
    check sizeModifier(SizeHuge) == -2
    discard sid

  test "attack bonus, AC with caps and sizes, BAB override":
    let r = combatRules()
    let w = scriptWorld(initTable[string, string](), r)
    let ctx = w.host.ctx
    let area = ctx.addObject(okArea, "a", "Area", "a")
    let human = ctx.addObject(okCreature, "h", "Hero", "h", area)
    ctx.chars[human] = fighter(1)
    check ctx.baseBab(r, human) == 1
    check ctx.attackBonus(r, human) == 4        # BAB 1 + STR 16 (+3)
    check ctx.armorClass(r, human) == 12        # 10 + DEX 14 (+2)
    check call(w, 116, vmObject(human), vmInt(0)).intVal == 12
    check call(w, 699, vmObject(human)).intVal == 1

    ctx.setState(human, proc (st: var CombatState) =
      st.ac = AcModifiers(armor: 5, shield: 2, natural: 1, deflection: 1,
                          dodge: 1, misc: 1, maxDex: 0))
    check ctx.armorClass(r, human) == 21        # dex capped to 0
    check call(w, 116, vmObject(human), vmInt(0)).intVal == 21

    var gnome = fighter(1)
    gnome.sizeCategory = SizeSmall
    let gid = ctx.addObject(okCreature, "g", "Gnome", "g", area)
    ctx.chars[gid] = gnome
    check ctx.attackBonus(r, gid) == 5          # BAB 1 + STR 3 + size 1
    check ctx.armorClass(r, gid) == 13          # 10 + DEX 2 + size 1

    let archer = ctx.addObject(okCreature, "x", "Archer", "x", area)
    ctx.chars[archer] = fighter(1)
    ctx.setState(archer, proc (st: var CombatState) =
      st.weapon = r.weaponFromBaseItem(3).get())
    check ctx.attackBonus(r, archer) == 3       # BAB 1 + DEX 2 (ranged)

    discard call(w, 755, vmInt(10), vmObject(human))
    check ctx.baseBab(r, human) == 10
    check call(w, 699, vmObject(human)).intVal == 10
    check ctx.attackBonus(r, human) == 13

    # Non-creature AC semantics.
    let item = ctx.addObject(okItem, "i", "Item", "i", area)
    let door = ctx.addObject(okDoor, "d", "Door", "d", area)
    let place = ctx.addObject(okPlaceable, "p", "Placeable", "p", area)
    let wp = ctx.addObject(okWaypoint, "w", "WP", "w", area)
    check call(w, 116, vmObject(item), vmInt(0)).intVal == 0
    check call(w, 116, vmObject(door), vmInt(0)).intVal == 0
    check call(w, 116, vmObject(place), vmInt(0)).intVal == 0
    check call(w, 116, vmObject(wp), vmInt(0)).intVal == -1
    check call(w, 116, vmObject(area), vmInt(0)).intVal == -1
    check call(w, 116, vmObject(ObjInvalidRaw2), vmInt(0)).intVal == -1

    # Sheetless creature has base AC 10.
    let plain = ctx.addObject(okCreature, "m", "Mob", "m", area)
    check call(w, 116, vmObject(plain), vmInt(0)).intVal == 10

  test "resolveAttack: natural 1/20, crit range, confirm, deterministic":
    let weapon = WeaponProfile(diceCount: 1, dieSides: 6,
      damageType: DamageTypePiercing, critRange: 1, critMultiplier: 2)
    let seed1 = findSeedWithFirstRoll(20, 1)
    var rng = Rng(state: seed1)
    let miss = resolveAttack(rng, 100, -100, weapon, 5)
    check miss.attackRoll == 1
    check not miss.hit and miss.damage == 0 and not miss.crit

    let seed20 = findSeedWithFirstRoll(20, 20)
    var rng20 = Rng(state: seed20)
    let crit = resolveAttack(rng20, 0, 100, weapon, 5)
    check crit.attackRoll == 20 and crit.hit and crit.threat
    check crit.total == 20
    # Determinism: same seed gives identical outcome.
    var again = Rng(state: seed20)
    let crit2 = resolveAttack(again, 0, 100, weapon, 5)
    check crit == crit2

    # Crit range 2 threatens on 19; range 1 does not.
    let seed19 = findSeedWithFirstRoll(20, 19)
    var r19a = Rng(state: seed19)
    let wide = resolveAttack(r19a, 100, 0,
      WeaponProfile(diceCount: 1, dieSides: 6, damageType: DamageTypeSlashing,
                    critRange: 2, critMultiplier: 2), 0)
    check wide.attackRoll == 19 and wide.hit and wide.threat
    var r19b = Rng(state: seed19)
    let narrow = resolveAttack(r19b, 100, 0, weapon, 0)
    check narrow.attackRoll == 19 and narrow.hit and not narrow.threat
    check not narrow.crit

    # Confirmed crit multiplies damage; unconfirmed does not.
    var foundConfirm = false
    var foundNoConfirm = false
    for s in 1'u64 .. 500'u64:
      var probe = Rng(state: s)
      let op = resolveAttack(probe, 100, 10, weapon, 5)
      if not op.hit or not op.crit: continue
      var manual = Rng(state: s)
      discard manual.rollDie(20)
      discard manual.rollDie(20)
      let base = manual.rollDie(6) + 5
      check op.damage == max(1'i32, base) * 2
      foundConfirm = true
      break
    for s in 1'u64 .. 500'u64:
      var probe = Rng(state: s)
      let op = resolveAttack(probe, 100, 10, weapon, 5)
      if op.attackRoll == 1 or op.crit: continue
      check not op.crit
      foundNoConfirm = true
      break
    check foundConfirm and foundNoConfirm

    # Missing on a mid roll.
    for s in 1'u64 .. 500'u64:
      var probe = Rng(state: s)
      let op = resolveAttack(probe, 0, 30, weapon, 0)
      if op.attackRoll in [1, 20]: continue
      check not op.hit and op.damage == 0
      break

  test "damage mitigation: immunity, resistance, DR, death and healing":
    let r = combatRules()
    let w = scriptWorld(initTable[string, string](), r)
    let ctx = w.host.ctx
    let area = ctx.addObject(okArea, "a", "Area", "a")
    let mob = ctx.addObject(okCreature, "m", "Mob", "m", area)
    ctx.setState(mob, proc (st: var CombatState) =
      st.maxHp = 20
      st.hp = 20)
    check ctx.currentHp(mob) == 20 and ctx.maxHp(mob) == 20

    # Immunity percent then flat resistance then DR (bypassable by power).
    ctx.setState(mob, proc (st: var CombatState) =
      st.damageImmunity[DamageTypeFire] = 50
      st.damageResistance[DamageTypeSlashing] = 3
      st.damageReduction = 2
      st.damageReductionPower = 2)
    var res = ctx.applyDamage(mob, 10, DamageTypeFire, 0)
    check res.applied == 5 and res.hpAfter == 15 and not res.immune
    # Damage natives report the triggering damage event (oracle OnDamaged
    # semantics), not lifetime totals.
    check callAs(w, mob, 344, vmInt(DamageTypeFire)).intVal == 5
    check callAs(w, mob, 345).intVal == 5
    res = ctx.applyDamage(mob, 10, DamageTypeSlashing, 0)  # 10-3-2
    check res.applied == 5 and res.hpAfter == 10 and res.resisted == 5
    check callAs(w, mob, 344, vmInt(DamageTypeSlashing)).intVal == 5
    check callAs(w, mob, 344, vmInt(DamageTypeFire)).intVal == 0
    check callAs(w, mob, 345).intVal == 5
    res = ctx.applyDamage(mob, 4, DamageTypeSlashing, 2)   # DR bypassed
    check res.applied == 1 and res.hpAfter == 9
    check ctx.stateOf(mob).damageTaken[DamageTypeFire] == 5
    check ctx.stateOf(mob).damageTaken[DamageTypeSlashing] == 6
    check ctx.stateOf(mob).totalDamageTaken == 11
    check callAs(w, mob, 344, vmInt(DamageTypeSlashing)).intVal == 1
    check callAs(w, mob, 345).intVal == 1

    ctx.setState(mob, proc (st: var CombatState) =
      st.damageImmunity[DamageTypeCold] = 100)
    res = ctx.applyDamage(mob, 10, DamageTypeCold, 0)
    check res.immune and res.applied == 0 and res.hpAfter == 9
    check callAs(w, mob, 345).intVal == 0

    # Heal caps at max; dead stays dead.
    check ctx.heal(mob, 5) == 14
    check ctx.heal(mob, 100) == 20
    res = ctx.applyDamage(mob, 100, DamageTypeMagical, 20)
    check res.killed and ctx.creatureDead(mob) and ctx.currentHp(mob) == 0
    check ctx.stateOf(mob).dead
    check call(w, 140, vmObject(mob)).intVal == 1
    check ctx.heal(mob, 10) == 0
    # Damage to a dead creature is a no-op.
    res = ctx.applyDamage(mob, 10, DamageTypeMagical, 20)
    check res.applied == 0 and not res.killed

    # Sheetless creature: first damage gives it a 1 HP pool and kills it.
    let plain = ctx.addObject(okCreature, "p", "Plain", "p", area)
    res = ctx.applyDamage(plain, 1, DamageTypeMagical, 0)
    check res.killed and ctx.stateOf(plain).dead
    check call(w, 49, vmObject(plain)).intVal == 0
    check call(w, 50, vmObject(plain)).intVal == 1

    # Character HP path and SetCurrentHitPoints sync.
    let hero = ctx.addObject(okCreature, "h", "Hero", "h", area)
    ctx.chars[hero] = fighter(2, hp = 25)
    ctx.setState(hero, proc (st: var CombatState) = st.ac.armor = 5)
    res = ctx.applyDamage(hero, 7, DamageTypeMagical, 0)
    check res.hpAfter == 18 and ctx.chars[hero].currentHp == 18
    check call(w, 49, vmObject(hero)).intVal == 18
    discard call(w, 937, vmObject(hero), vmInt(0))
    check call(w, 140, vmObject(hero)).intVal == 1
    discard call(w, 937, vmObject(hero), vmInt(5))
    check call(w, 140, vmObject(hero)).intVal == 0

  test "saving throws: totals, natural 1/20, immunity return 2":
    let r = combatRules()
    let w = scriptWorld(initTable[string, string](), r)
    let ctx = w.host.ctx
    let area = ctx.addObject(okArea, "a", "Area", "a")
    let cid = ctx.addObject(okCreature, "c", "Cleric", "c", area)
    ctx.chars[cid] = fighter(2)                 # Fort base 3, Ref 0, Will 0
    check ctx.savingThrowTotal(r, cid, stFort) == 5   # +CON 2
    check ctx.savingThrowTotal(r, cid, stReflex) == 2 # +DEX 2
    check ctx.savingThrowTotal(r, cid, stWill) == 0
    check call(w, 491, vmObject(cid)).intVal == 5
    check call(w, 493, vmObject(cid)).intVal == 2
    check call(w, 492, vmObject(cid)).intVal == 0

    # Native result matches a manual d20 + total check for a given seed.
    for dc in [0'i32, 5, 10, 15]:
      let seed = 100'u64 + uint64(dc)
      w.rng = Rng(state: seed)
      var probe = Rng(state: seed)
      let roll = probe.rollDie(20)
      let expected = if roll == 1: 0
                     elif roll == 20: 1
                     elif roll + 5 >= dc: 1
                     else: 0
      let got = call(w, 108, vmObject(cid), vmInt(dc), vmInt(0),
                     vmObject(ObjInvalidRaw2)).intVal
      check got == expected

    # Natural 1 fails even a trivial DC; natural 20 succeeds a huge DC.
    w.rng = Rng(state: findSeedWithFirstRoll(20, 1))
    check call(w, 108, vmObject(cid), vmInt(-100), vmInt(0),
               vmObject(ObjInvalidRaw2)).intVal == 0
    w.rng = Rng(state: findSeedWithFirstRoll(20, 20))
    check call(w, 108, vmObject(cid), vmInt(1000), vmInt(0),
               vmObject(ObjInvalidRaw2)).intVal == 1

    # Immunity to the save type returns 2 without rolling the RNG.
    ctx.setState(cid, proc (st: var CombatState) =
      st.immunityMask = 1'u64 shl ImmunityTypePoison)
    w.rng = Rng(state: 555'u64)
    let before = w.rng.state
    check call(w, 108, vmObject(cid), vmInt(100), vmInt(2),
               vmObject(ObjInvalidRaw2)).intVal == 2
    check w.rng.state == before
    check call(w, 274, vmObject(cid), vmInt(ImmunityTypePoison),
               vmObject(ObjInvalidRaw2)).intVal == 1
    check call(w, 274, vmObject(cid), vmInt(ImmunityTypeFear),
               vmObject(ObjInvalidRaw2)).intVal == 0
    check call(w, 274, vmObject(cid), vmInt(ImmunityTypeNone),
               vmObject(ObjInvalidRaw2)).intVal == 0
    # Not immune to mind spells even if poisoned-immune.
    w.rng = Rng(state: findSeedWithFirstRoll(20, 1))
    check call(w, 110, vmObject(cid), vmInt(0), vmInt(1),
               vmObject(ObjInvalidRaw2)).intVal == 0
    # Invalid target fails.
    check call(w, 108, vmObject(ObjInvalidRaw2), vmInt(5), vmInt(0),
               vmObject(ObjInvalidRaw2)).intVal == 0

  test "skill check native uses d20 + skill total":
    let r = combatRules()
    let w = scriptWorld(initTable[string, string](), r)
    let ctx = w.host.ctx
    let area = ctx.addObject(okArea, "a", "Area", "a")
    let cid = ctx.addObject(okCreature, "c", "Rogue", "c", area)
    var ch = fighter(1)
    ch.baseSkills[1] = 4                        # Concentration + CON 2 = 6
    ctx.chars[cid] = ch
    check ctx.skillTotal(r, cid, 1) == 6
    for dc in [0'i32, 10, 20, 30]:
      let seed = 700'u64 + uint64(dc)
      w.rng = Rng(state: seed)
      var probe = Rng(state: seed)
      let roll = probe.rollDie(20)
      let expected = if roll + 6 >= dc: 1 else: 0
      check call(w, 689, vmObject(cid), vmInt(1), vmInt(dc)).intVal == expected
    # Unknown skill keeps the raw (untrained 0) total; non-creature fails.
    check ctx.skillTotal(r, cid, 99) == -1
    check call(w, 689, vmObject(ObjInvalidRaw2), vmInt(1), vmInt(0)).intVal == 0

  test "combat natives: action attack, targets, CR, action, destroyable":
    let r = combatRules()
    let w = scriptWorld(initTable[string, string](), r)
    let ctx = w.host.ctx
    let area = ctx.addObject(okArea, "a", "Area", "a")
    let a = ctx.addObject(okCreature, "a", "Alpha", "a", area)
    let b = ctx.addObject(okCreature, "b", "Beta", "b", area)
    ctx.chars[a] = fighter(3)
    ctx.chars[b] = fighter(1)
    check call(w, 494, vmObject(a)).floatVal == 3.0'f32
    check call(w, 494, vmObject(ObjInvalidRaw2)).floatVal == 0.0'f32
    check call(w, 511, vmObject(a)).intVal == 0

    check call(w, 320, vmObject(a)).intVal == 0
    check callAs(w, a, 361).objVal == ObjInvalidRaw2
    check call(w, 316, vmObject(a)).objVal == ObjInvalidRaw2
    check callAs(w, a, 522, vmObject(ObjSelfRaw)).intVal == ActionInvalid
    check call(w, 437).objVal == ObjInvalidRaw2

    # ActionAttack as native (self = a).
    discard callAs(w, a, 37, vmObject(b), vmInt(0))
    check ctx.stateOf(a).inCombat
    check ctx.stateOf(a).attackTarget == b
    check ctx.stateOf(a).attemptedTarget == b
    check ctx.stateOf(a).nextAttackMs == RoundMs
    check call(w, 320, vmObject(a)).intVal == 1
    check call(w, 316, vmObject(a)).objVal == b
    check callAs(w, a, 361).objVal == b
    check callAs(w, a, 522, vmObject(ObjSelfRaw)).intVal == ActionAttackObject

    # Self-attack or invalid target does not start combat.
    discard callAs(w, b, 37, vmObject(b), vmInt(0))
    check not ctx.stateOf(b).inCombat
    discard callAs(w, b, 37, vmObject(ObjInvalidRaw2), vmInt(0))
    check not ctx.stateOf(b).inCombat

    # SetIsDestroyable stores the three flags.
    discard callAs(w, a, 323, vmInt(0), vmInt(1), vmInt(1), vmObject(ObjSelfRaw))
    check not ctx.stateOf(a).destroyable
    check ctx.stateOf(a).raiseable
    check ctx.stateOf(a).selectableWhenDead

    # GetIsWeaponEffective: DR power and 100% immunity block.
    ctx.setState(a, proc (st: var CombatState) =
      st.weapon = r.weaponFromBaseItem(0).get())   # piercing, enh 0
    ctx.setState(b, proc (st: var CombatState) =
      st.damageReduction = 5
      st.damageReductionPower = 1)
    check callAs(w, a, 422, vmObject(b), vmInt(0)).intVal == 0
    ctx.setState(a, proc (st: var CombatState) =
      st.weapon.enhancement = 2)
    check callAs(w, a, 422, vmObject(b), vmInt(0)).intVal == 1
    ctx.setState(b, proc (st: var CombatState) =
      st.damageReduction = 0
      st.damageImmunity[DamageTypePiercing] = 100)
    check callAs(w, a, 422, vmObject(b), vmInt(0)).intVal == 0
    check callAs(w, a, 422, vmObject(ObjInvalidRaw2), vmInt(0)).intVal == 1

  test "combat round loop: events, death, killer, retaliation, initiative":
    var scripts = initTable[string, string]()
    scripts["e_attacked"] = printStrBody("attacked")
    scripts["e_damaged"] = printStrBody("damaged")
    scripts["e_death"] = killerTagBody()
    let w = scriptWorld(scripts, combatRules())
    let ctx = w.host.ctx
    let area = ctx.addObject(okArea, "a", "Area", "a")
    let hero = ctx.addObject(okCreature, "hero", "Hero", "hero", area)
    let mob = ctx.addObject(okCreature, "mob", "Mob", "mob", area)
    ctx.chars[hero] = fighter(1, hp = 50)
    ctx.chars[mob] = fighter(1, hp = 5)
    ctx.objects[mob].onAttacked = "e_attacked"
    ctx.objects[mob].onDamaged = "e_damaged"
    ctx.objects[mob].onDeath = "e_death"
    ctx.setState(hero, proc (st: var CombatState) =
      st.weapon = WeaponProfile(diceCount: 1, dieSides: 1, flatDamage: 100,
        damageType: DamageTypeSlashing, critRange: 1, critMultiplier: 2)
      st.attackBonus = 100)
    ctx.setState(mob, proc (st: var CombatState) =
      st.weapon = WeaponProfile(diceCount: 1, dieSides: 1, flatDamage: 5,
        damageType: DamageTypeBludgeoning, critRange: 1, critMultiplier: 2)
      st.attackBonus = 100)

    discard callAs(w, hero, 37, vmObject(mob), vmInt(0))
    for i in 0 ..< 5:
      if ctx.creatureDead(mob): break
      w.advance(RoundMs)
    check w.host.errors.len == 0
    check ctx.creatureDead(mob)
    check call(w, 140, vmObject(mob)).intVal == 1
    check not ctx.stateOf(hero).inCombat
    check call(w, 320, vmObject(hero)).intVal == 0
    check call(w, 316, vmObject(hero)).objVal == ObjInvalidRaw2
    check ctx.stateOf(hero).attemptedTarget == 0
    check call(w, 346, vmObject(mob)).objVal == hero
    check callAs(w, mob, 344, vmInt(DamageTypeSlashing)).intVal > 0
    check callAs(w, mob, 345).intVal > 0
    # Event order: attacked, damaged, then the killer's tag.
    let idxA = ctx.logs.find("attacked")
    let idxD = ctx.logs.find("damaged")
    let idxK = ctx.logs.find("hero")
    check idxA >= 0 and idxD > idxA and idxK > idxD
    check ctx.logs[^1] == "hero"
    # Dead target does not retaliate/act.
    check not ctx.stateOf(mob).inCombat

    # Retaliation: a survivor enters combat against its attacker.
    let w2 = scriptWorld(initTable[string, string](), combatRules())
    let c2 = w2.host.ctx
    let ar = c2.addObject(okArea, "a", "Area", "a")
    let p1 = c2.addObject(okCreature, "p1", "P1", "p1", ar)
    let p2 = c2.addObject(okCreature, "p2", "P2", "p2", ar)
    c2.chars[p1] = fighter(1, hp = 100)
    c2.chars[p2] = fighter(1, hp = 100)
    c2.setState(p1, proc (st: var CombatState) =
      st.weapon = WeaponProfile(diceCount: 1, dieSides: 1, flatDamage: 5,
        damageType: DamageTypeBludgeoning, critRange: 1, critMultiplier: 2)
      st.attackBonus = 100)
    c2.setState(p2, proc (st: var CombatState) =
      st.weapon = WeaponProfile(diceCount: 1, dieSides: 1, flatDamage: 5,
        damageType: DamageTypeBludgeoning, critRange: 1, critMultiplier: 2)
      st.attackBonus = 100)
    w2.startCombat(p1, p2)
    w2.advance(RoundMs)
    if not c2.stateOf(p2).inCombat:
      # Natural 1 on the first attack: try another round.
      w2.advance(RoundMs)
    check c2.stateOf(p2).inCombat
    check c2.stateOf(p2).attackTarget == p1
    w2.advance(RoundMs)
    check c2.stateOf(p1).totalDamageTaken > 0

    # Initiative order: higher initiative acts first in a round.
    var s3 = initTable[string, string]()
    s3["e_tag"] = lastAttackerTagBody()
    let w3 = scriptWorld(s3, combatRules())
    let c3 = w3.host.ctx
    let a3 = c3.addObject(okArea, "a", "Area", "a")
    let tgt = c3.addObject(okCreature, "t", "Target", "target", a3)
    let hi = c3.addObject(okCreature, "high", "High", "high", a3)
    let lo = c3.addObject(okCreature, "low", "Low", "low", a3)
    c3.chars[tgt] = fighter(1, hp = 1000)
    c3.chars[hi] = fighter(1, hp = 50)
    c3.chars[lo] = fighter(1, hp = 50)
    c3.objects[tgt].onDamaged = "e_tag"
    for id in [hi, lo]:
      c3.setState(id, proc (st: var CombatState) =
        st.weapon = WeaponProfile(diceCount: 1, dieSides: 1,
          damageType: DamageTypeSlashing, critRange: 1, critMultiplier: 2)
        st.attackBonus = 100)
    w3.startCombat(hi, tgt)
    w3.startCombat(lo, tgt)
    # Force both due at the first boundary with distinct initiative.
    c3.setState(hi, proc (st: var CombatState) =
      st.initiative = 20
      st.nextAttackMs = RoundMs)
    c3.setState(lo, proc (st: var CombatState) =
      st.initiative = 1
      st.nextAttackMs = RoundMs)
    w3.advance(RoundMs)
    check c3.logs.len >= 2
    check c3.logs[0] == "high"
    check c3.logs[1] == "low"

  test "multiple attacks per round scale with BAB":
    check attackCount(0) == 1
    check attackCount(1) == 1
    check attackCount(5) == 1
    check attackCount(6) == 2
    check attackCount(10) == 2
    check attackCount(11) == 3
    check attackCount(16) == 4
    check attackCount(20) == 4
    var scripts = initTable[string, string]()
    scripts["e_a"] = printStrBody("A")
    let w = scriptWorld(scripts, combatRules())
    let ctx = w.host.ctx
    let area = ctx.addObject(okArea, "a", "Area", "a")
    let atk = ctx.addObject(okCreature, "atk", "Atk", "atk", area)
    let tgt = ctx.addObject(okCreature, "tgt", "Tgt", "tgt", area)
    ctx.chars[atk] = fighter(6, hp = 100)       # BAB 6 -> two attacks
    ctx.chars[tgt] = fighter(1, hp = 1000)
    ctx.objects[tgt].onAttacked = "e_a"
    ctx.setState(atk, proc (st: var CombatState) =
      st.attackBonus = 100)
    w.startCombat(atk, tgt)
    w.advance(RoundMs)
    check ctx.logs.len == 2

  test "weapon profiles from game data (local assets; skipped if absent)":
    if not dirExists("data/base"):
      skip()
    else:
      let stack = buildDefaultStack("data/base")
      let r = newRulesFromResman(stack.rm)
      let short = r.weaponFromBaseItem(0)
      check short.isSome
      check short.get().dieSides == 6 and short.get().diceCount == 1
      check short.get().damageType == DamageTypePiercing
      check short.get().critRange == 2
      let long = r.weaponFromBaseItem(1).get()
      check long.dieSides == 8 and long.damageType == DamageTypeSlashing
      let axe = r.weaponFromBaseItem(2).get()
      check axe.critMultiplier == 3 and axe.critRange == 1
      # Armor rows have no weapon dice.
      var foundNonWeapon = false
      for row in 0 ..< 40:
        let opt = r.weaponFromBaseItem(int32(row))
        if opt.isNone: foundNonWeapon = true
      check foundNonWeapon
