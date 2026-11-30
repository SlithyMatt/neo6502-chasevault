#!/usr/bin/env python3
"""
Convert the Commander X16 Chase Vault assets into Neo6502 formats.

Inputs (assets/, copied from x16-chasevault):
  palette.txt, tile_buffer.txt, sprite_buffer.txt, tilemap.txt, sprite_attr.txt,
  startscrnbg.data, ChaseVaultTheme.vgm, ChaseVaultWin.vgm, soundfx.asm, ym2151.inc
plus levels.asm (repo root) for each level's map position.

Outputs (build/):
  cvgame.gfx   - game tiles and sprites (Neo6502 graphics file)
  cvwin.gfx    - win screen tiles
  cvtitle.bin  - title screen: 768-byte RGB palette + 320x240 8bpp image
  world.bin    - 120x120 Neo6502 tilemap of all 48 level screens
  gen_tables.inc, gen_audio.inc - generated assembly data

Neo6502 constraints this works around:
  * Tilemaps are one byte per tile, no flip/palette bits, so every
    (tile, flip, palette) combination used becomes its own tile, and lookup
    tables give the game code the original X16 tile number and attributes.
  * The background layer is the low nibble of each pixel (16 colours) and the
    sprite layer is the high nibble (15 colours), so colours are remapped.
"""

import collections
import math
import os
import re
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, 'assets')
BUILD = os.path.join(ROOT, 'build')

MAX_TILES = 240          # tile IDs $F0 and up are transparent/solid in Neo tilemaps
MAX_SPRITES16 = 64       # sprite image IDs are 6 bits
GFX_MEMORY = 0x8000      # Neo6502 graphics object memory

WORLD_W = 120            # 6 screens of 20 tiles
WORLD_H = 120            # 8 screens of 15 tiles
SCREEN_W, SCREEN_H = 20, 15

WALL_POS = (4, 5, 6)     # X16 palette offsets used for maze wall colours
WALL_SLOT_A, WALL_SLOT_B = 2, 3   # Neo background slots holding wall colours
WALL_VAL_A, WALL_VAL_B = 4, 9     # X16 pixel values that change with wall PO
BITMAP_PLAY_PO = 15      # X16 palette offset of the bitmap during play


def die(msg):
    sys.exit('convert_assets: ' + msg)


# --------------------------------------------------------------------------
# X16 source parsing
# --------------------------------------------------------------------------

def data_lines(name):
    out = []
    with open(os.path.join(ASSETS, name)) as f:
        for line in f:
            if line.startswith('#'):
                continue
            line = line.split('#')[0].strip()
            if line:
                out.append(line)
    return out


def load_palette():
    pal = []
    for line in data_lines('palette.txt'):
        for tok in line.split():
            b0, b1 = int(tok[0:2], 16), int(tok[2:4], 16)
            pal.append((b1 & 15, b0 >> 4, b0 & 15))   # 4-bit R,G,B
    if len(pal) != 256:
        die('palette.txt should have 256 entries')
    return pal


