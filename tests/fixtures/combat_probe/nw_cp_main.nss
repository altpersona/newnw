// Oracle combat probe fixture (M2.9 dual-run): starts paired duels.
// Each pair is attacked both ways so both creatures take a turn every
// round from the same starting point. Pair "nwcp_ka/nwcp_kd" is the
// kill pair (low-HP target) that exercises OnDeath XP award.
// Creatures live in nw_cp.git: 8 pairs of 5000-HP duelists
// (nwcp_a0..a7 / nwcp_d0..d7) plus the kill pair.

void StartFight(string aTag, string dTag)
{
    object a = GetObjectByTag(aTag);
    object d = GetObjectByTag(dTag);
    if (GetIsObjectValid(a) && GetIsObjectValid(d))
    {
        SetLocalInt(a, "nwcp_hp", GetCurrentHitPoints(a));
        SetLocalInt(d, "nwcp_hp", GetCurrentHitPoints(d));
        AssignCommand(a, ActionAttack(d));
        AssignCommand(d, ActionAttack(a));
    }
}

void main()
{
    int i;
    string a;
    string d;
    for (i = 0; i < 8; i++)
    {
        a = "nwcp_a" + IntToString(i);
        d = "nwcp_d" + IntToString(i);
        StartFight(a, d);
    }
    StartFight("nwcp_ka", "nwcp_kd");
    WriteTimestampedLogEntry("NWNCOMBAT start");
}
