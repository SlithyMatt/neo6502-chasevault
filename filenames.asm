.ifndef FILENAMES_INC
FILENAMES_INC = 1

.include "neo.inc"

; Files loaded at run time (length-prefixed, as the Neo6502 API requires).
; The level map, palettes, music and lookup tables are built into the
; program instead of being separate files as on the X16.
gfx_fn:        PSTRING "cvgame.gfx"
win_gfx_fn:    PSTRING "cvwin.gfx"
title_fn:      PSTRING "cvtitle.bin"

.endif
