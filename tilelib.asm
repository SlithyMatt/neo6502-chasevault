.ifndef TILELIB_INC
TILELIB_INC = 1

.include "neo.inc"

; The X16 version kept the 128x128 level map in VRAM, two bytes per tile
; (tile index, then palette offset and flip bits), and found entries with
; xy2vaddr. The Neo6502 tile map is one byte per tile, so the world map is
; held in RAM with each tile/flip/palette combination converted to its own
; Neo6502 tile. tile_orig and tile_attr (generated) translate back to the
; X16 tile index and attribute byte, so the game logic is unchanged.

WORLD_W = 120
WORLD_H = 120

world_map: .incbin "build/world.bin"   ; 3-byte header, then 120x120 tiles

map_row_lo:
.repeat WORLD_H, i
   .byte <(world_map + 3 + i*WORLD_W)
.endrep
map_row_hi:
.repeat WORLD_H, i
   .byte >(world_map + 3 + i*WORLD_W)
.endrep

scroll_x: .word 0 ; pixel position of the screen in the map (VERA_L1_hscroll)
scroll_y: .word 0 ; (VERA_L1_vscroll)

__scroll_tile:    ; A/X: scroll position (low/high)
                  ; Output: A = scroll position / 16
   lsr
   lsr
   lsr
   lsr
   sta __xy2m_tmp
   txa
   asl
   asl
   asl
   asl
   ora __xy2m_tmp
   rts

__xy2m_tmp: .byte 0
__xy2m_x:   .byte 0   ; screen tile position of the last xy2maddr
__xy2m_y:   .byte 0

xy2maddr:   ; Input:
            ;  X: tile display x position
            ;  Y: tile display y position
            ; Output:
            ;  MAP_PTR: address of map entry
            ;  X/Y: address of map entry
   stx __xy2m_x
   sty __xy2m_y
   phy
   lda scroll_y
   ldx scroll_y+1
   jsr __scroll_tile
   sta __xy2m_tmp
   pla
   clc
   adc __xy2m_tmp
   tay
   lda map_row_lo,y
   sta MAP_PTR
   lda map_row_hi,y
   sta MAP_PTR+1
   lda scroll_x
   ldx scroll_x+1
   jsr __scroll_tile
   clc
   adc __xy2m_x
   adc MAP_PTR
   sta MAP_PTR
   bcc @done
   inc MAP_PTR+1
@done:
   ldx MAP_PTR
   ldy MAP_PTR+1
   rts


pix2tilexy: ; Input:
            ; A: bit 4: layer; bits 3,2: x (9:8), bits 1,0: y (9:8)
            ; X: display x (7:0)
            ; Y: display y (7:0)
            ; Output:
            ; A: bits 7-4: TILEW/2, bits 3-0: TILEH/2
            ; X: tile x
            ; Y: tile y
            ; Level screens are always aligned to the 16x16 tile grid
   bra @start
@params: .byte 0
@tile:   .byte 0
@start:
   sta @params
   txa
   lsr
   lsr
   lsr
   lsr
   sta @tile
   lda @params
   and #$0C
   asl
   asl
   ora @tile
   tax
   tya
   lsr
   lsr
   lsr
   lsr
   sta @tile
   lda @params
   and #$03
   asl
   asl
   asl
   asl
   ora @tile
   tay
   lda #$88
   rts


get_tile:   ; Input:
            ; A: layer
            ; X: tile display x position
            ; Y: tile display y position
            ; Output:
            ; A: layer
            ; X: tile entry 0 (X16 tile index)
            ; Y: tile entry 1 (X16 palette offset and flip bits)
   pha
   jsr xy2maddr
   lda (MAP_PTR)
   tay
   ldx tile_orig,y
   lda tile_attr,y
   tay
   pla
   rts


put_tile:   ; Input:
            ; A: X16 tile index (palette offset 0, no flip)
            ; Y: offset from MAP_PTR (along the row set by xy2maddr)
            ; Output: X clobbered
   tax
   lda neo_tile0,x
   cmp (MAP_PTR),y
   beq @done         ; unchanged, nothing to redraw
   sta (MAP_PTR),y
   phy
   tya
   clc
   adc __xy2m_x
   tax
   ldy __xy2m_y
   jsr mark_cell
   ply
@done:
   rts


put_tile_xy:   ; Input:
               ; A: X16 tile index (palette offset 0, no flip)
               ; X: tile display x position
               ; Y: tile display y position
   pha
   jsr xy2maddr
   pla
   ldy #0
   jmp put_tile

.endif
