.ifndef NEOASM_INC
NEOASM_INC = 1

; Neo6502 platform layer for Chase Vault.
;
; The X16 version drove the VERA directly: tile maps and sprite attributes
; lived in VRAM and were displayed by the hardware. Here the game keeps the
; same data in RAM (see tilelib.asm and sprite.asm), and render copies it to
; the screen through the Neo6502 API once per frame.

.include "neo.inc"
.include "globals.asm"
.include "filenames.asm"

; ---------- Frame sync ----------

__last_frame: .byte 0

wait_frame:       ; wait for the next vertical blank (60 Hz), like WAI on the X16
   API_CALL API_GROUP_GRAPHICS, API_FN_FRAME_COUNT
   lda API_PARAMETERS
   cmp __last_frame
   beq wait_frame
   sta __last_frame
   rts

; ---------- Palette ----------

__pal_index: .byte 0

load_palette:     ; ZP_PTR_1: 256 RGB triplets
   stz __pal_index
@loop:
   lda __pal_index
   sta API_PARAMETERS+0
   ldy #0
   lda (ZP_PTR_1),y
   sta API_PARAMETERS+1
   iny
   lda (ZP_PTR_1),y
   sta API_PARAMETERS+2
   iny
   lda (ZP_PTR_1),y
   sta API_PARAMETERS+3
   API_CALL API_GROUP_GRAPHICS, API_FN_SET_PALETTE
   clc
   lda ZP_PTR_1
   adc #3
   sta ZP_PTR_1
   bcc @next
   inc ZP_PTR_1+1
@next:
   inc __pal_index
   bne @loop
   rts

set_wall_palette: ; A: level number
                  ; Wall colours change from level to level. The X16 used tile
                  ; palette offsets for this; here two background palette
                  ; entries are reloaded instead.
   tax
   lda level_wall_po,x
   sta __pal_index
   asl
   adc __pal_index
   asl               ; A = palette offset * 6
   tax
   lda #WALL_SLOT_A
   jsr @set
   lda #WALL_SLOT_B
@set:
   sta API_PARAMETERS+0
   lda wall_rgb,x
   sta API_PARAMETERS+1
   lda wall_rgb+1,x
   sta API_PARAMETERS+2
   lda wall_rgb+2,x
   sta API_PARAMETERS+3
   phx
   API_CALL API_GROUP_GRAPHICS, API_FN_SET_PALETTE
   plx
   inx
   inx
   inx
   rts

; ---------- Files ----------

load_gfx:         ; X/Y: address of length-prefixed graphics file name
                  ; Output: A = error code (0 = OK)
   stx API_PARAMETERS+0
   sty API_PARAMETERS+1
   lda #$FF          ; $FFFF = load into graphics memory
   sta API_PARAMETERS+2
   sta API_PARAMETERS+3
   API_CALL API_GROUP_FILEIO, API_FN_LOAD_FILENAME
   lda API_ERROR
   rts

__file_read:      ; X/Y: destination address, A: size high byte (low byte 0)
   stz API_PARAMETERS+3
   sta API_PARAMETERS+4
   lda #FILE_CHANNEL
   sta API_PARAMETERS+0
   stx API_PARAMETERS+1
   sty API_PARAMETERS+2
   API_CALL API_GROUP_FILEIO, API_FN_FILE_READ
   lda API_ERROR
   rts

TITLE_CHUNK = $0800
TITLE_PIXELS = SCREEN_WIDTH * SCREEN_HEIGHT

show_title:       ; Stream the title screen file straight to video memory:
                  ; 768-byte palette followed by an 8bpp 320x240 image
                  ; Output: A = error code (0 = OK)
   bra @start
@video: .byte 0,0,0  ; video memory offset of next chunk
@start:
   lda #FILE_CHANNEL
   sta API_PARAMETERS+0
   lda #<title_fn
   sta API_PARAMETERS+1
   lda #>title_fn
   sta API_PARAMETERS+2
   stz API_PARAMETERS+3 ; read only
   API_CALL API_GROUP_FILEIO, API_FN_FILE_OPEN
   lda API_ERROR
   beq @palette
   rts
