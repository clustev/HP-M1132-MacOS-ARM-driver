"""Normalize standard macOS IPP job requests without advertising a color printer."""
from pathlib import Path
import sys
src = Path(sys.argv[1])
s = src.read_text()
needle = '    pappl_color_mode_t value = _papplColorModeValue(ippGetString(attr, 0, NULL));'
assert s.count(needle) == 1, 'Unexpected PAPPL validation code'
s = s.replace(needle, '''    // This application has one monochrome-only driver. Keep unknown,
    // malformed and multiple values on the original IPP rejection path.
    if (ippGetCount(attr) == 1 && ippGetValueTag(attr) == IPP_TAG_KEYWORD &&
        client->printer->driver_data.color_supported == PAPPL_COLOR_MODE_MONOCHROME)
    {
      const char *mode = ippGetString(attr, 0, NULL);
      if (mode && (!strcmp(mode, "auto") || !strcmp(mode, "auto-monochrome") ||
                   !strcmp(mode, "bi-level") || !strcmp(mode, "process-bi-level") ||
                   !strcmp(mode, "process-monochrome") || !strcmp(mode, "color")))
      {
        papplLogPrinter(client->printer, PAPPL_LOGLEVEL_INFO, "M1132 print-color-mode %s -> monochrome", mode);
        ippSetString(client->request, &attr, 0, "monochrome");
      }
    }
''' + needle)
src.write_text(s)
