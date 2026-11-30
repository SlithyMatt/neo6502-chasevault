; Chase Vault for the Neo6502
; Ported from the Commander X16 version: https://github.com/SlithyMatt/x16-chasevault

.include "neo.inc"

.segment "CODE"
   jmp start

.include "globals.asm"
.include "filenames.asm"
.include "game.asm"

load_error_msg:
.byte "Chase Vault: could not load ", 0
load_error_hint:
.byte $0D, "Copy cvgame.gfx, cvwin.gfx and cvtitle.bin", $0D
.byte "to the same folder as chasevault.neo", $0D, 0

start:
   N6_CLEAR_SCREEN
   N6_HIDE_CURSOR

   ; tiles and sprites into graphics memory
   ldx #<gfx_fn
   ldy #>gfx_fn
   jsr load_gfx
   beq @title
   lda #<gfx_fn
   ldx #>gfx_fn
   jmp load_error
@title:
   ; title screen straight to video memory
   jsr show_title
   beq mainloop
   lda #<title_fn
   ldx #>title_fn
   jmp load_error

mainloop:            ; X16: game_tick was called from the VSYNC interrupt
   jsr wait_frame
   jsr game_tick
   jsr render
   bra mainloop

load_error:          ; A/X: length-prefixed name of file that failed to load
   sta ZP_PTR_1
   stx ZP_PTR_1+1
   API_CALL API_GROUP_GRAPHICS, API_FN_RESET_PALETTE
   N6_PUTS load_error_msg
   lda (ZP_PTR_1)
   tax
   ldy #1
@name:
   lda (ZP_PTR_1),y
   phy
   phx
   N6_PUTC_A
   plx
   ply
   iny
   dex
   bne @name
   N6_PUTS load_error_hint
@wait:               ; wait for a key, then go back to BASIC
   N6_GETC
   lda API_PARAMETERS+0
   beq @wait
   jmp KernelStart

; ---------- Generated data (tools/convert_assets.py) ----------
.include "build/gen_tables.inc"
.include "build/gen_audio.inc"

; ---------- Uninitialized buffers ----------
.segment "BSS"
io_buffer: .res TITLE_CHUNK