@palette:
   ldx #<io_buffer
   ldy #>io_buffer
   lda #3            ; 3 x 256 bytes
   jsr __file_read
   bne @close
   lda #<io_buffer
   sta ZP_PTR_1
   lda #>io_buffer
   sta ZP_PTR_1+1
   jsr load_palette
   stz @video
   stz @video+1
   stz @video+2
@chunk:
   ldx #<io_buffer
   ldy #>io_buffer
   lda #>TITLE_CHUNK
   jsr __file_read
   bne @close
   lda API_PARAMETERS+3 ; size = bytes actually read
   sta API_PARAMETERS+6
   lda API_PARAMETERS+4
   sta API_PARAMETERS+7
   lda #BLIT_PAGE_CPU   ; copy from CPU RAM...
   sta API_PARAMETERS+0
   lda #<io_buffer
   sta API_PARAMETERS+1
   lda #>io_buffer
   sta API_PARAMETERS+2
   lda @video+2         ; ...to video RAM
   ora #BLIT_PAGE_VIDEO
   sta API_PARAMETERS+3
   lda @video
   sta API_PARAMETERS+4
   lda @video+1
   sta API_PARAMETERS+5
   API_CALL API_GROUP_BLITTER, API_FN_BLIT_SIMPLE
   clc
   lda @video+1
   adc #>TITLE_CHUNK
   sta @video+1
   lda @video+2
   adc #0
   sta @video+2
   cmp #^TITLE_PIXELS
   bcc @chunk
   lda @video+1
   cmp #>TITLE_PIXELS
   bcc @chunk
   lda #0
@close:
   pha
   lda #FILE_CHANNEL
   sta API_PARAMETERS+0
   API_CALL API_GROUP_FILEIO, API_FN_FILE_CLOSE
   pla
   rts

; ---------- Display ----------
; The X16 showed the maze tile layer over a stone texture bitmap layer. The
; Neo6502 has one background layer, so the two are combined with the blitter:
; the bitmap (two 1-bit planes: black plus two tones) is drawn first, then
; each tile with colour 0 transparent. Only changed cells are redrawn. While
; the screen scrolls between levels (when the X16 faded the bitmap out) and
; on the win screen, the firmware tile map renderer is used instead.

render_map:    .word world_map   ; tile map shown on screen
map_dirty:     .byte 0           ; non-zero when the whole screen must be redrawn
sprites_enabled: .byte 0         ; game display active (VERA_dc_video bit 6)

CELL_QUEUE_SIZE = 48
cell_count:    .byte 0           ; screen cells changed since last render
cell_queue_x:  .res CELL_QUEUE_SIZE
cell_queue_y:  .res CELL_QUEUE_SIZE

BLIT_ACT_COPY  = 0
BLIT_ACT_MASK  = 1
BLIT_ACT_SOLID = 2
BLIT_FMT_PAIR  = 1
BLIT_FMT_BITS  = 2
BLIT_FMT_LOW   = 4
BLIT_PAGE_GFX  = $90
BLIT_NEVER     = 2               ; "transparent" value no 1-bit pixel matches
GFX_TILE_DATA  = 256             ; tiles start after the graphics file header
BITMAP_STRIDE  = SCREEN_WIDTH/8
BITMAP_PLANE_SIZE = BITMAP_STRIDE*SCREEN_HEIGHT

bitmap_planes: .incbin "build/bitmap.bin"

__blit_src:                      ; blitter source area
@address:      .word 0
@page:         .byte 0
               .byte 0           ; padding
@stride:       .word 0
@format:       .byte 0
@transparent:  .byte 0
@solid:        .byte 0
@height:       .byte 0
@width:        .word 0

__blit_x:      .word 0
__blit_y:      .word 0

__cell_x:      .byte 0
__cell_y:      .byte 0
__cell_offset: .word 0           ; offset of cell in a bitmap plane

__cell_row_lo:
.repeat 15, i
   .byte <(i*16*BITMAP_STRIDE)
.endrep
__cell_row_hi:
.repeat 15, i
   .byte >(i*16*BITMAP_STRIDE)
.endrep

mark_cell:        ; X: screen tile x, Y: screen tile y
                  ; Queue a cell to be redrawn
   cpx #20
   bcs @return
   cpy #15
   bcs @return
   lda cell_count
   cmp #CELL_QUEUE_SIZE
   bcs @overflow
   phx
   tax
   pla
   sta cell_queue_x,x
   tya
   sta cell_queue_y,x
   inc cell_count
