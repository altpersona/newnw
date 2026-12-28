// Oracle stats probe (M2.9): emits dice distribution lines through
// WriteTimestampedLogEntry. Compiled with the official NWScript compiler and
// run unchanged by both the nwnxee oracle and newnw's VM.
//
// Output lines (space-separated counts):
//   NWNSTATS d20 <n> <c1> <c2> ... <c20>
//   NWNSTATS dmg <n> <c4> <c5> ... <c9>     (1d6 + 3)

void main()
{
    int i;
    int r;
    int c1 = 0;
    int c2 = 0;
    int c3 = 0;
    int c4 = 0;
    int c5 = 0;
    int c6 = 0;
    int c7 = 0;
    int c8 = 0;
    int c9 = 0;
    int c10 = 0;
    int c11 = 0;
    int c12 = 0;
    int c13 = 0;
    int c14 = 0;
    int c15 = 0;
    int c16 = 0;
    int c17 = 0;
    int c18 = 0;
    int c19 = 0;
    int c20 = 0;
    int g4 = 0;
    int g5 = 0;
    int g6 = 0;
    int g7 = 0;
    int g8 = 0;
    int g9 = 0;
    string s;

    for (i = 0; i < 2000; i++)
    {
        r = d20();
        if (r == 1) c1++;
        else if (r == 2) c2++;
        else if (r == 3) c3++;
        else if (r == 4) c4++;
        else if (r == 5) c5++;
        else if (r == 6) c6++;
        else if (r == 7) c7++;
        else if (r == 8) c8++;
        else if (r == 9) c9++;
        else if (r == 10) c10++;
        else if (r == 11) c11++;
        else if (r == 12) c12++;
        else if (r == 13) c13++;
        else if (r == 14) c14++;
        else if (r == 15) c15++;
        else if (r == 16) c16++;
        else if (r == 17) c17++;
        else if (r == 18) c18++;
        else if (r == 19) c19++;
        else c20++;
    }

    s = "NWNSTATS d20 2000";
    s = s + " " + IntToString(c1) + " " + IntToString(c2) + " " +
      IntToString(c3) + " " + IntToString(c4) + " " + IntToString(c5) +
      " " + IntToString(c6) + " " + IntToString(c7) + " " +
      IntToString(c8) + " " + IntToString(c9) + " " + IntToString(c10) +
      " " + IntToString(c11) + " " + IntToString(c12) + " " +
      IntToString(c13) + " " + IntToString(c14) + " " + IntToString(c15) +
      " " + IntToString(c16) + " " + IntToString(c17) + " " +
      IntToString(c18) + " " + IntToString(c19) + " " + IntToString(c20);
    WriteTimestampedLogEntry(s);

    for (i = 0; i < 2000; i++)
    {
        r = d6() + 3;
        if (r == 4) g4++;
        else if (r == 5) g5++;
        else if (r == 6) g6++;
        else if (r == 7) g7++;
        else if (r == 8) g8++;
        else g9++;
    }
    s = "NWNSTATS dmg 2000 " + IntToString(g4) + " " + IntToString(g5) +
      " " + IntToString(g6) + " " + IntToString(g7) + " " +
      IntToString(g8) + " " + IntToString(g9);
    WriteTimestampedLogEntry(s);
}
