#include "m1132_options.h"
#include <string.h>

typedef struct { const char *name, *arg; } map_t;

static const map_t papers[] = {
  {"iso_a4_210x297mm", "9"}, {"iso_a5_148x210mm", "11"}, {"iso_a6_105x148mm", "70"},
  {"iso_b5_176x250mm", "13"}, {"jis_b5_182x257mm", "13"},
  {"na_letter_8.5x11in", "1"}, {"na_legal_8.5x14in", "5"},
  {"na_executive_7.25x10.5in", "7"}, {"iso_dl_110x220mm", "27"},
  {"iso_c5_162x229mm", "28"}, {"na_number-10_4.125x9.5in", "20"},
  {"na_monarch_3.875x7.5in", "37"}
};
static const map_t sources[] = {
  {"auto", "7"}, {"default", "7"}, {"main", "1"}, {"tray-1", "1"},
  {"manual", "4"}, {"envelope", "5"}
};
static const map_t types[] = {
  {"stationery", "1"}, {"stationery-letterhead", "513"},
  {"labels", "265"}, {"envelope", "267"}, {"transparency", "2"},
  {"cardstock", "261"}, {"stationery-heavyweight", "262"},
  {"stationery-lightweight", "258"}, {"stationery-recycled", "516"}
};

static const char *lookup(const map_t *m, unsigned n, const char *name, const char *fallback) {
  unsigned i;
  if (!name || !*name) return fallback;
  for (i = 0; i < n; i++) if (!strcmp(m[i].name, name)) return m[i].arg;
  return fallback;
}
const char *m1132_paper_arg(const char *name) { return lookup(papers, sizeof(papers)/sizeof(papers[0]), name, "9"); }
const char *m1132_source_arg(const char *name) { return lookup(sources, sizeof(sources)/sizeof(sources[0]), name, "7"); }
const char *m1132_type_arg(const char *name) { return lookup(types, sizeof(types)/sizeof(types[0]), name, "1"); }
int m1132_density_from_darkness(int configured, int job_darkness) {
  int darkness = configured + job_darkness;
  if (darkness < 0) darkness = 0;
  else if (darkness > 100) darkness = 100;

  if (darkness < 20) return 1;
  if (darkness < 40) return 2;
  if (darkness < 60) return 3;
  if (darkness < 80) return 4;
  return 5;
}
