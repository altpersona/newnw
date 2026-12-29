// ScriptAttacked handler: fires on the creature being attacked
// (one line per attack attempt, hit or miss).

void main()
{
    object self = OBJECT_SELF;
    object att = GetLastAttacker(self);
    WriteTimestampedLogEntry("NWNCOMBAT attack " + GetTag(att) + " " + GetTag(self));
}
