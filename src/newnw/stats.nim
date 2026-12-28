## Combat statistics and oracle stat comparison (M2.9).
##
## The simulation keeps a `CombatStats` accumulator on the world: combat
## rounds, attacks/hits/crits, damage samples (applied damage per hit),
## per-round damage and XP awarded to characters. It serializes as
## `newnw-stats-v1` JSON.
##
## Comparisons against oracle (or baseline) summaries use annotated
## tolerances: a JSONL file of `{"metric": ..., "rel"/"abs": ..., "reason":
## ...}` lines. Metrics without a matching annotation must match exactly;
## annotated metrics pass within threshold and record why a tolerance exists.

import std/[algorithm, json, math, os, sequtils, strutils, tables]

const
  StatsFormat* = "newnw-stats-v1"

type
  CombatStats* = object
    rounds*: int
    attacks*, hits*, misses*, crits*, kills*: int
    damageTotal*: int64
    damageSamples*: seq[int32]          # applied damage of each damaging hit
    damageByType*: Table[int32, int64]  # dtype -> applied damage
    roundDamage*: seq[int64]            # total damage per combat round
    xpTotal*: int64
    lastRoundIdx*: int64
    hasRound*: bool

  Distribution* = object
    count*: int
    total*: int64
    mean*, stdDev*: float64
    min*, max*: int32
    p10*, p25*, p50*, p75*, p90*: float64
    bucketBase*, bucketWidth*: int32
    buckets*: seq[int]

  StatsSummary* = object
    rounds*, attacks*, hits*, misses*, crits*, kills*: int
    damageTotal*: int64
    xpTotal*: int64
    damage*: Distribution
    roundDamage*: Distribution

  Tolerance* = object
    metric*: string
    abs*, rel*: float64
    reason*: string
    side*: string    # "both" (default), "oracle", "newnw"

  MetricVerdict* = object
    metric*: string
    observed*, reference*: float64
    tolerance*: float64
    delta*: float64
    ok*: bool
    annotated*: bool
    reason*: string

  CompareReport* = object
    clean*: bool
    verdicts*: seq[MetricVerdict]
    report*: string

# ---- collection ----

proc recordRound*(s: var CombatStats, roundIdx: int64) =
  ## The first combat turn in a new round opens a round and a damage bucket.
  if not s.hasRound or roundIdx != s.lastRoundIdx:
    s.hasRound = true
    s.lastRoundIdx = roundIdx
    inc s.rounds
    s.roundDamage.add 0

proc recordAttack*(s: var CombatStats, hit, crit: bool) =
  inc s.attacks
  if hit: inc s.hits else: inc s.misses
  if crit: inc s.crits

proc recordDamage*(s: var CombatStats, applied: int32, dtype: int32) =
  if applied <= 0: return
  s.damageTotal += applied
  s.damageSamples.add applied
  s.damageByType[dtype] = s.damageByType.getOrDefault(dtype, 0) + applied
  if s.roundDamage.len > 0: s.roundDamage[^1] += applied
  else: s.roundDamage.add applied

proc recordKill*(s: var CombatStats) =
  inc s.kills

proc recordXp*(s: var CombatStats, delta: int64) =
  s.xpTotal += delta

# ---- JSON ----

proc toJson*(s: CombatStats): JsonNode =
  var samples = newJArray()
  for v in s.damageSamples: samples.add %v
  var byType = newJObject()
  var dtypes = toSeq(s.damageByType.keys)
  dtypes.sort()
  for k in dtypes: byType[$k] = %s.damageByType[k]
  var rounds = newJArray()
  for v in s.roundDamage: rounds.add %v
  result = %* {
    "format": StatsFormat,
    "rounds": s.rounds,
    "attacks": s.attacks,
    "hits": s.hits,
    "misses": s.misses,
    "crits": s.crits,
    "kills": s.kills,
    "damageTotal": s.damageTotal,
    "damageSamples": samples,
    "damageByType": byType,
    "roundDamage": rounds,
    "xpTotal": s.xpTotal
  }

