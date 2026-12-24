"""Make the bundled PAPPL report the last write through the usual return value."""
from pathlib import Path
import sys

path = Path(sys.argv[1])
source = path.read_text()
a = source.index('  if ((device->bufused + bytes) > sizeof(device->buffer))', source.index('\npapplDeviceWrite('))
b = source.index('  return (pappl_write(device, buffer, bytes));', a)
if source[a:b].count('device->bufused') != 5 or 'return ((ssize_t)bytes);' not in source[a:b]:
    raise SystemExit('Unexpected PAPPL write buffer code')
# This private build has a single driver. It already sends 64 KiB blocks and
# loops over short writes. Let it see even a final short block failure.
path.write_text(source[:a] + '  if (!bytes) return (0);\n' + source[b:])
