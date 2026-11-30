.ifndef SOUNDFX_INC
SOUNDFX_INC = 1

.include "neo.inc"
.include "globals.asm"
.include "music.asm"

; The X16 version played each effect as a stream of YM2151 register writes on
; its own FM channels. Here the effects are converted to notes
; (sfx_*_notes in build/gen_audio.inc) and queued on one Neo6502 channel,
; which the music gives up while an effect plays. An effect only interrupts
; another of the same or lower priority (lower SFX_ID = higher priority).
;
; Note list format: count, then 5 bytes per note:
;  frequency (Hz, 0 = rest), duration (centiseconds), type (0 = square, 1 = noise)

SFX_NOTE_SIZE = 5

sfx_busy:      .byte 0     ; frames until the current effect ends
sfx_current:   .byte 0     ; SFX_ID of the current effect
__sfx_count:   .byte 0

sfx_tick:
   lda sfx_busy
   beq @return
   dec sfx_busy
@return:
   rts

sfx_play:      ; A: SFX_ID
   ldx sfx_busy
   beq @start
   cmp sfx_current
   beq @start
   bcc @start
   rts               ; lower priority than the effect playing
@start:
   sta sfx_current
   tax
   lda sfx_frames,x
   sta sfx_busy
   lda sfx_ptr_lo,x
   sta SFX_PTR
   lda sfx_ptr_hi,x
   sta SFX_PTR+1
   lda #SFX_CHANNEL
   sta API_PARAMETERS
   API_CALL API_GROUP_SOUND, API_FN_RESET_CHANNEL
   lda (SFX_PTR)
   sta __sfx_count
   ldy #1
@loop:
   lda __sfx_count
   beq @return
   dec __sfx_count
   lda #SFX_CHANNEL
   sta API_PARAMETERS+0
   lda (SFX_PTR),y
   sta API_PARAMETERS+1
   iny
   lda (SFX_PTR),y
   sta API_PARAMETERS+2
   iny
   lda (SFX_PTR),y
   sta API_PARAMETERS+3
   iny
   lda (SFX_PTR),y
   sta API_PARAMETERS+4
   iny
   lda (SFX_PTR),y   ; type
   iny
   phy
   ldx #SFX_VOLUME
   jsr queue_sound
   ply
   bra @loop
@return:
   rts

sfx_play_death:
   lda #SFX_ID_DEATH
   jmp sfx_play

sfx_play_pellet:
   lda #SFX_ID_PELLET
   jmp sfx_play

sfx_play_pwr_pellet:
   lda #SFX_ID_PWR_PELLET
   jmp sfx_play

sfx_play_bomb:
   lda #SFX_ID_BOMB
   jmp sfx_play

sfx_play_key_fruit:
   lda #SFX_ID_KEY
   jmp sfx_play

sfx_play_unlock:
   lda #SFX_ID_UNLOCK
   jmp sfx_play

sfx_play_ghost:
   lda #SFX_ID_GHOST
   jmp sfx_play

sfx_play_bars:
   lda #SFX_ID_BARS
   jmp sfx_play

.endif