proc getInt64(n: JsonNode, key: string, default = 0'i64): int64 =
  if n.hasKey(key) and n[key].kind in {JInt, JFloat}:
    if n[key].kind == JInt: n[key].getBiggestInt else: int64(n[key].getFloat)
  else: default

proc statsFromJson*(j: JsonNode): CombatStats =
  if j.kind != JObject: raise newException(ValueError, "stats JSON must be an object")
  if not j.hasKey("format") or j["format"].getStr != StatsFormat:
    raise newException(ValueError, "unsupported stats format: " &
      (if j.hasKey("format"): j["format"].getStr else: "<missing>"))
  result.rounds = int(getInt64(j, "rounds"))
  result.attacks = int(getInt64(j, "attacks"))
  result.hits = int(getInt64(j, "hits"))
  result.misses = int(getInt64(j, "misses"))
  result.crits = int(getInt64(j, "crits"))
  result.kills = int(getInt64(j, "kills"))
  result.damageTotal = getInt64(j, "damageTotal")
  result.xpTotal = getInt64(j, "xpTotal")
  if j.hasKey("damageSamples"):
    for v in j["damageSamples"]: result.damageSamples.add int32(v.getBiggestInt)
  if j.hasKey("damageByType") and j["damageByType"].kind == JObject:
    for k, v in j["damageByType"].pairs:
      var key = 0'i32
      try: key = int32(parseInt(k))
      except ValueError: continue
      result.damageByType[key] = v.getBiggestInt
  if j.hasKey("roundDamage"):
    for v in j["roundDamage"]: result.roundDamage.add v.getBiggestInt
  if result.roundDamage.len > 0:
    result.hasRound = true
    result.lastRoundIdx = result.roundDamage.len - 1

proc parseStats*(text: string): CombatStats =
  statsFromJson(parseJson(text))

proc statsText*(s: CombatStats): string =
  $toJson(s)

# ---- distribution summaries ----

proc percentile(sorted: seq[int32], p: float64): float64 =
  if sorted.len == 0: return 0.0
  let idx = clamp(int(ceil(p * float(sorted.len))) - 1, 0, sorted.len - 1)
  float(sorted[idx])

proc distributionFromSamples*(values: openArray[int32],
                              bucketWidth: int32 = 1): Distribution =
  ## Summary of raw samples: count, total, mean, population stddev, min/max,
  ## nearest-rank percentiles, and histogram buckets starting at `base`=0
  ## (or aligned down for negative values).
  let width = max(1'i32, bucketWidth)
  result.bucketWidth = width
  result.count = values.len
  if values.len == 0:
    result.bucketBase = 0
    return
  var v = @values
  v.sort()
  result.min = v[0]
  result.max = v[^1]
  var sum = 0.0
  for x in v: sum += float(x)
  result.total = int64(sum)
  result.mean = sum / float(v.len)
  var sq = 0.0
  for x in v: sq += (float(x) - result.mean) ^ 2
  result.stdDev = sqrt(sq / float(v.len))
  result.p10 = percentile(v, 0.10)
  result.p25 = percentile(v, 0.25)
  result.p50 = percentile(v, 0.50)
  result.p75 = percentile(v, 0.75)
  result.p90 = percentile(v, 0.90)
  result.bucketBase = if result.min >= 0: 0
                      else: int32((int(result.min) div int(width)) * int(width))
  let span = int(result.max) - int(result.bucketBase)
  let nBuckets = max(1, span div int(width) + 1)
  result.buckets = newSeq[int](nBuckets)
  for x in v:
    let i = (int(x) - int(result.bucketBase)) div int(width)
    if i >= 0 and i < nBuckets: inc result.buckets[i]

proc distributionFromSamples*(values: openArray[int64],
                              bucketWidth: int32 = 1): Distribution =
  var v32 = newSeq[int32](values.len)
  for i, x in values: v32[i] = int32(clamp(x, int64(low(int32)),
                                           int64(high(int32))))
  distributionFromSamples(v32, bucketWidth)

proc distributionFromBuckets*(counts: openArray[int], bucketBase,
                              bucketWidth: int32): Distribution =
  ## Builds a distribution from bucket counts (e.g. an oracle histogram);
  ## bucket value = bucketBase + i * bucketWidth (+ (width-1)/2 for bins
  ## wider than 1).
  let width = max(1'i32, bucketWidth)
  let base = bucketBase
  result.bucketBase = base
  result.bucketWidth = width
  result.count = 0
  result.buckets = @[]
  for c in counts:
    result.buckets.add max(0, c)
    result.count += max(0, c)
  if result.count == 0: return
  let bs = result.buckets
  template bucketVal(i: int): float64 =
    float(base) + float(i) * float(width) + float(width - 1) / 2.0
  var sum = 0.0
  var first = -1
  var last = -1
  for i, c in bs:
    if c <= 0: continue
    if first < 0: first = i
    last = i
    sum += float(c) * bucketVal(i)
  let mean = sum / float(result.count)
  var sq = 0.0
  for i, c in bs:
    if c <= 0: continue
    sq += float(c) * (bucketVal(i) - mean) ^ 2
  result.mean = mean
  result.stdDev = sqrt(sq / float(result.count))
  result.total = int64(round(sum))
  result.min = int32(round(bucketVal(first)))
  result.max = int32(round(bucketVal(last)))
  let totalCount = result.count
  template pct(p: float64): float64 =
    block:
      let target = int(ceil(p * float(totalCount)))
      var seen = 0
      var resVal = bucketVal(last)
      for i, c in bs:
        seen += c
        if seen >= target:
          resVal = bucketVal(i)
          break
      resVal
  result.p10 = pct(0.10)
  result.p25 = pct(0.25)
  result.p50 = pct(0.50)
  result.p75 = pct(0.75)
  result.p90 = pct(0.90)

proc summarize*(s: CombatStats, damageBucketWidth: int32 = 1,
                roundBucketWidth: int32 = 1): StatsSummary =
  StatsSummary(
    rounds: s.rounds, attacks: s.attacks, hits: s.hits, misses: s.misses,
    crits: s.crits, kills: s.kills, damageTotal: s.damageTotal,
    xpTotal: s.xpTotal,
    damage: distributionFromSamples(s.damageSamples, damageBucketWidth),
    roundDamage: distributionFromSamples(s.roundDamage, roundBucketWidth))

# ---- tolerance annotations ----

proc parseTolerances*(text: string): seq[Tolerance] =
  ## JSONL: one tolerance per line; blank lines and `#` comments skipped.
  for line in text.splitLines():
    let s = line.strip
    if s.len == 0 or s.startsWith("#"): continue
    let j = parseJson(s)
    var t = Tolerance(metric: j["metric"].getStr, side: "both")
    if j.hasKey("abs"): t.abs = j["abs"].getFloat
    if j.hasKey("rel"): t.rel = j["rel"].getFloat
    if j.hasKey("reason"): t.reason = j["reason"].getStr
    if j.hasKey("side"): t.side = j["side"].getStr
    if t.metric.len == 0:
      raise newException(ValueError, "tolerance annotation missing metric")
    if t.abs < 0 or t.rel < 0:
      raise newException(ValueError, "tolerance must be non-negative: " &
        t.metric)
    if t.reason.len == 0:
      raise newException(ValueError, "tolerance annotation needs a reason: " &
        t.metric)
    result.add t

proc loadTolerances*(path: string): seq[Tolerance] =
  if path.len == 0 or not fileExists(path): return @[]
  parseTolerances(readFile(path))

proc metricMatches*(pattern, metric: string): bool =
  if pattern == "*": return true
  if pattern.endsWith("*"):
    return metric.startsWith(pattern[0 ..< pattern.len - 1])
  pattern == metric

proc explicitTolerance*(tolerances: seq[Tolerance], metric,
                        side: string): tuple[found: bool, abs, rel: float64,
                                             reason: string] =
  ## First matching annotation for this metric/side wins.
  for t in tolerances:
    if t.side.len > 0 and t.side != "both" and t.side != side: continue
    if metricMatches(t.metric, metric):
      return (true, t.abs, t.rel, t.reason)
  (false, 0.0, 0.0, "")

# ---- comparison ----

proc addDistMetrics(dst: var seq[(string, float64)], prefix: string,
                    d: Distribution) =
  dst.add (prefix & ".count", float(d.count))
  dst.add (prefix & ".mean", d.mean)
  dst.add (prefix & ".stdDev", d.stdDev)
  dst.add (prefix & ".min", float(d.min))
  dst.add (prefix & ".max", float(d.max))
  dst.add (prefix & ".p10", d.p10)
  dst.add (prefix & ".p25", d.p25)
  dst.add (prefix & ".p50", d.p50)
  dst.add (prefix & ".p75", d.p75)
  dst.add (prefix & ".p90", d.p90)
  for i, c in d.buckets:
    let lo = d.bucketBase + int32(i) * d.bucketWidth
    let hi = lo + d.bucketWidth - 1
    let share = if d.count > 0: float(c) / float(d.count) else: 0.0
    dst.add (prefix & ".bin." & $lo & "-" & $hi, share)

proc summaryMetrics*(s: StatsSummary): seq[(string, float64)] =
  result.add ("rounds", float(s.rounds))
  result.add ("attacks", float(s.attacks))
  result.add ("hits", float(s.hits))
  result.add ("misses", float(s.misses))
  result.add ("crits", float(s.crits))
  result.add ("kills", float(s.kills))
  result.add ("damageTotal", float(s.damageTotal))
  result.add ("xpTotal", float(s.xpTotal))
  addDistMetrics(result, "damage", s.damage)
  addDistMetrics(result, "roundDamage", s.roundDamage)

proc fmtVal(x: float64): string =
  if abs(x - round(x)) < 1e-9:
    $int64(round(x))
  else:
    var s = formatFloat(x, ffDecimal, 4)
    while s.endsWith("0"): s.setLen(s.len - 1)
    if s.endsWith("."): s.setLen(s.len - 1)
    s

proc compareMetrics*(observed, reference: seq[(string, float64)],
                     tolerances: seq[Tolerance] = @[],
                     side = "newnw"): CompareReport =
  ## Compares metric maps. Every reference metric must exist on the observed
  ## side (missing counts as 0). Extra observed metrics are compared against
  ## reference 0. Without an annotation a metric must match exactly; an
  ## annotation widens the allowed |delta| to max(abs, rel * |reference|)
  ## and records its reason.
  let obsT = observed.toTable
  var refT = initTable[string, float64]()
  var order: seq[string] = @[]
  var seen = initTable[string, bool]()
  for (k, v) in reference:
    refT[k] = v
    if not seen.hasKey(k): seen[k] = true; order.add k
  var extra: seq[string] = @[]
  for (k, _) in observed:
    if not seen.hasKey(k): extra.add k
  extra.sort()
  order.add extra

  var clean = true
  var lines: seq[string] = @[]
  var verdicts: seq[MetricVerdict] = @[]
  for metric in order:
    let obs = obsT.getOrDefault(metric, 0.0)
    let refv = refT.getOrDefault(metric, 0.0)
    let delta = abs(obs - refv)
    let ann = explicitTolerance(tolerances, metric, side)
    let tol = if ann.found: max(ann.abs, ann.rel * abs(refv)) else: 0.0
    let ok = delta <= tol + 1e-9
    if not ok: clean = false
    verdicts.add MetricVerdict(metric: metric, observed: obs, reference: refv,
      tolerance: tol, delta: delta, ok: ok, annotated: ann.found,
      reason: ann.reason)
    var line = (if ok: "OK   " else: "FAIL ") & metric & ": observed=" &
      fmtVal(obs) & " reference=" & fmtVal(refv)
    if delta > 1e-9 or ann.found:
      line.add " delta=" & fmtVal(delta) & " tolerance=" & fmtVal(tol)
    if ann.found: line.add " (annotated: " & ann.reason & ")"
    lines.add line
  CompareReport(clean: clean, verdicts: verdicts,
                report: if lines.len > 0: lines.join("\n") & "\n" else: "")

proc compareSummaries*(observed, reference: StatsSummary,
                       tolerances: seq[Tolerance] = @[],
                       side = "newnw"): CompareReport =
  if observed.damage.bucketWidth != reference.damage.bucketWidth or
     observed.damage.bucketBase != reference.damage.bucketBase:
    raise newException(ValueError, "damage distributions use different buckets")
  if observed.roundDamage.bucketWidth != reference.roundDamage.bucketWidth or
     observed.roundDamage.bucketBase != reference.roundDamage.bucketBase:
    raise newException(ValueError,
      "round-damage distributions use different buckets")
  compareMetrics(summaryMetrics(observed), summaryMetrics(reference),
                 tolerances, side)

proc compareHistograms*(observed, reference: Distribution,
                        tolerances: seq[Tolerance] = @[],
                        side = "newnw", prefix = "hist"): CompareReport =
  ## Compares two distributions (e.g. oracle vs newnw dice histograms) as a
  ## metric map: count, mean, stdDev, min/max, percentiles and bucket shares.
  if observed.bucketWidth != reference.bucketWidth or
     observed.bucketBase != reference.bucketBase:
    raise newException(ValueError, "histograms use different buckets")
  var o: seq[(string, float64)] = @[]
  var r: seq[(string, float64)] = @[]
  addDistMetrics(o, prefix, observed)
  addDistMetrics(r, prefix, reference)
  compareMetrics(o, r, tolerances, side)
