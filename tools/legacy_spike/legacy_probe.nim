## Live probe of the Nim legacy client transport against a stock NWN:EE
## nwserver (M3.5 WP2): BNK1..BNK4 handshake, BNCS/BNCR/BNVS/BNVR login,
## then a framed requestServerCharacterList (0x70 0x11 0x01).
##
## Usage:
##   nim c -r --path:src tools/legacy_spike/legacy_probe.nim \
##     [host=127.0.0.1] [port=5121] [name=p06player] [password=x] \
##     [cdkey-ini=~/.local/share/Neverwinter Nights/cdkey.ini]

import std/[os, strutils]
import newnw/legacy_client

proc main() =
  var args: seq[string] = @[]
  for a in commandLineParams(): args.add a
  let host = if args.len > 0: args[0] else: "127.0.0.1"
  let port = if args.len > 1: parseInt(args[1]) else: 5121
  let name = if args.len > 2: args[2] else: "p06player"
  let password = if args.len > 3: args[3] else: "x"
  let cdkeyIni = if args.len > 4: args[4]
                 else: getHomeDir() / ".local/share/Neverwinter Nights" /
                       "cdkey.ini"
  try:
    let res = probeStockServer(host, port, name, password, cdkeyIni)
    echo "login ok build=" & $res.login.buildNumber &
         " rev=" & $res.login.revision &
         " postfix=" & $res.login.postfix &
         " challenges=" & $res.login.challenges
    echo "char-list messages received: " & $res.charListMessages.len
    for i, m in res.charListMessages:
      var hex = ""
      for j in 0 ..< min(m.len, 64):
        hex.add toHex(m[j].ord, 2)
      echo "  msg[" & $i & "] len=" & $m.len & " hex=" & hex
    if res.charListMessages.len == 0:
      quit("no framed response received", 1)
  except CatchableError as e:
    quit("legacy probe failed: " & e.msg, 1)

main()