def load_pixels(name):
    rows = data_lines(name)
    if len(rows) % 16:
        die(name + ' is not a whole number of 16x16 images')
    return [[[int(c, 16) for c in rows[i * 16 + r][:16]] for r in range(16)]
            for i in range(len(rows) // 16)]


def load_tilemap():
    rows = [l.split() for l in data_lines('tilemap.txt')]
    def ent(tok):
        b0, b1 = int(tok[0:2], 16), int(tok[2:4], 16)
        return (b0 | ((b1 & 3) << 8), (b1 >> 2) & 3, b1 >> 4)   # tile, flip, PO
    world = [[ent(t) for t in r] for r in rows[:WORLD_H]]
    start = [[ent(t) for t in r] for r in rows[WORLD_H:]]
    return world, start


def flip_img(img, flip):
    if flip & 1:
        img = [row[::-1] for row in img]
    if flip & 2:
        img = img[::-1]
    return img


def rgb8(c):
    return tuple(v * 17 for v in c)


def dist2(a, b):
    return sum((x - y) ** 2 for x, y in zip(a, b))


def quantize(weights, limit):
    """Greedily merge the least significant colour pairs until <= limit remain.
    Returns {original colour: kept colour}."""
    keep = dict(weights)
    mapping = {c: c for c in weights}
    while len(keep) > limit:
        best = None
        cols = list(keep)
        for i, a in enumerate(cols):
            for b in cols[i + 1:]:
                small, big = (a, b) if keep[a] < keep[b] else (b, a)
                cost = keep[small] * dist2(a, b)
                if best is None or cost < best[0]:
                    best = (cost, small, big)
        _, small, big = best
        keep[big] += keep.pop(small)
        for c, m in mapping.items():
            if m == small:
                mapping[c] = big
        print('  merged colour %s into %s' % (rgb8(small), rgb8(big)))
    return mapping


def pack_4bpp(img):
    out = bytearray()
    for row in img:
        for x in range(0, 16, 2):
            out.append((row[x] << 4) | row[x + 1])
    return bytes(out)


def gfx_file(tiles, sprites):
    if len(tiles) > MAX_TILES:
        die('too many tiles: %d' % len(tiles))
    if len(sprites) > MAX_SPRITES16:
        die('too many sprite images: %d' % len(sprites))
    header = bytearray(256)
    header[0] = 1
    header[1] = len(tiles)
    header[2] = len(sprites)
    header[3] = 0
    data = bytes(header) + b''.join(tiles) + b''.join(sprites)
    if len(data) > GFX_MEMORY:
        die('graphics data too large: %d bytes' % len(data))
    return data


# --------------------------------------------------------------------------
# Game tile set and world map
# --------------------------------------------------------------------------

# X16 wallstub.asm: (dir, flip, tile-1) -> (new tile, new attr flip bits)
WALLSTUB = [
    0x02,0x04, 0x09,0x00, 0x03,0x00, 0x04,0x00, 0x04,0x08, 0x08,0x04, 0x05,0x0C, 0x03,0x00,
    0x02,0x04, 0x02,0x04, 0x03,0x04, 0x04,0x04, 0x05,0x04, 0x08,0x04, 0x05,0x0C, 0x08,0x04,
    0x02,0x08, 0x09,0x08, 0x03,0x08, 0x04,0x08, 0x04,0x00, 0x08,0x04, 0x05,0x04, 0x03,0x08,
    0x02,0x08, 0x09,0x0C, 0x03,0x0C, 0x04,0x0C, 0x05,0x0C, 0x08,0x04, 0x05,0x04, 0x08,0x0C,
    0x02,0x00, 0x02,0x00, 0x03,0x00, 0x04,0x00, 0x05,0x00, 0x08,0x00, 0x05,0x08, 0x08,0x00,
    0x02,0x00, 0x09,0x04, 0x03,0x04, 0x04,0x04, 0x04,0x08, 0x08,0x00, 0x03,0x04, 0x03,0x04,
    0x02,0x08, 0x02,0x08, 0x03,0x04, 0x04,0x08, 0x05,0x08, 0x08,0x08, 0x05,0x00, 0x08,0x08,
    0x02,0x08, 0x09,0x0C, 0x03,0x0C, 0x04,0x0C, 0x04,0x04, 0x08,0x08, 0x05,0x00, 0x03,0x0C,
    0x01,0x00, 0x02,0x00, 0x04,0x08, 0x09,0x00, 0x05,0x00, 0x07,0x0C, 0x01,0x00, 0x05,0x00,
    0x01,0x04, 0x02,0x04, 0x04,0x0C, 0x09,0x04, 0x05,0x04, 0x07,0x0C, 0x01,0x04, 0x05,0x04,
    0x01,0x08, 0x02,0x08, 0x04,0x08, 0x04,0x08, 0x02,0x08, 0x07,0x08, 0x07,0x08, 0x05,0x00,
    0x01,0x0C, 0x02,0x0C, 0x04,0x0C, 0x04,0x0C, 0x02,0x0C, 0x07,0x0C, 0x07,0x0C, 0x05,0x04,
    0x01,0x00, 0x02,0x00, 0x04,0x00, 0x04,0x00, 0x02,0x00, 0x07,0x00, 0x07,0x00, 0x05,0x08,
    0x01,0x04, 0x02,0x04, 0x04,0x04, 0x04,0x04, 0x02,0x04, 0x07,0x04, 0x07,0x04, 0x05,0x0C,
    0x01,0x08, 0x02,0x08, 0x04,0x00, 0x09,0x08, 0x05,0x08, 0x07,0x00, 0x07,0x00, 0x05,0x08,
    0x01,0x0C, 0x02,0x0C, 0x04,0x04, 0x09,0x0C, 0x05,0x0C, 0x07,0x04, 0x01,0x0C, 0x05,0x0C,
]

CLS_P0, CLS_WALL, CLS_BLACK = 0, 1, 2


def po_class(po):
    if po in WALL_POS:
        return CLS_WALL
    if po == 7:
        return CLS_BLACK
    if po == 0:
        return CLS_P0
    die('unexpected palette offset %d in game map' % po)


def build_game(pal, tiles, world):
    row0 = pal[0:16]

    # Background slots: X16 palette row 0, except slots 2 and 3, which hold the
    # current level's wall colours.  Row 0 pixel values 2/3 are remapped.
    p0_free = [v for v in range(1, 16) if v not in (WALL_SLOT_A, WALL_SLOT_B)]
    p0_remap = list(range(16))
    for v in (WALL_SLOT_A, WALL_SLOT_B):
        p0_remap[v] = min(p0_free, key=lambda s: dist2(row0[s], row0[v]))

    keys = []
    index = {}

    def add(key):
        if key not in index:
            index[key] = len(keys)
            keys.append(key)
        return index[key]

    add((0, 0, CLS_P0))                       # neo tile 0 = blank
    for r in range(WORLD_H):
        for c in range(WORLD_W):
            t, f, p = world[r][c]
            add((t, f, po_class(p)))
    # Tiles written at run time: text, digits, fruit status icons
    for t in list(range(0x21, 0x5B)) + [0x19, 0x1A, 0x1F, 0xD2, 0xD3, 0x20, 0x95, 0x11, 0x10]:
        add((t, 0, CLS_P0))
    # Wall stubs created when locks are opened, in both wall colour classes
    for i in range(0, len(WALLSTUB), 2):
        nt, nattr = WALLSTUB[i], WALLSTUB[i + 1]
        for cls in (CLS_P0, CLS_WALL):
            add((nt, (nattr >> 2) & 3, cls))

    def bake(key):
        t, f, cls = key
        out = []
        for row in flip_img(tiles[t], f):
            orow = []
            for v in row:
                if v == 0 or cls == CLS_BLACK:
                    orow.append(0)
                elif cls == CLS_WALL and v == WALL_VAL_A:
                    orow.append(WALL_SLOT_A)
                elif cls == CLS_WALL and v == WALL_VAL_B:
                    orow.append(WALL_SLOT_B)
                else:
                    orow.append(p0_remap[v])
            out.append(orow)
        return out

    # Two more background slots are needed for the stone bitmap, so merge the
    # two tile colours whose loss is least visible (pixels used x distance).
    usage = collections.Counter()
    for r in range(WORLD_H):
        for c in range(WORLD_W):
            t, f, p = world[r][c]
            usage[(t, f, po_class(p))] += 1
    for key in keys:
        usage[key] += 1
    weights = collections.Counter()
    for key, n in usage.items():
        for row in bake(key):
            for v in row:
                weights[v] += n
    bm_slots = []
    for _ in range(2):
        live = [v for v in range(1, 16)
                if v not in (WALL_SLOT_A, WALL_SLOT_B) and v not in bm_slots]
        best = None
        for v in live:
            for u in live:
                if u != v:
                    cost = weights[v] * dist2(row0[v], row0[u])
                    if best is None or cost < best[0]:
                        best = (cost, v, u)
        _, v, u = best
        print('  background colour %s merged into %s' % (rgb8(row0[v]), rgb8(row0[u])))
        for i in range(16):
            if p0_remap[i] == v:
                p0_remap[i] = u
        weights[u] += weights.pop(v, 0)
        bm_slots.append(v)

    images = [pack_4bpp(bake(key)) for key in keys]

    world_bytes = bytearray([1, WORLD_W, WORLD_H])
    for r in range(WORLD_H):
        for c in range(WORLD_W):
            t, f, p = world[r][c]
            world_bytes.append(index[(t, f, po_class(p))])

    # Lookup tables for the game code
    tile_orig = [t & 0xFF for (t, f, cls) in keys]
    tile_attr = [(f << 2) | (0x00 if cls == CLS_P0 else 0x40 if cls == CLS_WALL else 0x70)
                 for (t, f, cls) in keys]
    neo_tile0 = [index.get((t, 0, CLS_P0), 0) for t in range(256)]
    wall_neo = []
    for cls in (CLS_P0, CLS_WALL):
        for t in range(10):
            for f in range(4):
                wall_neo.append(index.get((t, f, cls), 0))

    # Wall colour palette offset of each screen
    screen_po = {}
    for sy in range(WORLD_H // SCREEN_H):
        for sx in range(WORLD_W // SCREEN_W):
            pos = set()
            for r in range(SCREEN_H):
                for c in range(SCREEN_W):
                    p = world[sy * SCREEN_H + r][sx * SCREEN_W + c][2]
                    if p in WALL_POS:
                        pos.add(p)
            if len(pos) > 1:
                die('screen %d,%d mixes wall palettes %s' % (sx, sy, pos))
            screen_po[(sx, sy)] = pos.pop() if pos else 0

    bg = [rgb8(row0[v]) for v in range(16)]
    wall_rgb = {po: (rgb8(pal[po * 16 + WALL_VAL_A]), rgb8(pal[po * 16 + WALL_VAL_B]))
                for po in (0,) + WALL_POS}
    print('game tiles: %d' % len(keys))
    return dict(images=images, world=bytes(world_bytes), tile_orig=tile_orig,
                tile_attr=tile_attr, neo_tile0=neo_tile0, wall_neo=wall_neo,
                screen_po=screen_po, bg=bg, wall_rgb=wall_rgb, bm_slots=bm_slots)


def build_bitmap(pal):
    """The X16 drew a 4bpp stone texture bitmap behind the maze. It is
    reduced here to black plus two tones, stored as two 1-bit planes for the
    Neo6502 blitter.  Returns (planes, tone colours for each X16 palette
    offset the game fades it through)."""
    bm = open(os.path.join(ASSETS, 'bitmap.data'), 'rb').read()
    tone = []
    for b in bm:
        v = b & 15
        lum = sum(pal[BITMAP_PLAY_PO * 16 + v]) if v else 0
        tone.append(0 if lum <= 3 else 1 if lum <= 6 else 2)
    planes = bytearray()
    for k in (1, 2):
        for i in range(0, len(tone), 8):
            byte = 0
            for j in range(8):
                byte = (byte << 1) | (tone[i + j] == k)
            planes.append(byte)
    tones = []
    for po in range(16):
        for k in (1, 2):
            counts = collections.Counter(pal[po * 16 + (b & 15)] if b & 15 else (0, 0, 0)
                                         for b, t in zip(bm, tone) if t == k)
            tones += list(rgb8(counts.most_common(1)[0][0]))
    return bytes(planes), tones


# --------------------------------------------------------------------------
# Sprites
# --------------------------------------------------------------------------

ENEMY_POS = (0, 1, 2, 3)   # palette offsets of the four enemies
ENEMY_BODY_VAL = 6         # pixel value of the main enemy body colour


def build_sprites(pal, sprites):
    nframes = len(sprites)
    # Which (frame, PO) combinations need their own image: any frame using a
    # pixel value whose colour differs between the enemy palette offsets.
    variants = {}
    for f in range(nframes):
        vals = {v for row in sprites[f] for v in row if v}
        differs = any(len({pal[po * 16 + v] for po in ENEMY_POS}) > 1 for v in vals)
        variants[f] = ENEMY_POS if differs and f in range(14, 22) else (0,)

    weights = collections.Counter()
    for f, pos in variants.items():
        for po in pos:
            for row in sprites[f]:
                for v in row:
                    if v:
                        weights[pal[po * 16 + v]] += 1
    # Keep each enemy's body colour distinct: they identify the enemies
    for po in ENEMY_POS:
        weights[pal[po * 16 + ENEMY_BODY_VAL]] *= 50
    print('sprite colours before merge: %d' % len(weights))
    mapping = quantize(weights, 15)
    slots = sorted(set(mapping.values()), key=lambda c: -weights[c])
    slot_of = {c: slots.index(mapping[c]) + 1 for c in mapping}

    images = []
    img_id = {}
    for f in range(nframes):
        for po in variants[f]:
            img = [[slot_of[pal[po * 16 + v]] if v else 0 for v in row] for row in sprites[f]]
            img_id[(f, po)] = len(images)
            images.append(pack_4bpp(img))
    table = []
    for po in range(4):
        for f in range(64):
            if f < nframes:
                table.append(img_id.get((f, po), img_id[(f, 0)]))
            else:
                table.append(img_id[(nframes - 1, 0)])
    print('sprite images: %d' % len(images))
    return dict(images=images, table=table, colours=[rgb8(c) for c in slots])


def build_sprite_attr():
    out = []
    for line in data_lines('sprite_attr.txt'):
        b = [int(x, 16) for x in line.split()]
        vaddr = (b[0] | ((b[1] & 0x0F) << 8)) << 5
        frame = (vaddr - 0x8000) // 128 if vaddr >= 0x8000 else 0xFF
        out.append([frame, 0] + b[2:8])
    return out


# --------------------------------------------------------------------------
# Title and win screens
# --------------------------------------------------------------------------

def build_title(pal, tiles, start):
    bm = open(os.path.join(ASSETS, 'startscrnbg.data'), 'rb').read()
    colours = {(0, 0, 0): 0}
    pixels = bytearray()
    for y in range(240):
        for x in range(320):
            t, f, p = start[y // 16][x // 16]
            img = tiles[t]
            tx, ty = x % 16, y % 16
            if f & 1:
                tx = 15 - tx
            if f & 2:
                ty = 15 - ty
            v = img[ty][tx]
            if v:
                c = pal[p * 16 + v]
            else:
                bv = bm[y * 320 + x] & 15
                c = pal[0x80 + bv] if bv else (0, 0, 0)
            if c not in colours:
                colours[c] = len(colours)
            pixels.append(colours[c])
    if len(colours) > 256:
        die('title has too many colours')
    palette = bytearray(768)
    for c, i in colours.items():
        palette[i * 3:i * 3 + 3] = bytes(rgb8(c))
    print('title colours: %d' % len(colours))
    return bytes(palette) + bytes(pixels)


def build_win(pal, tiles, start):
    cols = range(20, 64)
    keys = []
    index = {}
    weights = collections.Counter()
    for r in range(SCREEN_H):
        for c in cols:
            key = start[r][c]
            if key not in index:
                index[key] = len(keys)
                keys.append(key)
            t, f, p = key
            for row in tiles[t]:
                for v in row:
                    if v:
                        weights[pal[p * 16 + v]] += 1
    print('win colours before merge: %d' % len(weights))
    mapping = quantize(weights, 15)
    slots = sorted(set(mapping.values()), key=lambda c: -weights[c])
    slot_of = {c: slots.index(mapping[c]) + 1 for c in mapping}
    images = []
    for (t, f, p) in keys:
        img = [[slot_of[pal[p * 16 + v]] if v else 0 for v in row] for row in flip_img(tiles[t], f)]
        images.append(pack_4bpp(img))
    wmap = bytearray([1, len(cols), SCREEN_H])
    for r in range(SCREEN_H):
        for c in cols:
            wmap.append(index[start[r][c]])
    palette = [(0, 0, 0)] + [rgb8(c) for c in slots]
    palette += [(0, 0, 0)] * (16 - len(palette))
    print('win tiles: %d' % len(keys))
    return images, bytes(wmap), palette


# --------------------------------------------------------------------------
# Fireball vector normalisation (replaces NORMX.BIN/NORMY.BIN)
# --------------------------------------------------------------------------

def build_norm_bounds():
    """Recreate normtables.c, then reduce each 128x128 table to 4 boundaries
    per column.  The X16 code indexes the tables as [rawy-1][rawx-1]."""
    t01 = 0.5 * (math.acos(0) - math.atan(4.0)) + math.atan(4.0)
    t12 = 0.5 * (math.atan(4.0) - math.atan(1.5)) + math.atan(1.5)
    t23 = 0.5 * (math.atan(1.5) - math.atan(1.0)) + math.atan(1.0)
    t34 = 0.5 * (math.atan(2.0 / 3.0) - math.atan(0.25)) + math.atan(0.25)
    u01 = math.atan(0.25) / 2.0
    u12 = 0.5 * (math.atan(2.0 / 3.0) - math.atan(0.25)) + math.atan(0.25)
    u23 = 0.5 * (math.atan(1.0) - math.atan(2.0 / 3.0)) + math.atan(2.0 / 3.0)
    u34 = 0.5 * (math.atan(4.0) - math.atan(1.5)) + math.atan(1.5)

    def nx(theta):
        return 0 if theta > t01 else 1 if theta > t12 else 2 if theta > t23 else 3 if theta > t34 else 4

    def ny(theta):
        return 0 if theta < u01 else 1 if theta < u12 else 2 if theta < u23 else 3 if theta < u34 else 4

    # table[row][col] in normtables.c is row = x-1, col = y-1, theta = atan(x/y).
    # The 6502 reads row = rawy-1, col = rawx-1.
    def lookup(fn, rawx, rawy):
        return fn(math.atan(rawy / rawx))

    bx = [[0] * 128 for _ in range(4)]   # NX = count of k with rawy <= bx[k]
    by = [[0] * 128 for _ in range(4)]   # NY = count of k with rawy >= by[k]
    for rawx in range(1, 129):
        colx = [lookup(nx, rawx, rawy) for rawy in range(1, 129)]
        coly = [lookup(ny, rawx, rawy) for rawy in range(1, 129)]
        for k in range(4):
            bx[k][rawx - 1] = max([0] + [ry for ry in range(1, 129) if colx[ry - 1] > k])
            by[k][rawx - 1] = min([255] + [ry for ry in range(1, 129) if coly[ry - 1] > k])
        for ry in range(1, 129):
            if sum(ry <= bx[k][rawx - 1] for k in range(4)) != colx[ry - 1] or \
               sum(ry >= by[k][rawx - 1] for k in range(4)) != coly[ry - 1]:
                die('normalisation table is not monotonic')
    return bx, by


# --------------------------------------------------------------------------
# Audio
# --------------------------------------------------------------------------

KC_SEMI = {0: 1, 1: 2, 2: 3, 4: 4, 5: 5, 6: 6, 8: 7, 9: 8, 10: 9, 12: 10, 13: 11, 14: 12}
FRAME_SAMPLES = 735      # 44100 Hz / 60 Hz
MUSIC_VOLUME = 45
SFX_VOLUME = 70
SFX_CHANNEL = 3


LOWEST_NOTE_HZ = 65.0    # C2: lower notes are lost on a square wave beeper


def kc_freq(kc, kf=0):
    octv, code = (kc >> 4) & 7, kc & 15
    midi = 12 * (octv + 1) + KC_SEMI.get(code, 0) + kf / 64.0
    hz = 440.0 * 2 ** ((midi - 69) / 12.0)
    while hz < LOWEST_NOTE_HZ:
        hz *= 2
    return hz


def parse_vgm(name):
    d = open(os.path.join(ASSETS, name), 'rb').read()
    if d[:4] != b'Vgm ':
        die(name + ' is not a VGM file')
    p = 0x34 + struct.unpack_from('<I', d, 0x34)[0]
    t = 0
    kc, kf, on = [0] * 8, [0] * 8, [None] * 8
    notes = []
    while p < len(d):
        c = d[p]
        if c == 0x54:
            r, v = d[p + 1], d[p + 2]
            p += 3
            if 0x28 <= r <= 0x2F:
                kc[r - 0x28] = v
            elif 0x30 <= r <= 0x37:
                kf[r - 0x30] = v >> 2
            elif r == 0x08:
                ch = v & 7
                if on[ch] is not None:
                    notes.append((on[ch][0], t, ch, on[ch][1]))
                    on[ch] = None
                if (v >> 3) & 15 and kc[ch]:
                    on[ch] = (t, kc_freq(kc[ch], kf[ch]))
        elif c == 0x61:
            t += struct.unpack_from('<H', d, p + 1)[0]
            p += 3
        elif c == 0x62:
            t += 735
            p += 1
        elif c == 0x63:
            t += 882
            p += 1
        elif 0x70 <= c <= 0x7F:
            t += (c & 15) + 1
            p += 1
        elif c == 0x66:
            break
        elif c == 0x67:
            p += 7 + struct.unpack_from('<I', d, p + 3)[0]
        elif c == 0xC0:
            p += 4
        else:
            die('unexpected VGM command $%02X in %s' % (c, name))
    for ch in range(8):
        if on[ch] is not None:
            notes.append((on[ch][0], t, ch, on[ch][1]))
    frames = lambda s: int(round(s / FRAME_SAMPLES))
    return [(frames(a), frames(b), ch, f) for a, b, ch, f in notes if frames(b) > frames(a)], frames(t)


def allocate_voices(notes, channel_order):
    """Map YM2151 notes onto 4 Neo6502 channels.  channel_order lists YM
    channels by priority; the first four get fixed Neo channels if possible."""
    busy = [0] * 4
    out = []
    fixed = {ym: i for i, ym in enumerate(channel_order[:4])}
    for start, end, ch, freq in sorted(notes, key=lambda n: (n[0], channel_order.index(n[2]))):
        neo = fixed.get(ch)
        if neo is None or busy[neo] > start:
            free = [i for i in range(4) if busy[i] <= start]
            if not free:
                continue                     # drop the note: all voices busy
            neo = free[0]
        busy[neo] = end
        out.append((start, end, neo, freq))
    return out


def music_events(notes, total):
    """Event stream: delta frames, channel, freq lo/hi, duration cs lo/hi.
    Channel $FE is a no-op used for long gaps; $FF ends the stream."""
    out = bytearray()
    events = sorted(notes)
    now = 0
    for i, (start, end, ch, freq) in enumerate(events):
        nxt = [s for s, e, c, f in events[i + 1:] if c == ch and s >= start]
        stop = min([end] + nxt)
        cs = max(2, (stop - start) * 100 // 60 - 2)
        delta = start - now
        while delta > 250:
            out += bytes([250, 0xFE, 0, 0, 0, 0])
            delta -= 250
        out += bytes([delta, ch]) + struct.pack('<HH', int(round(freq)), cs)
        now = start
    delta = total - now
    while delta > 250:
        out += bytes([250, 0xFE, 0, 0, 0, 0])
        delta -= 250
    out += bytes([delta, 0xFF])
    return bytes(out)


def parse_constants(text, consts):
    for m in re.finditer(r'^\s*([A-Za-z_]\w*)\s*=\s*([^;\n]+)', text, re.M):
        try:
            consts[m.group(1)] = eval_expr(m.group(2), consts)
        except (KeyError, SyntaxError, ValueError):
            pass


def eval_expr(expr, consts):
    expr = expr.strip()
    expr = re.sub(r'\$([0-9A-Fa-f]+)', lambda m: str(int(m.group(1), 16)), expr)
    expr = re.sub(r'[A-Za-z_]\w*', lambda m: str(consts[m.group(0)]), expr)
    if not re.fullmatch(r'[0-9\s|+\-*()<>&]+', expr):
        raise ValueError(expr)
    return eval(expr)


def parse_sfx():
    consts = {}
    parse_constants(open(os.path.join(ASSETS, 'ym2151.inc')).read(), consts)
    src = open(os.path.join(ASSETS, 'x16_soundfx.asm')).read()
    parse_constants(src, consts)
    consts['OPM_DELAY_REG'], consts['OPM_DONE_REG'] = 2, 4
    sfx = {}
    name = None
    for line in src.splitlines():
        line = line.split(';')[0].strip()
        m = re.match(r'^(sfx_\w+):$', line)
        if m:
            name = m.group(1)
            sfx[name] = []
            continue
        if name and line.startswith('.byte'):
            vals = [eval_expr(v, consts) for v in line[5:].split(',')]
            sfx[name].extend(vals)
        elif line and not line.startswith('.byte'):
            name = None
    return {k: v for k, v in sfx.items() if len(v) >= 2 and v[-2] == 4}


def ym_noise_freq(nfrq):
    hz = 3579545.0 / (64.0 * (32 - (nfrq & 31))) / 2.0
    return min(hz, 8000.0)


def sfx_notes(data):
    """Simulate an X16 sound effect frame by frame and reduce it to one voice."""
    kc, kf, on, started = [0] * 8, [0] * 8, [False] * 8, [0] * 8
    noise, nfrq = False, 0
    timeline = []
    frame = 0
    i = 0

    def sounding():
        best = None
        for ch in range(8):
            if on[ch] and not (ch == 7 and noise) and kc[ch]:
                cand = (started[ch], kc_freq(kc[ch], kf[ch]), ch)
                if best is None or cand[:2] > best[:2]:
                    best = cand
        if best:
            return (int(round(best[1])), 0)
        if noise and nfrq:
            return (int(round(ym_noise_freq(nfrq))), 1)
        return (0, 0)

    while i < len(data):
        reg, val = data[i], data[i + 1]
        i += 2
        if reg == 2:            # delay
            for _ in range(val):
                timeline.append(sounding())
            frame += val
        elif reg == 4:          # done
            break
        elif reg == 0x08:
            ch = val & 7
            keyon = (val >> 3) & 15
            if ch == 7 and keyon == 8:      # YM_NOISE_ON (C2 slot of channel 8)
                noise = True
            elif ch == 7 and not keyon:
                noise = False
                on[7] = False
            else:
                on[ch] = bool(keyon)
                if keyon:
                    started[ch] = frame
        elif 0x28 <= reg <= 0x2F:
            kc[reg - 0x28] = val
        elif 0x30 <= reg <= 0x37:
            kf[reg - 0x30] = val >> 2
        elif reg == 0x0F:
            nfrq = val & 31
    # Collapse into (freq, type, frames) segments, trimming trailing silence
    segs = []
    for s in timeline:
        if segs and tuple(segs[-1][0:2]) == s:
            segs[-1][2] += 1
        else:
            segs.append([s[0], s[1], 1])
    while segs and segs[-1][0] == 0:
        segs.pop()
    while len(segs) > 30:                   # Neo sound queues hold 32 notes
        merged = []
        for j in range(0, len(segs), 2):
            pair = segs[j:j + 2]
            frames = sum(p[2] for p in pair)
            merged.append([pair[0][0], pair[0][1], frames])
        segs = merged
    return segs, sum(s[2] for s in segs)


SFX_ORDER = ['sfx_death', 'sfx_bomb', 'sfx_ghost', 'sfx_bars', 'sfx_unlock',
             'sfx_key', 'sfx_pwr_pellet', 'sfx_pellet']   # highest priority first


def build_audio():
    out = []
    theme, theme_len = parse_vgm('ChaseVaultTheme.vgm')
    # YM channel 1 is given the Neo channel shared with sound effects
    theme = allocate_voices(theme, [0, 2, 3, 1])
    out.append('music_theme:')
    out += asm_bytes(music_events(theme, theme_len))
    win, win_len = parse_vgm('ChaseVaultWin.vgm')
    win = allocate_voices(win, [5, 6, 0, 7, 1, 2, 3, 4])
    out.append('music_win:')
    out += asm_bytes(music_events(win, win_len))

    sfx = parse_sfx()
    out.append('MUSIC_VOLUME = %d' % MUSIC_VOLUME)
    out.append('SFX_VOLUME = %d' % SFX_VOLUME)
    out.append('SFX_CHANNEL = %d' % SFX_CHANNEL)
    lens, ptr_lo, ptr_hi = [], [], []
    for n, name in enumerate(SFX_ORDER):
        segs, frames = sfx_notes(sfx[name])
        const = name.upper().replace('SFX_', 'SFX_ID_')
        out.append('%s = %d' % (const, n))
        out.append('%s_notes:  ; %d frames' % (name, frames))
        data = bytearray([len(segs)])
        acc_frames = 0
        acc_cs = 0
        for freq, typ, fr in segs:
            acc_frames += fr
            cs = acc_frames * 100 // 60 - acc_cs
            acc_cs += cs
            data += struct.pack('<HHB', freq, max(cs, 1), typ)
        out += asm_bytes(data)
        lens.append(frames)
        ptr_lo.append('<%s_notes' % name)
        ptr_hi.append('>%s_notes' % name)
    out.append('sfx_frames: .byte ' + ','.join(str(min(f, 255)) for f in lens))
    out.append('sfx_ptr_lo: .byte ' + ','.join(ptr_lo))
    out.append('sfx_ptr_hi: .byte ' + ','.join(ptr_hi))
    return out


# --------------------------------------------------------------------------
# Level positions
# --------------------------------------------------------------------------

def level_screens():
    src = open(os.path.join(ROOT, 'levels.asm')).read()
    screens = {}
    for m in re.finditer(r'^level(\d+):\s*\n((?:\s*\.(?:byte|word)[^\n]*\n)+)', src, re.M):
        vals = []
        for line in m.group(2).splitlines():
            line = line.split(';')[0].strip()
            vals += [v.strip() for v in line.split(None, 1)[1].split(',')]
        hscroll, vscroll = int(vals[6]), int(vals[7])
        screens[int(m.group(1))] = (hscroll // 320, vscroll // 240)
    if sorted(screens) != list(range(1, 49)):
        die('could not find all 48 levels in levels.asm')
    return screens


# --------------------------------------------------------------------------
# Output
# --------------------------------------------------------------------------

def asm_bytes(data, per_line=16):
    data = list(data)
    return ['   .byte ' + ','.join('$%02X' % b for b in data[i:i + per_line])
            for i in range(0, len(data), per_line)]


def asm_table(label, data):
    return [label + ':'] + asm_bytes(data)


def main():
    os.makedirs(BUILD, exist_ok=True)
    pal = load_palette()
    tiles = load_pixels('tile_buffer.txt')
    sprites = load_pixels('sprite_buffer.txt')
    world, start = load_tilemap()

    game = build_game(pal, tiles, world)
    spr = build_sprites(pal, sprites)
    with open(os.path.join(BUILD, 'cvgame.gfx'), 'wb') as f:
        f.write(gfx_file(game['images'], spr['images']))
    with open(os.path.join(BUILD, 'world.bin'), 'wb') as f:
        f.write(game['world'])
    with open(os.path.join(BUILD, 'cvtitle.bin'), 'wb') as f:
        f.write(build_title(pal, tiles, start))
    win_images, win_map, win_pal = build_win(pal, tiles, start)
    with open(os.path.join(BUILD, 'cvwin.gfx'), 'wb') as f:
        f.write(gfx_file(win_images, []))

    planes, tones = build_bitmap(pal)
    with open(os.path.join(BUILD, 'bitmap.bin'), 'wb') as f:
        f.write(planes)
    for k, slot in enumerate(game['bm_slots']):
        game['bg'][slot] = tuple(tones[BITMAP_PLAY_PO * 6 + k * 3:BITMAP_PLAY_PO * 6 + k * 3 + 3])

    screens = level_screens()
    level_wall_po = [0] + [game['screen_po'][screens[n]] for n in range(1, 49)]

    # Full 256-entry game palette: index = sprite colour << 4 | background colour
    game_pal = []
    for s in range(16):
        for b in range(16):
            game_pal.append(spr['colours'][s - 1] if s else game['bg'][b])
    win_full = []
    for s in range(16):
        win_full += win_pal

    bx, by = build_norm_bounds()

    lines = ['; Generated by tools/convert_assets.py - do not edit', '']
    lines.append('NUM_GAME_TILES = %d' % len(game['images']))
    lines.append('WALL_SLOT_A = %d' % WALL_SLOT_A)
    lines.append('WALL_SLOT_B = %d' % WALL_SLOT_B)
    lines.append('BM_SLOT_1 = %d' % game['bm_slots'][0])
    lines.append('BM_SLOT_2 = %d' % game['bm_slots'][1])
    lines += asm_table('bitmap_tones', tones)
    lines += asm_table('tile_orig', game['tile_orig'])
    lines += asm_table('tile_attr', game['tile_attr'])
    lines += asm_table('neo_tile0', game['neo_tile0'])
    lines += asm_table('wall_neo', game['wall_neo'])
    lines += asm_table('spr_img', spr['table'])
    lines += asm_table('level_wall_po', level_wall_po)
    wall_bytes = []
    for po in range(7):
        a, b = game['wall_rgb'].get(po, game['wall_rgb'][0])
        wall_bytes += list(a) + list(b)
    lines += asm_table('wall_rgb', wall_bytes)
    lines += asm_table('game_palette', [v for c in game_pal for v in c])
    lines += asm_table('win_palette', [v for c in win_full for v in c])
    lines += asm_table('win_map', win_map)
    lines += asm_table('sprite_attr_init', [b for s in build_sprite_attr() for b in s])
    for k in range(4):
        lines += asm_table('norm_bx%d' % k, bx[k])
        lines += asm_table('norm_by%d' % k, by[k])
    with open(os.path.join(BUILD, 'gen_tables.inc'), 'w') as f:
        f.write('\n'.join(lines) + '\n')

    with open(os.path.join(BUILD, 'gen_audio.inc'), 'w') as f:
        f.write('; Generated by tools/convert_assets.py - do not edit\n\n')
        f.write('\n'.join(build_audio()) + '\n')
    print('assets written to', BUILD)


if __name__ == '__main__':
    main()
