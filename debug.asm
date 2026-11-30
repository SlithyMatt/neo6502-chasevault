.ifndef DEBUG_INC
DEBUG_INC = 1

.macro CORNER_DEBUG
   pha
   phx
   phy
   phy
   phx
   ldx #0
   ldy #0
   jsr debug
   pla
   ldx #0
   ldy #1
   jsr debug
   pla
   ldx #0
   ldy #2
   jsr debug
   ply
   plx
   pla
.endmacro

.macro DEBUG_BYTE addr, xpos, ypos
   pha
   phx
   phy
   lda addr
   .ifnblank xpos
      ldx #xpos
   .else
      ldx #0
   .endif
   .ifnblank ypos
      ldy #ypos
   .else
      ldy #2
   .endif
   jsr debug
   ply
   plx
   pla
.endmacro


.macro DEBUG_WORD word, xpos, ypos
   DEBUG_BYTE word+1, xpos, ypos
   DEBUG_BYTE word, xpos+2, ypos
.endmacro




.include "tilelib.asm"

debug:   ; A: value to display
         ; X: tile x
         ; Y: tile y
   pha
   jsr xy2maddr
   pla
   pha
   lsr
   lsr
   lsr
   lsr
   jsr @digit
   ldy #0
   jsr put_tile
   pla
   and #$0F
   jsr @digit
   ldy #1
   jmp put_tile
@digit:              ; A: nibble -> tile index of hex digit
   cmp #$0A
   bmi @decimal
   clc
   adc #7
@decimal:
   clc
   adc #$30
   rts

.endif