@return:
   rts
@overflow:
   lda #1
   sta map_dirty
   rts

render:           ; Called once per frame after game_tick
   jsr __update_bitmap_tones
   lda map_dirty
   beq @cells
   stz map_dirty
   stz cell_count    ; whole screen is being redrawn
   jsr __can_composite
   beq @tilemap
   jsr __composite_screen
   bra @sprites
@tilemap:
   jsr __draw_tilemap
   bra @sprites
@cells:
   lda cell_count
   beq @sprites
   jsr __can_composite
   beq @tilemap
   jsr __composite_cells
@sprites:
   lda sprites_enabled
   beq @return
   jsr sprite_flush
@return:
   rts

__can_composite:  ; Output: A = 1 (Z clear) if the bitmap is shown
   lda __level_changing
   bne @no
   lda render_map
   cmp #<world_map
   bne @no
   lda render_map+1
   cmp #>world_map
   bne @no
   lda #1
   rts
@no:
   lda #0
   rts

__last_bitmap_po: .byte $FF

__update_bitmap_tones:  ; Follow the X16 bitmap fades (BITMAP_PO) by
                        ; reloading the two bitmap palette entries
   lda sprites_enabled
   beq @return
   lda BITMAP_PO
   cmp __last_bitmap_po
   beq @return
   sta __last_bitmap_po
   asl
   adc BITMAP_PO
   asl               ; A = palette offset * 6
   tax
   lda #BM_SLOT_1
   jsr @set
   lda #BM_SLOT_2
@set:
   sta API_PARAMETERS+0
   lda bitmap_tones,x
   sta API_PARAMETERS+1
   lda bitmap_tones+1,x
   sta API_PARAMETERS+2
   lda bitmap_tones+2,x
   sta API_PARAMETERS+3
   phx
   API_CALL API_GROUP_GRAPHICS, API_FN_SET_PALETTE
   plx
   inx
   inx
   inx
@return:
   rts

__draw_tilemap:   ; Draw the whole screen with the firmware tile map renderer
   lda render_map
   sta API_PARAMETERS+0
   lda render_map+1
   sta API_PARAMETERS+1
   lda scroll_x
   sta API_PARAMETERS+2
   lda scroll_x+1
   sta API_PARAMETERS+3
   lda scroll_y
   sta API_PARAMETERS+4
   lda scroll_y+1
   sta API_PARAMETERS+5
   API_CALL API_GROUP_GRAPHICS, API_FN_SET_TILEMAP
   stz API_PARAMETERS+0    ; window (0,0) to (320,240)
   stz API_PARAMETERS+1
   stz API_PARAMETERS+2
   stz API_PARAMETERS+3
   lda #<SCREEN_WIDTH
   sta API_PARAMETERS+4
   lda #>SCREEN_WIDTH
   sta API_PARAMETERS+5
   lda #<SCREEN_HEIGHT
   sta API_PARAMETERS+6
   lda #>SCREEN_HEIGHT
   sta API_PARAMETERS+7
   API_CALL API_GROUP_GRAPHICS, API_FN_DRAW_TILEMAP
   stz cell_count
   rts

__blit:           ; A: blit action; __blit_src, __blit_x, __blit_y set up
                  ; Draw into the low nibble (background layer) of the screen
   sta API_PARAMETERS+0
   lda #<__blit_src
   sta API_PARAMETERS+1
   lda #>__blit_src
   sta API_PARAMETERS+2
   lda __blit_x
   sta API_PARAMETERS+3
   lda __blit_x+1
   sta API_PARAMETERS+4
   lda __blit_y
   sta API_PARAMETERS+5
   lda __blit_y+1
   sta API_PARAMETERS+6
   lda #BLIT_FMT_LOW
   sta API_PARAMETERS+7
   API_CALL API_GROUP_BLITTER, API_FN_BLIT_IMAGE
   rts

