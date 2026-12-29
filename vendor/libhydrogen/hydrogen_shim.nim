## Nim bindings for the vendored LibHydrogen 471b749 build used by the
## legacy NWN:EE transport. `hydrogen.c` is compiled directly into newnw.

import std/os

{.compile: "hydrogen.c".}
{.passC: "-I" & currentSourcePath().parentDir.}

type
  HydroKxState* {.importc: "hydro_kx_state", header: "hydrogen.h",
                 bycopy.} = object
    raw: array[160, byte]

proc hydro_init*(): cint {.importc, header: "hydrogen.h".}

proc hydro_kx_keygen*(staticKp: pointer)
  {.importc, header: "hydrogen.h".}

proc hydro_kx_xx_1*(state: pointer; packet1: pointer; psk: pointer): cint
  {.importc, header: "hydrogen.h".}

proc hydro_kx_xx_2*(state: pointer; packet2: pointer; packet1: pointer;
                    psk: pointer; staticKp: pointer): cint
  {.importc, header: "hydrogen.h".}

proc hydro_kx_xx_3*(state: pointer; kp: pointer; packet3: pointer;
                    peerStaticPk: pointer; packet2: pointer; psk: pointer;
                    staticKp: pointer): cint
  {.importc, header: "hydrogen.h".}

proc hydro_kx_xx_4*(state: pointer; kp: pointer; peerStaticPk: pointer;
                    packet3: pointer; psk: pointer): cint
  {.importc, header: "hydrogen.h".}

proc hydro_secretbox_encrypt*(c: pointer; m: pointer; mlen: csize_t;
                              msgId: uint64; ctx: cstring; key: pointer): cint
  {.importc, header: "hydrogen.h".}

proc hydro_secretbox_decrypt*(m: pointer; c: pointer; clen: csize_t;
                              msgId: uint64; ctx: cstring; key: pointer): cint
  {.importc, header: "hydrogen.h".}
