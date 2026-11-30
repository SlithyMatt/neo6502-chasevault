.ifndef WINSCREEN_INC
WINSCREEN_INC = 1

.include "neo.inc"
.include "globals.asm"
.include "levels.asm"
.include "fruit.asm"
.include "music.asm"

; The win screen was columns 20-63 of the X16 start screen tile map, scrolled
; from 320 to 704. Here it is its own map (win_map), with its own tiles.
WS_MAX_SCROLL = 704-320

__ws_scroll:  .word 0
__ws_reqd:    .byte 0
__ws_delay:   .byte 120

winscreen_tick:
   lda winscreen_req
   bne @start
   jmp @return
@start:
   lda __ws_reqd
   bne @check_scroll
   inc __ws_reqd
   lda #PLAYER_idx
   jsr sprite_disable
   jsr bomb_clear
   jsr fruit_clear
   ; Switch to the win screen tiles, palette and map
   stz sprites_enabled
   jsr reset_sprite_layer
   ldx #<win_gfx_fn
   ldy #>win_gfx_fn
   jsr load_gfx
   lda #<win_palette
   sta ZP_PTR_1
   lda #>win_palette
   sta ZP_PTR_1+1
   jsr load_palette
   lda #<win_map
   sta render_map
   lda #>win_map
   sta render_map+1
   lda __ws_scroll               ; initial scroll position on screen
   sta scroll_x
   lda __ws_scroll+1
   sta scroll_x+1
   stz scroll_y
   stz scroll_y+1
   lda #1
   sta map_dirty
   lda #7                        ; blackout background
   sta BITMAP_PO
   jmp @return
@check_scroll:
   dec __ws_delay
   bne @return
   lda #5
   sta __ws_delay
   clc
   lda __ws_scroll
   adc #1
   sta __ws_scroll
   lda __ws_scroll+1
   adc #0
   sta __ws_scroll+1
   lda __ws_scroll
   cmp #<WS_MAX_SCROLL
   bne @scroll
   lda __ws_scroll+1
   cmp #>WS_MAX_SCROLL
   bne @scroll
   stz winscreen_req
   jsr stop_music_loop
   jmp @return
@scroll:
   lda __ws_scroll
   sta scroll_x
   lda __ws_scroll+1
   sta scroll_x+1
   lda #1
   sta map_dirty
@return:
   rts

.endif
