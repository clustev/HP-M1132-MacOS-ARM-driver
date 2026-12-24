"""Validate the original diagnostic bitmap before packaging."""
from pathlib import Path
import sys

bitmap = Path(sys.argv[1]).read_bytes()
signature, dims, bits = bitmap.split(b'\n', 2)
assert signature == b'P4' and dims == b'9921 7015' and len(bits) == 1241 * 7015
def dots(left, top, right, bottom):
    start, stop = int(left * 9921 / 595 / 8), int(right * 9921 / 595 / 8)
    return sum(bin(int.from_bytes(bits[y*1241+start:y*1241+stop], 'big')).count('1')
               for y in range(int(top*7015/842), int(bottom*7015/842)))
title = dots(50, 65, 430, 110)
samples = [dots(120, y-18, 445, y+5) for y in range(372, 485, 28)]
steps = [dots(x+3, 220, x+36, 254) for x in range(58, 510, 44)]
print('Raster content: title, text rows, gray steps', title, samples, steps, flush=True)
assert title > 10000 and min(samples) > 2500
assert len(steps) == 11 and all(a < b for a,b in zip(steps, steps[1:]))
