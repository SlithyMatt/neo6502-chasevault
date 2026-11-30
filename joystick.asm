.ifndef JOYSTICK_INC
JOYSTICK_INC = 1

.include "neo.inc"

; Neo6502 default controller bits (keyboard arrows/WASD + ZXCV/OPKL, or a
; USB gamepad), active high
JOY_LT = $01
JOY_RT = $02
JOY_UP = $04
JOY_DN = $08
JOY_A  = $10
JOY_B  = $20
JOY_X  = $40
JOY_Y  = $80

; easy registers
joystick1_right: .byte 0
joystick1_left: .byte 0
joystick1_down: .byte 0
joystick1_up: .byte 0
joystick1_start: .byte 0
joystick1_select: .byte 0
joystick1_b: .byte 0
joystick1_a: .byte 0

__joy_bits: .byte 0

.macro JOY_BIT mask, reg
   .local pressed, done
   lda __joy_bits
   and #mask
   bne pressed
   stz reg
   bra done
pressed:
   lda #1
   sta reg
done:
.endmacro

joystick_tick:
   API_CALL API_GROUP_CONTROLLER, API_FN_READ_CONTROLLER
   lda API_PARAMETERS
   sta __joy_bits
   JOY_BIT JOY_RT, joystick1_right
   JOY_BIT JOY_LT, joystick1_left
   JOY_BIT JOY_DN, joystick1_down
   JOY_BIT JOY_UP, joystick1_up
   JOY_BIT JOY_A, joystick1_a
   JOY_BIT JOY_B, joystick1_b
   JOY_BIT JOY_Y, joystick1_select
   ; START: ENTER key, or the A button (Z or O on the keyboard)
   JOY_BIT JOY_A, joystick1_start
   lda #KEY_ENTER
   sta API_PARAMETERS
   API_CALL API_GROUP_SYSTEM, API_FN_KEY_STATUS
   lda API_PARAMETERS
   beq @return
   lda #1
   sta joystick1_start
@return:
   rts

.endif
