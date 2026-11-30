.ifndef GAME_INC
GAME_INC = 1

.include "neo.inc"
.include "neo.asm"
.include "player.asm"
.include "timer.asm"
.include "joystick.asm"
.include "superimpose.asm"
.include "debug.asm"
.include "levels.asm"
.include "fruit.asm"
.include "skull.asm"
.include "fireball.asm"
.include "bomb.asm"
.include "winscreen.asm"
.include "music.asm"
.include "soundfx.asm"

init_game:
   jsr regenerate
   jsr init_music
   rts

game_tick:        ; called after every VSYNC detected (60 Hz)
   inc frame_num
   lda frame_num
   cmp #60
   bne @tick
   lda #0
   sta frame_num
@tick:
   jsr timer_tick
   jsr joystick_tick
   jsr sfx_tick
   jsr check_input
   lda start_prompt
   ora paused
   ora continue_prompt
   bne @return
@play:
   jsr player_tick
   jsr enemy_tick
   jsr fruit_tick
   jsr level_tick
   jsr skull_tick
   jsr fireball_tick
   jsr bomb_tick
   jsr winscreen_tick
   jsr music_tick
@return:
   rts

check_input:
.if NUKE_ENABLED
   lda joystick1_a
   beq @check_start
   jsr enemy_clear
   jsr skull_clear
.endif
@check_start:
   lda joystick1_start
   and new_start
   bne @check_start_action
   lda joystick1_start
   bne @start_still_pressed
   lda #1
   sta new_start
@start_still_pressed:
   jmp check_input_return
@check_start_action:
   stz new_start
   lda start_prompt
   bne @start_game
   jmp @check_pause
@start_game:
   ; clear the title screen and switch to the game palette and level map
   jsr reset_sprite_layer
   lda #<game_palette
   sta ZP_PTR_1
   lda #>game_palette
   sta ZP_PTR_1+1
   jsr load_palette
   lda #$FF
   sta __last_bitmap_po    ; bitmap colours were just reloaded
   lda level
   jsr set_wall_palette
   lda #<world_map
   sta render_map
   lda #>world_map
   sta render_map+1
   lda #1
   sta map_dirty
   ; setup game parameters and initialize states
   jsr init_game
   lda #15
   sta BITMAP_PO
   ; enable sprites
   lda #1
   sta sprites_enabled
   jsr level_backup
   stz start_prompt
   bra check_input_return
@check_pause:
   lda paused
   beq @check_continue
   SUPERIMPOSE_RESTORE
   stz paused
   jsr start_music
   bra check_input_return
@check_continue:
   lda continue_prompt
   beq @pause
   jsr continue
   stz continue_prompt
   bra check_input_return
@pause:
   lda player
   bit #$02
   beq check_input_return
   lda #1
   sta paused
   SUPERIMPOSE "PAUSED", 7, 9
   jsr stop_music
check_input_return:
   rts

.endif
