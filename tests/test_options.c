#include <assert.h>
#include <string.h>
#include <stdio.h>
#include "m1132_options.h"
int main(void) {
  assert(!strcmp(m1132_paper_arg("iso_a4_210x297mm"), "9"));
  assert(!strcmp(m1132_paper_arg("na_legal_8.5x14in"), "5"));
  assert(!strcmp(m1132_paper_arg("iso_a6_105x148mm"), "70"));
  assert(!strcmp(m1132_paper_arg("na_monarch_3.875x7.5in"), "37"));
  assert(!strcmp(m1132_paper_arg("bogus"), "9"));
  assert(!strcmp(m1132_source_arg("manual"), "4"));
  assert(!strcmp(m1132_source_arg("envelope"), "5"));
  assert(!strcmp(m1132_source_arg("default"), "7"));
  assert(!strcmp(m1132_type_arg("labels"), "265"));
  assert(m1132_density_from_darkness(50, -100) == 1);
  assert(m1132_density_from_darkness(50, 0) == 3);
  assert(m1132_density_from_darkness(50, 100) == 5);
  assert(m1132_density_from_darkness(0, 0) == 1);
  assert(m1132_density_from_darkness(100, 0) == 5);
  assert(m1132_density_from_darkness(90, 30) == 5);
  puts("options: ok");
  return 0;
}
