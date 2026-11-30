.ifndef NEO_INC
NEO_INC = 1

; Neo6502 platform definitions for Chase Vault
; (takes the place of x16.inc in the Commander X16 version)

.include "n6apimacros.inc"

; ---------- Zero page ----------
; Same pointer names as the X16 version; the Neo6502 kernel uses no zero page.
ZP_PTR_1          = $10 ; first four pointers for temporary use only
ZP_PTR_2          = $12
ZP_PTR_3          = $14
ZP_PTR_4          = $16
MUSIC_PTR         = $18
MAP_PTR           = $1A ; tile map entry from xy2maddr
SPR_PTR           = $1C ; sprite attribute entry from __sprattr
SFX_PTR           = $1E

; ---------- API calls not in neo6502.asm.inc ----------
API_FN_SOUND_EXT        = $07 ; Group 8: queue sound with type and volume
API_FN_READ_CONTROLLER_N = $03 ; Group 7: read a specific controller
API_GROUP_BLITTER       = $0C
API_FN_BLIT_SIMPLE      = $02 ; Group 12: copy memory between address spaces
API_FN_BLIT_IMAGE       = $04 ; Group 12: blit an image to the screen with clipping

BLIT_PAGE_CPU     = $00
BLIT_PAGE_VIDEO   = $80

SOUND_TYPE_SQUARE = 0
SOUND_TYPE_NOISE  = 1

; USB HID key codes for API_FN_KEY_STATUS
KEY_ENTER         = $28
KEY_SPACE         = $2C

SCREEN_WIDTH      = 320
SCREEN_HEIGHT     = 240

FILE_CHANNEL      = 1   ; channel 0 is used by the firmware's file loader

; Kernel power-on routine: reloads NeoBASIC and cold starts it
KernelStart       = $FC00

; Length-prefixed string, as the Neo6502 file API expects
.macro PSTRING str
   .byte .strlen(str), str
.endmacro

.endif
