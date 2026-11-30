.ifndef SUPERIMPOSE_INC
SUPERIMPOSE_INC = 1

.include "neo.inc"
.include "tilelib.asm"

ASCII_SPACE = $20

; Text is written with the character tiles, whose X16 tile indices are the
; ASCII codes of upper case letters, digits and punctuation.
.macro SUPERIMPOSE str_arg, x_arg, y_arg
   .scope
         jmp end_string
      string_begin: .asciiz str_arg
      end_string:
         lda #<string_begin
         sta ZP_PTR_1
         lda #>string_begin
         sta ZP_PTR_1+1
         lda #<__superimpose_string
         sta ZP_PTR_2
         lda #>__superimpose_string
         sta ZP_PTR_2+1
         ldx #(end_string-string_begin-1)
         ldy #0
      loop:
         lda (ZP_PTR_1),y
         sta (ZP_PTR_2),y
         iny
         dex
         bne loop
         ldx #x_arg
         ldy #y_arg
         jsr xy2maddr
         lda #(end_string-string_begin-1)
         jsr __superimpose
   .endscope
.endmacro

.macro SUPERIMPOSE_RESTORE
   jsr __superimpose_restore
.endmacro

__superimpose_clipboard:
.byte 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0

__superimpose_string:
.byte 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0

__superimpose_length:
.byte 0

__superimpose_address:
.word 0

__superimpose_x: .byte 0   ; screen tile position
__superimpose_y: .byte 0

__superimpose: ; A: string length (max = 20)
               ; MAP_PTR: tile map address
               ; __superimpose_string: string to superimpose
   sta __superimpose_length
   lda MAP_PTR
   sta __superimpose_address
   lda MAP_PTR+1
   sta __superimpose_address+1
   lda __xy2m_x
   sta __superimpose_x
   lda __xy2m_y
   sta __superimpose_y
   ldy #0
@loop:                  ; store tiles to clipboard, then write characters
   lda (MAP_PTR),y
   sta __superimpose_clipboard,y
   lda __superimpose_string,y
   cmp #ASCII_SPACE
   bne @store_char
   lda #0               ; replace spaces with blank tiles
@store_char:
   phy
   jsr put_tile
   ply
   iny
   cpy __superimpose_length
   bne @loop
   rts

__superimpose_restore:  ; restore tiles under the last superimposed string
   lda __superimpose_address
   sta MAP_PTR
   lda __superimpose_address+1
   sta MAP_PTR+1
   ldy #0
@loop:
   cpy __superimpose_length
   beq @end
   lda __superimpose_clipboard,y
   cmp (MAP_PTR),y
   beq @next
   sta (MAP_PTR),y
   phy
   tya
   clc
   adc __superimpose_x
   tax
   ldy __superimpose_y
   jsr mark_cell
   ply
@next:
   iny
   bra @loop
@end:
   rts

.endif
