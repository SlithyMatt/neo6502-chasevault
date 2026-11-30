#!/bin/sh
# Build Chase Vault for the Neo6502
# Requirements: python3 (no extra packages), cc65 with the neo6502 target
set -e
cd "$(dirname "$0")"

python3 tools/convert_assets.py
cl65 -t neo6502 --cpu 65C02 -o build/chasevault.neo -l build/chasevault.list \
   -m build/chasevault.map chasevault.asm
rm -f chasevault.o

echo "Built build/chasevault.neo"
echo "Copy build/chasevault.neo, cvgame.gfx, cvwin.gfx and cvtitle.bin to the same folder."