__bitmap_blits:   ; Draw the bitmap planes into the area set up in
                  ; __blit_src (address = offset in plane), __blit_x/y
   lda #BLIT_FMT_BITS
   sta __blit_src+6
   stz __blit_src+2        ; page 0 = CPU RAM
   lda #<BITMAP_STRIDE
   sta __blit_src+4
   lda #>BITMAP_STRIDE
   sta __blit_src+5
   clc                     ; plane 1 address
   lda __blit_src
   adc #<bitmap_planes
   sta __blit_src
   lda __blit_src+1
   adc #>bitmap_planes
   sta __blit_src+1
   lda #BLIT_NEVER         ; clear to black
   sta __blit_src+7
   stz __blit_src+8
   lda #BLIT_ACT_SOLID
   jsr __blit
   stz __blit_src+7        ; plane 1: first tone
   lda #BM_SLOT_1
   sta __blit_src+8
   lda #BLIT_ACT_SOLID
   jsr __blit
   clc                     ; plane 2: second tone
   lda __blit_src
   adc #<BITMAP_PLANE_SIZE
   sta __blit_src
   lda __blit_src+1
   adc #>BITMAP_PLANE_SIZE
   sta __blit_src+1
   lda #BM_SLOT_2
   sta __blit_src+8
   lda #BLIT_ACT_SOLID
   jmp __blit

__tile_blit:      ; A: Neo6502 tile number; __blit_x/y: screen position
                  ; Draw a tile with colour 0 transparent
   beq @return       ; tile 0 is blank
   pha
   lsr
   clc
   adc #>GFX_TILE_DATA
   sta __blit_src+1  ; address = 256 + tile * 128
   pla
   and #$01
   lsr
   ror
   sta __blit_src
   lda #BLIT_PAGE_GFX
   sta __blit_src+2
   lda #8
   sta __blit_src+4
   stz __blit_src+5
   lda #BLIT_FMT_PAIR
   sta __blit_src+6
   stz __blit_src+7        ; transparent colour 0
   lda #16
   sta __blit_src+9
   sta __blit_src+10
   stz __blit_src+11
   lda #BLIT_ACT_MASK
   jmp __blit
@return:
   rts

__composite_screen:  ; Redraw the whole screen: bitmap then tiles
   stz __blit_src
   stz __blit_src+1
   stz __blit_x
   stz __blit_x+1
   stz __blit_y
   stz __blit_y+1
   lda #SCREEN_HEIGHT
   sta __blit_src+9
   lda #<SCREEN_WIDTH
   sta __blit_src+10
   lda #>SCREEN_WIDTH
   sta __blit_src+11
   jsr __bitmap_blits
   stz __cell_y
@row:
   ldx #0
   ldy __cell_y
   jsr xy2maddr
   stz __cell_x
   stz __blit_x
   stz __blit_x+1
   lda __cell_y
   asl
   asl
   asl
   asl
   sta __blit_y
@cell:
   ldy __cell_x
   lda (MAP_PTR),y
   jsr __tile_blit
   clc
   lda __blit_x
   adc #16
   sta __blit_x
   bcc @next_cell
   inc __blit_x+1
@next_cell:
   inc __cell_x
   lda __cell_x
   cmp #20
   bne @cell
   inc __cell_y
   lda __cell_y
   cmp #15
   bne @row
   rts

__composite_cells:   ; Redraw the queued cells
   ldx #0
@loop:
   cpx cell_count
   beq @done
   phx
   lda cell_queue_x,x
   sta __cell_x
   lda cell_queue_y,x
   sta __cell_y
   jsr __composite_cell
   plx
   inx
   bra @loop
@done:
   stz cell_count
   rts

__composite_cell:    ; __cell_x, __cell_y: screen tile to redraw
   lda __cell_x      ; screen position
   asl
   asl
   asl
   asl
   sta __blit_x
   lda #0
   rol
   sta __blit_x+1
   lda __cell_y
   asl
   asl
   asl
   asl
   sta __blit_y
   stz __blit_y+1
   ldx __cell_y      ; offset in bitmap plane = row * 640 + x * 2
   lda __cell_x
   asl
   clc
   adc __cell_row_lo,x
   sta __blit_src
   lda __cell_row_hi,x
   adc #0
   sta __blit_src+1
   lda #16
   sta __blit_src+9
   sta __blit_src+10
   stz __blit_src+11
   jsr __bitmap_blits
   ldx __cell_x
   ldy __cell_y
   jsr xy2maddr
   lda (MAP_PTR)
   jmp __tile_blit

reset_sprite_layer:  ; Clear all sprites from the screen
   API_CALL API_GROUP_SPRITES, API_FN_SPRITE_RESET
   ldx #0
   lda #$FF
