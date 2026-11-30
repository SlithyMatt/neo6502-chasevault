.ifndef MUSIC_INC
MUSIC_INC = 1

.include "neo.inc"
.include "globals.asm"

; The X16 version streamed YM2151 register writes from banked RAM. The
; Neo6502 has four square wave/noise channels, so the songs are converted
; (tools/convert_assets.py) to note events, 6 bytes each:
;  0: frames to wait before this event
;  1: channel ($FE = no note, $FF = end of song)
;  2-3: frequency (Hz)
;  4-5: duration (centiseconds)
; Channel SFX_CHANNEL is shared with sound effects, which take priority.

MUSIC_EVENT_SIZE = 6
MUSIC_NO_NOTE    = $FE
MUSIC_END        = $FF

__music_delay: .byte 0

__music_playing: .byte 1

__music_looping: .byte 1

music_bank: .byte GAME_MUSIC_BANK

__music_tracks_lo: .byte <music_theme, <music_win
__music_tracks_hi: .byte >music_theme, >music_win

init_music:
   ldx music_bank
   lda __music_tracks_lo,x
   sta MUSIC_PTR
   lda __music_tracks_hi,x
   sta MUSIC_PTR+1
   lda (MUSIC_PTR)
   sta __music_delay
   rts

stop_music:
   stz __music_playing
   ldx #0
@loop:
   cpx #SFX_CHANNEL
   bne @reset
   lda sfx_busy
   bne @next         ; leave a sound effect playing
@reset:
   stx API_PARAMETERS
   phx
   API_CALL API_GROUP_SOUND, API_FN_RESET_CHANNEL
   plx
@next:
   inx
   cpx #4
   bne @loop
   jsr init_music
   rts

stop_music_loop:
   stz __music_looping
   rts

enable_music_loop:
   lda #1
   sta __music_looping
   rts

start_music:
   lda #1
   sta __music_playing
   rts

music_tick:
   lda __music_playing
   bne @check_delay
   jmp @return
@check_delay:
   lda __music_delay
   beq @loop
   dec __music_delay
   bne @return
@loop:
   ldy #1
   lda (MUSIC_PTR),y
   cmp #MUSIC_END
   beq @done
   cmp #MUSIC_NO_NOTE
   beq @next
   cmp #SFX_CHANNEL
   bne @play
   ldx sfx_busy
   bne @next         ; channel in use by a sound effect
@play:
   sta API_PARAMETERS+0
   iny
   lda (MUSIC_PTR),y
   sta API_PARAMETERS+1
   iny
   lda (MUSIC_PTR),y
   sta API_PARAMETERS+2
   iny
   lda (MUSIC_PTR),y
   sta API_PARAMETERS+3
   iny
   lda (MUSIC_PTR),y
   sta API_PARAMETERS+4
   lda #SOUND_TYPE_SQUARE
   ldx #MUSIC_VOLUME
   jsr queue_sound
@next:
   clc
   lda MUSIC_PTR
   adc #MUSIC_EVENT_SIZE
   sta MUSIC_PTR
   bcc @get_delay
   inc MUSIC_PTR+1
@get_delay:
   lda (MUSIC_PTR)
   beq @loop         ; next event is at the same time
   sta __music_delay
   bra @return
@done:
   lda __music_looping
   bne @reinit
   jsr stop_music
   bra @return
@reinit:
   jsr init_music
@return:
   rts

queue_sound:   ; Queue a note
               ; API_PARAMETERS+0: channel
               ; API_PARAMETERS+1,2: frequency
               ; API_PARAMETERS+3,4: duration (centiseconds)
               ; A: sound type
               ; X: volume (0-100)
   sta API_PARAMETERS+7
   stx API_PARAMETERS+8
   stz API_PARAMETERS+5    ; no slide
   stz API_PARAMETERS+6
   API_CALL API_GROUP_SOUND, API_FN_SOUND_EXT
   rts

.endif
