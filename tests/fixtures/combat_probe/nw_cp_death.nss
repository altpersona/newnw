// ScriptDeath handler: awards XP to the killer and logs before/after XP.

void main()
{
    object self = OBJECT_SELF;
    object killer = GetLastKiller();
    int before = GetXP(killer);
    GiveXPToCreature(killer, 150);
    int after = GetXP(killer);
    WriteTimestampedLogEntry("NWNCOMBAT death " + GetTag(self) + " " +
        GetTag(killer) + " " + IntToString(before) + " " +
        IntToString(after));
}