@loop:
   sta sprshadow,x   ; force every sprite to be sent again
   inx
   cpx #(SPRITE_COUNT*8)
   bne @loop
   rts

SPRITE_COUNT   = 16
SPRITE_ANCHOR_TOP_LEFT = 7
SPRITE_HIDDEN_Y = 256   ; below the screen

sprshadow: .res SPRITE_COUNT*8, $FF   ; attributes last sent to the firmware
sprsend:   .res SPRITE_COUNT*8        ; attributes to send this frame

sprite_flush:     ; Send changed sprite attributes to the firmware
   ldx #0
@copy_all:
   lda sprattr,x
   sta sprsend,x
   inx
   cpx #(SPRITE_COUNT*8)
   bne @copy_all
   jsr __sprite_hide_duplicates
   ldx #8            ; start at sprite 1 (sprite 0 was the X16 mouse cursor)
@loop:
   ldy #8
@compare:
   lda sprsend,x
   cmp sprshadow,x
   bne @changed
   inx
   dey
   bne @compare
   bra @next
@changed:
   txa               ; back up to start of this sprite's entry
   and #$F8
   tax
   ldy #8
@copy:
   lda sprsend,x
   sta sprshadow,x
   inx
   dey
   bne @copy
   txa
   sec
   sbc #8
   tax
   jsr __sprite_send
   txa
   clc
   adc #8
   tax
@next:
   cpx #(SPRITE_COUNT*8)
   bcc @loop
   rts

__sprite_hide_duplicates:  ; The Neo6502 draws sprites with XOR, so two
                           ; identical sprites in the same place cancel out
                           ; and disappear (e.g. fireballs launched together).
                           ; Hide all but the first, as the X16 would show it.
   bra @start
@i: .byte 0
@start:
   ldx #16           ; sprite 2
@outer:
   stx @i
   lda sprsend+6,x
   and #$0C
   beq @next_outer   ; already disabled
   ldy #8            ; compare with sprites 1 to i-1
@inner:
   lda sprsend+6,y
   and #$0C
   beq @next_inner
.repeat 8, k
   .if k <> 1        ; byte 1 is unused
   lda sprsend+k,x
   cmp sprsend+k,y
   bne @next_inner
   .endif
.endrep
   lda sprsend+6,x   ; duplicate: disable this one
   and #$F3
   sta sprsend+6,x
   bra @next_outer
@next_inner:
   tya
   clc
   adc #8
   tay
   cpy @i
   bne @inner
@next_outer:
   txa
   clc
   adc #8
   tax
   cpx #(SPRITE_COUNT*8)
   bne @outer
   rts

__sprite_send:    ; X: offset of sprite entry in sprsend (preserved)
   txa
   lsr
   lsr
   lsr
   sta API_PARAMETERS+0    ; sprite number
   lda sprsend+2,x         ; X position
   sta API_PARAMETERS+1
   lda sprsend+3,x
   sta API_PARAMETERS+2
   lda sprsend+4,x         ; Y position
   sta API_PARAMETERS+3
   lda sprsend+5,x
   sta API_PARAMETERS+4
   lda sprsend+6,x         ; flips
   and #$03
   sta API_PARAMETERS+6
   lda #SPRITE_ANCHOR_TOP_LEFT
   sta API_PARAMETERS+7
   lda sprsend+7,x         ; image for frame and palette offset
   and #$03
   lsr
   ror
   ror                     ; A = palette offset * 64
   ora sprsend,x
   tay
   lda spr_img,y
   sta API_PARAMETERS+5
   lda sprsend,x
   cmp #$FF
   beq @hide               ; no frame
   lda sprsend+6,x
   and #$0C
   bne @send               ; z-depth 0 = disabled
@hide:                     ; Hide by moving below the screen. Sprite Hide
   lda #<SPRITE_HIDDEN_Y   ; would need a position change to show it again.
   sta API_PARAMETERS+3
   lda #>SPRITE_HIDDEN_Y
   sta API_PARAMETERS+4
   lda spr_img+63
   sta API_PARAMETERS+5
@send:
   phx
   API_CALL API_GROUP_SPRITES, API_FN_SPRITE_SET
   plx
   rts

.endif
