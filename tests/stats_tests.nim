import std/[algorithm, json, math, options, os, streams, strutils, tables,
            unittest]

import neverwinter/[gff, nwscript/nwasm]
import newnw/[ncs, nwvm, natives, host, rules, combat, world, stats, layers]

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
  result["skills"] = mk2da(["Label", "KeyAbility", "Untrained",
                            "AllClassesCanUse"], skills)

  result["baseitems"] = mk2da(
    ["Label", "NumDice", "DieToRoll", "CritThreat", "CritHitMult",
     "WeaponType", "RangedWeapon"],
    @[
      @["shortsword", "1", "6", "2", "2", "1", "****"],
      @["armor", "****", "****", "****", "****", "0", "****"],
    ])

proc combatRules(): Rules =
  let tables = combatTables()
  newRules(proc (name: string): Option[string] =
    if tables.hasKey(name): some(tables[name]) else: none(string))

proc fighter(level: int32, hp: int32,
             abilities: array[6, int32] = [16'i32, 14, 14, 10, 10, 10]):
    Character =
  result = Character(race: 6, baseAbilities: abilities,
                     sizeCategory: SizeMedium,
                     baseSkills: initTable[int32, int32](), feats: @[],
                     classes: @[ClassLevel(classId: 0, level: level)])
  result.maxHp = hp
  result.currentHp = hp

proc setState(ctx: EngineCtx, id: uint32, mutate: proc (st: var CombatState)) =
  var st = ctx.stateOf(id)
  mutate(st)
  ctx.combat[id] = st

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

proc attackScriptBody(targetId: uint32): string =
  ## ActionAttack(target)
  var a: Asm
  discard a.cI(0); discard a.cO(targetId); discard a.act(37, 2)
  a.ret
  a.bytes

proc damagedScriptBody(tag: string): string =
  ## WriteTimestampedLogEntry(tag)
  var a: Asm
  discard a.cS(tag); discard a.act(560, 1)
  a.ret
  a.bytes

proc deathXpScriptBody(amount: int32): string =
  ## GiveXPToCreature(GetLastKiller(), amount); WriteTimestampedLogEntry("slain")
  var a: Asm
  discard a.cI(amount)           # arg1 pushed first (args pop reverse)
  discard a.act(437, 0)          # GetLastKiller() -> arg0 object
  discard a.act(393, 2)          # GiveXPToCreature(GetLastKiller(), amount)
  discard a.cS("slain"); discard a.act(560, 1)
  a.ret
  a.bytes

proc scriptWorld(scripts: ref Table[string, string],
                 rules: Rules): World =
  newWorld(proc (name: string): Option[string] =
             if scripts[].hasKey(name): some(scripts[][name])
             else: none(string),
           rules = rules)

type
  CombatRun = object
    world: World
    attacker, defender: uint32
    stats: CombatStats

proc runScriptedCombat(seed: uint64 = DefaultCombatSeed,
                       attackerHp = 200'i32, defenderHp = 30'i32):
    CombatRun =
  ## Deterministic scripted encounter: an NCS script issues ActionAttack,
  ## OnDamaged logs, OnDeath awards XP, and the world's event loop plays out
  ## rounds until one side dies (or 60 rounds elapse).
  var scripts = newTable[string, string]()
  let rules = combatRules()
  let w = scriptWorld(scripts, rules)
  let ctx = w.host.ctx
  w.rng = Rng(state: seed)
  let area = ctx.addObject(okArea, "arena", "Arena", "arena")
  let hero = ctx.addObject(okCreature, "hero", "Hero", "hero", area)
  let mob = ctx.addObject(okCreature, "mob", "Mob", "mob", area)
  ctx.chars[hero] = fighter(5, attackerHp)
  ctx.chars[mob] = fighter(5, defenderHp)
  let weapon = rules.weaponFromBaseItem(0).get()    # shortsword 1d6
  setState(ctx, hero, proc (st: var CombatState) = st.weapon = weapon)
  setState(ctx, mob, proc (st: var CombatState) = st.weapon = weapon)
  # Light armor on both: AC 10 + armor 3 + DEX 2 = 15.
  setState(ctx, hero, proc (st: var CombatState) = st.ac.armor = 3)
  setState(ctx, mob, proc (st: var CombatState) = st.ac.armor = 3)
  scripts["sc_attack"] = attackScriptBody(mob)
  scripts["sc_damaged"] = damagedScriptBody("damaged")
  scripts["sc_death"] = deathXpScriptBody(150)
  ctx.objects[hero].onDamaged = "sc_damaged"
  ctx.objects[mob].onDamaged = "sc_damaged"
  ctx.objects[mob].onDeath = "sc_death"
  ctx.objects[hero].onDeath = "sc_death"
  # Script starts the fight on the hero.
  w.dispatch(EventArgs(kind: evHeartbeat, selfId: hero),
             proc () = discard w.host.runNamed("sc_attack"))
  for i in 0 ..< 60:
    if ctx.creatureDead(mob) or ctx.creatureDead(hero): break
    w.advance(RoundMs)
  CombatRun(world: w, attacker: hero, defender: mob, stats: w.stats)

suite "combat stats accumulator and JSON":

  test "record and summarize a deterministic sample stream":
    var s: CombatStats
    s.recordRound(1)
    s.recordRound(1)
    s.recordAttack(true, false)
    s.recordAttack(true, true)
    s.recordAttack(false, false)
    s.recordDamage(5, DamageTypeSlashing)
    s.recordDamage(0, DamageTypeSlashing)
    s.recordKill()
    s.recordRound(2)
    s.recordDamage(11, DamageTypeSlashing)
    s.recordXp(150)
    s.recordXp(-20)
    check s.rounds == 2
    check s.attacks == 3
    check s.hits == 2
    check s.misses == 1
    check s.crits == 1
    check s.kills == 1
    check s.damageTotal == 16
    check s.damageSamples == @[5'i32, 11'i32]
    check s.damageByType[DamageTypeSlashing] == 16
    check s.roundDamage == @[5'i64, 11'i64]
    check s.xpTotal == 130

    let sm = s.summarize(damageBucketWidth = 4)
    check sm.damage.count == 2
    check sm.damage.total == 16
    check sm.damage.mean == 8.0
    check sm.damage.min == 5 and sm.damage.max == 11
    check sm.damage.bucketBase == 0 and sm.damage.bucketWidth == 4
    # buckets 0-3, 4-7 (value 5), 8-11 (value 11)
    check sm.damage.buckets == @[0, 1, 1]
    check sm.roundDamage.mean == 8.0
    check sm.xpTotal == 130

  test "JSON round trip preserves stats":
    var s: CombatStats
    s.recordRound(0)
    s.recordAttack(true, true)
    s.recordDamage(9, DamageTypePiercing)
    s.recordDamage(4, DamageTypeFire)
    s.recordKill()
    s.recordXp(75)
    let text = s.statsText
    check text.contains("\"format\":\"newnw-stats-v1\"")
    let back = parseStats(text)
    check back.rounds == 1
    check back.attacks == 1 and back.hits == 1 and back.crits == 1
    check back.damageTotal == 13
    check back.damageSamples == @[9'i32, 4'i32]
    check back.damageByType[DamageTypePiercing] == 9
    check back.damageByType[DamageTypeFire] == 4
    check back.roundDamage == @[13'i64]
    check back.kills == 1
    check back.xpTotal == 75
    check back.statsText == text

  test "rejects wrong JSON format":
    expect ValueError:
      discard parseStats("{\"format\":\"nope\"}")


suite "distribution summaries and annotated tolerance comparison":

  test "samples distribution quantiles and buckets":
    let d = distributionFromSamples(@[1'i32, 2, 2, 3, 4, 4, 5, 6, 9, 10])
    check d.count == 10
    check d.total == 46
    check d.min == 1 and d.max == 10
    check d.mean == 4.6
    check d.p50 == 4.0
    check d.p10 == 1.0
    check d.p90 == 9.0
    check d.bucketWidth == 1
    check d.buckets.len == 11    # values 0 .. 10 from base 0
    check d.buckets[0] == 0 and d.buckets[1] == 1 and d.buckets[2] == 2
    check d.buckets[10] == 1

  test "bucket-constructed distribution matches summary math":
    # Oracle-style histogram of 1d6+3: uniform 4..9, 10 samples each.
    let d = distributionFromBuckets(@[10, 10, 10, 10, 10, 10], 4, 1)
    check d.count == 60
    check d.mean == 6.5
    check d.min == 4 and d.max == 9
    check d.p50 == 6.0 or d.p50 == 7.0
    check d.buckets == @[10, 10, 10, 10, 10, 10]

  test "identical summaries compare clean with no annotations":
    var a, b: CombatStats
    for s in [addr a, addr b]:
      s[].recordRound(1)
      s[].recordAttack(true, false)
      s[].recordDamage(7, DamageTypeSlashing)
      s[].recordXp(50)
    let tol: seq[Tolerance] = @[]
    let rep = compareSummaries(a.summarize(), b.summarize(), tol)
    check rep.clean
    check rep.report.contains("OK   rounds")
    check not rep.report.contains("FAIL")
    check rep.verdicts.len > 5

  test "unannotated divergence fails; annotated tolerance passes":
    var refS, obsS: CombatStats
    refS.recordRound(1); refS.recordAttack(true, false)
    refS.recordDamage(10, DamageTypeSlashing)
    obsS.recordRound(1); obsS.recordAttack(true, false)
    obsS.recordDamage(11, DamageTypeSlashing)
    let refSum = refS.summarize()
    let obsSum = obsS.summarize()

    let strict = compareSummaries(obsSum, refSum, @[])
    check not strict.clean
    check strict.report.contains("FAIL damage.mean")
    check strict.report.contains("FAIL damageTotal")

    check parseTolerances("# comment\n{\"metric\":\"damage.mean\",\"rel\":0.15,\"reason\":\"sampling noise\"}") ==
      @[Tolerance(metric: "damage.mean", abs: 0.0, rel: 0.15,
                  reason: "sampling noise", side: "both")]

    let anns = @[
      Tolerance(metric: "damage.mean", abs: 2.0, reason: "mean tolerance"),
      Tolerance(metric: "damage.stdDev", abs: 2.0, reason: "spread tolerance"),
      Tolerance(metric: "damage.min", abs: 2.0, reason: "min jitter"),
      Tolerance(metric: "damage.max", abs: 2.0, reason: "max jitter"),
      Tolerance(metric: "damage.p10", abs: 2.0, reason: "quantile jitter"),
      Tolerance(metric: "damage.p25", abs: 2.0, reason: "quantile jitter"),
      Tolerance(metric: "damage.p50", abs: 2.0, reason: "quantile jitter"),
      Tolerance(metric: "damage.p75", abs: 2.0, reason: "quantile jitter"),
      Tolerance(metric: "damage.p90", abs: 2.0, reason: "quantile jitter"),
      Tolerance(metric: "damage.bin.*", abs: 1.0, reason: "bucket share noise"),
      Tolerance(metric: "damageTotal", rel: 0.15, reason: "total tolerance"),
      Tolerance(metric: "roundDamage.mean", abs: 2.0, reason: "round mean"),
      Tolerance(metric: "roundDamage.stdDev", abs: 2.0, reason: "round spread"),
      Tolerance(metric: "roundDamage.min", abs: 2.0, reason: "round min"),
      Tolerance(metric: "roundDamage.max", abs: 2.0, reason: "round max"),
      Tolerance(metric: "roundDamage.p10", abs: 2.0, reason: "round pct"),
      Tolerance(metric: "roundDamage.p25", abs: 2.0, reason: "round pct"),
      Tolerance(metric: "roundDamage.p50", abs: 2.0, reason: "round pct"),
      Tolerance(metric: "roundDamage.p75", abs: 2.0, reason: "round pct"),
      Tolerance(metric: "roundDamage.p90", abs: 2.0, reason: "round pct"),
      Tolerance(metric: "roundDamage.bin.*", abs: 1.0, reason: "round bins"),
    ]
    let rep = compareSummaries(obsSum, refSum, anns)
    check rep.clean
    check rep.report.contains("OK   damageTotal")
    check rep.report.contains("(annotated: total tolerance)")
    # A delta beyond the annotated tolerance still fails.
    let tight = @[Tolerance(metric: "damageTotal", rel: 0.05, reason: "tight")]
    let rep2 = compareSummaries(obsSum, refSum, tight)
    check not rep2.clean
    check rep2.report.contains("FAIL damageTotal")

  test "tolerance patterns, side filter and validation":
    check metricMatches("*", "anything")
    check metricMatches("damage.*", "damage.mean")
    check not metricMatches("damage.*", "roundDamage.mean")
    check metricMatches("damage.bin.4-7", "damage.bin.4-7")

    let anns = @[
      Tolerance(metric: "rounds", abs: 5.0, side: "oracle", reason: "oracle-only"),
      Tolerance(metric: "rounds", abs: 1.0, side: "both", reason: "both sides"),
    ]
    let tN = explicitTolerance(anns, "rounds", "newnw")
    check tN.found and tN.abs == 1.0 and tN.reason == "both sides"
    let tO = explicitTolerance(anns, "rounds", "oracle")
    check tO.found and tO.abs == 5.0 and tO.reason == "oracle-only"

    expect ValueError:
      discard parseTolerances("{\"metric\":\"rounds\",\"abs\":1}")
    expect ValueError:
      discard parseTolerances("{\"metric\":\"rounds\",\"abs\":-1,\"reason\":\"x\"}")
    expect ValueError:
      discard parseTolerances("{\"abs\":1,\"reason\":\"x\"}")
    check parseTolerances("").len == 0

  test "histogram comparison drives oracle dice distributions":
    let refD = distributionFromBuckets(@[10, 10, 10, 10, 10, 10], 4, 1)
    let obsD = distributionFromBuckets(@[12, 8, 11, 9, 10, 10], 4, 1)
    let anns = @[
      Tolerance(metric: "dmg.bin.*", abs: 0.05, reason: "2000-sample noise"),
      Tolerance(metric: "dmg.mean", abs: 0.5, reason: "sample mean noise"),
      Tolerance(metric: "dmg.stdDev", abs: 1.0, reason: "sample spread noise"),
      Tolerance(metric: "dmg.p10", abs: 1.0, reason: "quantile jitter"),
      Tolerance(metric: "dmg.p25", abs: 1.0, reason: "quantile jitter"),
      Tolerance(metric: "dmg.p50", abs: 1.0, reason: "quantile jitter"),
      Tolerance(metric: "dmg.p75", abs: 1.0, reason: "quantile jitter"),
      Tolerance(metric: "dmg.p90", abs: 1.0, reason: "quantile jitter"),
    ]
    let rep = compareHistograms(obsD, refD, anns, prefix = "dmg")
    check rep.clean
    check rep.report.contains("OK   dmg.mean")
    expect ValueError:
      discard compareHistograms(obsD,
        distributionFromBuckets(@[10, 10, 10, 10, 10, 10], 4, 2),
        anns, prefix = "dmg")


suite "scripted combat fixture":

  test "script-driven fight plays out, tracks stats and awards XP":
    let run = runScriptedCombat()
    let ctx = run.world.host.ctx
    check run.world.host.errors.join("; ") == ""
    check ctx.creatureDead(run.defender)
    check not ctx.creatureDead(run.attacker)
    let s = run.stats
    check s.kills == 1
    check s.rounds > 0
    check s.attacks == s.hits + s.misses
    check s.hits > 0
    check s.damageSamples.len == s.hits
    var sampleSum = 0'i64
    for v in s.damageSamples:
      # 1d6 + STR 3 (min 4); crits double the roll (max 18).
      check v >= 4 and v <= 18
      sampleSum += v
    check s.damageTotal == sampleSum
    check s.damageTotal == ctx.stateOf(run.defender).totalDamageTaken +
                            ctx.stateOf(run.attacker).totalDamageTaken
    check s.damageByType[DamageTypePiercing] == s.damageTotal
    check s.roundDamage.len == s.rounds
    var roundSum = 0'i64
    for v in s.roundDamage: roundSum += v
    check roundSum == s.damageTotal
    check s.xpTotal == 150
    check ctx.chars[run.attacker].xp == 150
    check "damaged" in ctx.logs
    check ctx.logs[^1] == "slain"

  test "same seed reproduces identical stats JSON; different seed differs":
    let a = runScriptedCombat(seed = 12345'u64)
    let b = runScriptedCombat(seed = 12345'u64)
    let c = runScriptedCombat(seed = 999'u64)
    check a.stats.statsText == b.stats.statsText
    check a.stats.statsText != c.stats.statsText
    # Re-running the same seed gives a clean oracle-style self comparison.
    check compareSummaries(a.stats.summarize(), b.stats.summarize(), @[]).clean

  test "stats stay consistent across many seeds":
    var totalRounds = 0
    var totalAttacks = 0
    var totalHits = 0
    for seed in 1'u64 .. 25'u64:
      let r = runScriptedCombat(seed = seed * 7919'u64)
      check r.world.host.errors.join("; ") == ""
      check r.stats.kills == 1
      check r.stats.hits <= r.stats.attacks
      check r.stats.rounds >= 1 and r.stats.rounds <= 60
      check r.stats.xpTotal == 150
      totalRounds += r.stats.rounds
      totalAttacks += r.stats.attacks
      totalHits += r.stats.hits
    check totalAttacks > 0
    # BAB 5 + STR 3 vs AC 15 hits on d20 >= 4: 85% expected.
    let rate = float(totalHits) / float(totalAttacks)
    check rate > 0.60 and rate < 1.0


# ---- oracle dice probe (same compiled NCS runs in oracle and newnw) ----

type
  ProbeLine = object
    series: string
    n: int
    counts: seq[int]

proc parseProbeEvent(ev: string): ProbeLine =
  let parts = ev.splitWhitespace()
  if parts.len < 4 or parts[0] != "NWNSTATS":
    raise newException(ValueError, "not an NWNSTATS line: " & ev)
  result.series = parts[1]
  result.n = parseInt(parts[2])
  for i in 3 ..< parts.len:
    result.counts.add parseInt(parts[i])

proc probeDistribution(series: string, counts: seq[int]): Distribution =
  case series
  of "d20": distributionFromBuckets(counts, 1, 1)
  of "dmg": distributionFromBuckets(counts, 4, 1)
  else: raise newException(ValueError, "unknown probe series: " & series)

suite "oracle dice probe dual-run (M2.9)":

  test "compiled probe runs in newnw VM and matches oracle distributions":
    const ProbeNcs = "tests/fixtures/stats_probe.ncs"
    const OracleFile = "tests/corpus/PRC8_Tester/oracle_stats_probe.jsonl"
    const AnnFile = "tests/corpus/PRC8_Tester/stats_annotations.jsonl"
    if not fileExists(ProbeNcs) or not fileExists(OracleFile):
      skip()
    else:
      let probeBytes = readFile(ProbeNcs)
      let w = newWorld(proc (name: string): Option[string] =
        if name.toLowerAscii == "stats_probe": some(probeBytes)
        else: none(string))
      discard w.host.runEntry("stats_probe", w.host.ctx.moduleId)
      check w.host.errors.join("; ") == ""

      var newnwLines: seq[ProbeLine] = @[]
      for ev in w.host.ctx.logs:
        if ev.startsWith("NWNSTATS"):
          newnwLines.add parseProbeEvent(ev)
      var oracleLines: seq[ProbeLine] = @[]
      for line in readFile(OracleFile).splitLines():
        let s = line.strip
        if s.len == 0: continue
        let ev = parseJson(s)["event"].getStr
        if ev.startsWith("NWNSTATS"): oracleLines.add parseProbeEvent(ev)
      check newnwLines.len == 2
      check oracleLines.len == 2

      let tolerances = loadTolerances(AnnFile)
      check tolerances.len >= 10
      for i in 0 ..< 2:
        let nw = newnwLines[i]
        let orc = oracleLines[i]
        check nw.series == orc.series
        check nw.n == 2000 and orc.n == 2000
        check nw.counts.len == orc.counts.len
        var sumNew = 0
        for c in nw.counts: sumNew += c
        check sumNew == 2000
        let obs = probeDistribution(nw.series, nw.counts)
        let refD = probeDistribution(orc.series, orc.counts)
        let rep = compareHistograms(obs, refD, tolerances,
                                    side = "newnw", prefix = nw.series)
        check rep.clean
        check rep.report.contains("OK   " & nw.series & ".mean")
        check rep.report.contains("OK   " & nw.series & ".bin.")
        # Tolerances are actually required: without them the independent
        # streams diverge.
        let strict = compareHistograms(obs, refD, @[],
                                       side = "newnw", prefix = nw.series)
        check not strict.clean


# ---- oracle combat dual-run (M2.9) ----

const CombatProbeDir = "tests/fixtures/combat_probe"
const CombatOracleFile = "tests/corpus/PRC8_Tester/oracle_combat_probe.jsonl"
const CombatAnnotationFile =
  "tests/corpus/PRC8_Tester/combat_annotations.jsonl"

proc gffBytes(root: GffRoot): string =
  let io = newStringStream("")
  write(io, root)
  io.data

proc textLoc(s: string): GffCExoLocString =
  result = newCExoLocString()
  result.entries[0] = s

proc isEnduranceTag(tag: string): bool =
  tag.len == 7 and
    (tag.startsWith("nwcp_a") or tag.startsWith("nwcp_d")) and
    tag[6] in {'0' .. '7'}

proc oracleCombatStats(path: string): CombatStats =
  ## Rebuilds the oracle's combat observations (NWNCOMBAT events from the
  ## nwnxee run) into the same CombatStats shape newnw records. Endurance
  ## pairs run for R complete rounds (the minimum attack count over those
  ## creatures; a timeout-cut partial round is dropped per attacker). The
  ## killing blow is not reported through OnDamaged, so a death adds one hit
  ## to `hits` but no damage sample.
  var attackCounts = initTable[string, int]()
  var attacks: seq[tuple[attacker: string, ord: int]] = @[]
  var hits: seq[tuple[attacker: string, ord: int, dmg: int32]] = @[]
  var deaths = 0
  var xp = 0'i64
  for line in readFile(path).splitLines():
    let s = line.strip
    if s.len == 0: continue
    let ev = parseJson(s)["event"].getStr
    let p = ev.splitWhitespace()
    if p.len < 3 or p[0] != "NWNCOMBAT": continue
    case p[1]
    of "attack":
      let att = p[2]
      attackCounts[att] = attackCounts.getOrDefault(att, 0) + 1
      attacks.add (att, attackCounts[att])
    of "hit":
      let att = p[2]
      let dmg = parseInt(p[4]).int32
      if parseInt(p[5]) != int(dmg):
        raise newException(ValueError,
          "oracle hit delta/total mismatch: " & ev)
      hits.add (att, attackCounts.getOrDefault(att, 0), dmg)
    of "death":
      inc deaths
      xp += int64(parseInt(p[5]) - parseInt(p[4]))
    else: discard
  var R = high(int)
  for att, c in attackCounts:
    if isEnduranceTag(att): R = min(R, c)
  if R == high(int): R = 0
  result = CombatStats()
  result.rounds = R
  result.kills = deaths
  result.xpTotal = xp
  result.roundDamage = newSeq[int64](R)
  var keptAttacks = 0
  var recordedHits = 0
  for a in attacks:
    if not isEnduranceTag(a.attacker) or a.ord <= R: inc keptAttacks
  for h in hits:
    if isEnduranceTag(h.attacker) and h.ord > R: continue
    inc recordedHits
    result.damageSamples.add h.dmg
    result.damageTotal += int64(h.dmg)
    if h.dmg >= 12: inc result.crits   # normal 6..11, crit 12..22
    let idx = h.ord - 1
    if idx >= 0 and idx < result.roundDamage.len:
      result.roundDamage[idx] += int64(h.dmg)
  result.attacks = keptAttacks
  result.hits = recordedHits + deaths
  result.misses = keptAttacks - result.hits

proc runCombatProbeWorld(rounds: int): World =
  ## Loads the newnw-side combat fixture (same templates/GIT/scripts as the
  ## oracle module) with base-game rules and advances `rounds` rounds.
  let stack = buildDefaultStack("data/base")
  let rules = newRulesFromResman(stack.rm)
  var files = initTable[string, string]()
  files["nw_cp_duelist.utc"] = readFile(CombatProbeDir / "nw_cp_duelist.utc")
  files["nw_cp_target.utc"] = readFile(CombatProbeDir / "nw_cp_target.utc")
  files["nw_cp_sword.uti"] = readFile(CombatProbeDir / "nw_cp_sword.uti")
  files["probe.git"] = readFile(CombatProbeDir / "nw_cp.git")
  for name in ["nw_cp_main", "nw_cp_attacked", "nw_cp_damaged",
               "nw_cp_death"]:
    files[name & ".ncs"] = readFile(CombatProbeDir / (name & ".ncs"))

  var ifo = newGffRoot("IFO ")
  ifo.putValue("Mod_Name", GffCExoLocString, textLoc("newnw combat probe"))
  ifo.putValue("Mod_Tag", GffCExoString, GffCExoString("NWCP"))
  var areas = newGffList()
  var areaRef = newGffStruct()
  areaRef.putValue("Area_Name", GffResRef, GffResRef("probe"))
  areas.add areaRef
  ifo.putValue("Mod_Area_list", GffList, areas)
  ifo.putValue("Mod_Entry_Area", GffResRef, GffResRef("probe"))
  ifo.putValue("Mod_OnModLoad", GffResRef, GffResRef("nw_cp_main"))
  files["module.ifo"] = gffBytes(ifo)
  var are = newGffRoot("ARE ")
  are.putValue("Tag", GffCExoString, GffCExoString("probe"))
  are.putValue("Name", GffCExoLocString, textLoc("Probe Area"))
  files["probe.are"] = gffBytes(are)

  let scriptResolver = proc (name: string): Option[string] =
    let key = name & ".ncs"
    if files.hasKey(key): some(files[key]) else: none(string)
  let resResolver = proc (resref, ext: string): Option[string] =
    let key = resref & "." & ext
    if files.hasKey(key): some(files[key]) else: none(string)
  let w = newWorld(scriptResolver, rules = rules)
  discard loadModule(w, resResolver)
  discard w.host.runEntry("nw_cp_main", w.host.ctx.moduleId)
  w.advance(0)   # run the queued AssignCommand/ActionAttack actions at t=0
  for i in 0 ..< rounds: w.advance(RoundMs)
  w

suite "oracle combat dual-run (M2.9)":

  test "oracle combat probe events rebuild a complete reference":
    if not fileExists(CombatOracleFile): skip()
    else:
      let refS = oracleCombatStats(CombatOracleFile)
      check refS.rounds >= 10
      check refS.kills == 1
      check refS.xpTotal == 150
      check refS.attacks == refS.hits + refS.misses
      check refS.attacks > 200
      check refS.hits > 200
      check refS.damageSamples.len == refS.hits - 1
      # Normal hits 6..11, confirmed crits 12..22.
      for v in refS.damageSamples:
        check v >= 6 and v <= 22
      check refS.crits > 0
      check refS.roundDamage.len == refS.rounds
      var rdSum = 0'i64
      for v in refS.roundDamage: rdSum += v
      check rdSum == refS.damageTotal

  test "newnw combat probe matches oracle reference within annotation":
    if not fileExists(CombatOracleFile) or not dirExists("data/base") or
       not fileExists(CombatProbeDir / "nw_cp.git"):
      skip()
    else:
      let refS = oracleCombatStats(CombatOracleFile)
      let w = runCombatProbeWorld(refS.rounds)
      check w.host.errors.join("; ") == ""
      let obs = w.stats
      check obs.rounds == refS.rounds
      check obs.kills == 1
      check obs.xpTotal == 150
      for v in obs.damageSamples:
        check v >= 6 and v <= 22
      # Script-side cross-check: the same compiled NCS logging script runs in
      # newnw; GetTotalDamageDealt reports the triggering hit's applied
      # damage (oracle semantics), matching CombatStats samples in order.
      var logged: seq[int32] = @[]
      for ev in w.host.ctx.logs:
        if ev.startsWith("NWNCOMBAT hit "):
          let p = ev.splitWhitespace()
          logged.add parseInt(p[5]).int32
      check logged == obs.damageSamples
      let tol = loadTolerances(CombatAnnotationFile)
      check tol.len > 0
      let rep = compareSummaries(obs.summarize(), refS.summarize(), tol)
      if not rep.clean: echo rep.report
      check rep.clean
      # Independent PRNG streams: without tolerances the run diverges.
      let strict = compareSummaries(obs.summarize(), refS.summarize(), @[])
      check not strict.clean
