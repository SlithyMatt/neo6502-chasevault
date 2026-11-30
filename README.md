# neo6502-chasevault
Port of Chase Vault to the Neo6502

This is a port of [Chase Vault for the Commander X16](https://github.com/SlithyMatt/x16-chasevault)
to the [Olimex Neo6502](https://www.olimex.com/Products/Retro-Computers/Neo6502/), running the
Neo6502 firmware. The game logic is the X16 code, with the parts that drove the X16 hardware
(VERA, YM2151, KERNAL) rewritten to use the Neo6502 API.

## Building

Requirements: `python3` and [cc65](https://cc65.github.io/) with the `neo6502` target.

```sh
./build.sh
```

This converts the X16 assets in `assets/` and assembles the program. Everything is written to `build/`.

## Running

Copy these four files from `build/` to the same folder:

* **chasevault.neo** - the program
* **cvgame.gfx** - game tiles and sprites
* **cvwin.gfx** - win screen tiles
* **cvtitle.bin** - title screen

On a Neo6502, put them on the USB stick or SD card and `load "chasevault.neo"` from NeoBASIC.
With the emulator, run from this directory: `path/to/neo build/chasevault.neo path:build`

## Controls

* Move: arrow keys or WASD, or a USB gamepad
* Start, pause and continue: ENTER, or the A button (Z or O on the keyboard)

## Differences from the X16 version

* **Graphics**: the Neo6502 tile map has one byte per tile with no flip or palette bits, so each
  tile/flip/palette combination used is converted to its own tile, and lookup tables give the game
  code the original X16 tile numbers. Wall colours that the X16 set with tile palette offsets are
  set by reloading two palette entries for each level.
* **Background**: the X16 showed the maze over a separate bitmap layer. The Neo6502 has one
  background layer, so the stone bitmap is reduced to black plus two tones and composited under the
  maze with the blitter.
* **Colours**: sprites share 15 colours on the Neo6502, so some similar colours are merged.
* **Sprites** are drawn with XOR on the Neo6502, so overlapping sprites can show mixed colours.
  Identical sprites in the same place are hidden so they don't cancel out.
* **Sound**: the YM2151 music and sound effects are converted to notes for the Neo6502's four
  square wave/noise channels. Sound effects take over one music channel while they play.
* **Loading**: the X16 load screen is gone. The level map, palettes, music and lookup tables are
  built into the program.

## Source files

* `chasevault.asm` - main program
* `neo.asm`, `neo.inc` - Neo6502 platform layer: display, palettes, sprites, files
* `tilelib.asm`, `sprite.asm` - tile map and sprite access (RAM copies of what was in VRAM)
* `music.asm`, `soundfx.asm` - Neo6502 sound
* The other `.asm` files are the X16 game code, changed only where they touched the hardware
* `n6*.inc`, `neo6502.asm.inc` - Neo6502 API macros
* `tools/convert_assets.py` - converts the X16 assets in `assets/` to Neo6502 formats
