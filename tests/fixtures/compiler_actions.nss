// newnw regression fixture. Compiled with the official compiler:
//   nwn script comp -o tests/fixtures/compiler_actions.ncs tests/fixtures/compiler_actions.nss
// Pins the real encoding of action sites (DelayCommand / AssignCommand /
// ActionDoCommand) and of locals read from inside delayed actions.
// The expected event order is asserted in tests/world_tests.nim.
void DoStuff(object oPC);
void Inner(object o);

void main()
{
    object oPC = GetFirstPC();
    int n = 5;
    DelayCommand(2.0, DoStuff(oPC));
    DelayCommand(1.0, PrintInteger(n));
    n = 6;
    Inner(oPC);
    AssignCommand(oPC, ActionDoCommand(PrintString("assigned")));
    AssignCommand(oPC, DoStuff(OBJECT_SELF));
    AssignCommand(oPC, ActionDoCommand(DelayCommand(0.25, PrintString("chained"))));
}

void Inner(object o)
{
    int k = 9;
    DelayCommand(3.0, DoStuff(o));
    DelayCommand(3.0, PrintInteger(k));
    k = 10;
}

void DoStuff(object oPC) { PrintString("stuff:" + GetName(oPC, 0)); }
