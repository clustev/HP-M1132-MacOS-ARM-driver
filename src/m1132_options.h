#ifndef M1132_OPTIONS_H
#define M1132_OPTIONS_H
const char *m1132_paper_arg(const char *media_size_name);
const char *m1132_source_arg(const char *source);
const char *m1132_type_arg(const char *type);
int m1132_density_from_darkness(int configured, int job_darkness);
#endif
