// ScriptDamaged handler: logs the applied damage of the hit.
// HP delta and GetTotalDamageDealt are both emitted; the oracle engine
// keeps them equal (negative HP is allowed), and newnw's cumulative total
// is cross-checked by the test.

void main()
{
    object self = OBJECT_SELF;
    object att = GetLastDamager(self);
    int hp = GetCurrentHitPoints(self);
    int old = GetLocalInt(self, "nwcp_hp");
    int dmg = old - hp;
    int total = GetTotalDamageDealt();
    WriteTimestampedLogEntry("NWNCOMBAT hit " + GetTag(att) + " " +
        GetTag(self) + " " + IntToString(dmg) + " " + IntToString(total));
    SetLocalInt(self, "nwcp_hp", hp);
}
