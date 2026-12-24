#ifndef PAPPL_STUB_H
#define PAPPL_STUB_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

#define CUPS_VERSION_MAJOR 3
#define CUPS_CSPACE_K 3
#define PAPPL_LOGLEVEL_ERROR 3
#define PAPPL_LOGLEVEL_INFO 5
#define PAPPL_LOGLEVEL_DEBUG 7
#define PAPPL_DEVTYPE_CUSTOM_NETWORK 0x80
#define PAPPL_DEVTYPE_USB 0x02
#define PAPPL_PREASON_OFFLINE 0x0800
#define PAPPL_PREASON_DEVICE_STATUS 0xefff
#define PAPPL_PWG_RASTER_TYPE_BLACK_1 0x0004
#define PAPPL_COLOR_MODE_MONOCHROME 0x02
#define IPP_QUALITY_DRAFT 3
#define IPP_QUALITY_NORMAL 4
#define IPP_ORIENT_NONE 3
#define PAPPL_SCALING_AUTO 0x01
#define PAPPL_SIDES_ONE_SIDED 0x01
#define PAPPL_MAX_RESOLUTION 16
#define PAPPL_MAX_MEDIA 64
#define PAPPL_MAX_SOURCE 32
#define PAPPL_MAX_TYPE 32
#define PAPPL_MAX_VENDOR 32
#define PAPPL_MAX_BIN 16

/* Opaque public objects. */
typedef struct pappl_device_s pappl_device_t;
typedef struct pappl_job_s pappl_job_t;
typedef struct pappl_system_s pappl_system_t;
typedef struct pappl_printer_s pappl_printer_t;
typedef struct ipp_s ipp_t;

typedef int ipp_quality_t;
typedef int ipp_orient_t;
typedef unsigned pappl_color_mode_t;
typedef unsigned pappl_raster_type_t;
typedef unsigned pappl_sides_t;
typedef unsigned pappl_scaling_t;
typedef unsigned pappl_devtype_t;
typedef unsigned pappl_preason_t;
typedef unsigned pappl_duplex_t;
typedef unsigned pappl_finishings_t;
typedef unsigned pappl_kind_t;
typedef unsigned short pappl_label_mode_t;
typedef unsigned short pappl_media_tracking_t;
typedef unsigned char pappl_dither_t[16][16];

typedef struct cups_page_header_s {
  unsigned cupsWidth, cupsHeight, cupsBitsPerPixel, cupsBytesPerLine, cupsColorSpace;
} cups_page_header_t;

typedef struct pappl_media_col_s {
  int bottom_margin, left_margin, left_offset, right_margin;
  int size_width, size_length;
  char size_name[64];
  char source[64];
  int top_margin, top_offset;
  pappl_media_tracking_t tracking;
  char type[64];
} pappl_media_col_t;

typedef struct pappl_pr_options_s {
  cups_page_header_t header;
  unsigned num_pages, first_page, last_page;
  pappl_dither_t dither;
  int copies;
  pappl_finishings_t finishings;
  pappl_media_col_t media;
  ipp_orient_t orientation_requested;
  char output_bin[64];
  pappl_color_mode_t print_color_mode;
  int print_content_optimize;
  int print_darkness, darkness_configured;
  ipp_quality_t print_quality;
  pappl_scaling_t print_scaling;
  int print_speed;
  int printer_resolution[2];
  pappl_sides_t sides;
  int num_vendor;
  void *vendor;
} pappl_pr_options_t;

typedef bool (*pappl_pr_printfile_cb_t)(pappl_job_t *, pappl_pr_options_t *, pappl_device_t *);
typedef bool (*pappl_pr_rendjob_cb_t)(pappl_job_t *, pappl_pr_options_t *, pappl_device_t *);
typedef bool (*pappl_pr_rendpage_cb_t)(pappl_job_t *, pappl_pr_options_t *, pappl_device_t *, unsigned);
typedef bool (*pappl_pr_rstartjob_cb_t)(pappl_job_t *, pappl_pr_options_t *, pappl_device_t *);
typedef bool (*pappl_pr_rstartpage_cb_t)(pappl_job_t *, pappl_pr_options_t *, pappl_device_t *, unsigned);
typedef bool (*pappl_pr_rwriteline_cb_t)(pappl_job_t *, pappl_pr_options_t *, pappl_device_t *, unsigned, const unsigned char *);
typedef bool (*pappl_pr_status_cb_t)(pappl_printer_t *);

typedef struct pappl_pr_driver_data_s {
  void *extension;
  void *delete_cb, *identify_cb;
  pappl_pr_printfile_cb_t printfile_cb;
  pappl_pr_rendjob_cb_t rendjob_cb;
  pappl_pr_rendpage_cb_t rendpage_cb;
  pappl_pr_rstartjob_cb_t rstartjob_cb;
  pappl_pr_rstartpage_cb_t rstartpage_cb;
  pappl_pr_rwriteline_cb_t rwriteline_cb;
  pappl_pr_status_cb_t status_cb;
  void *testpage_cb;
  pappl_dither_t gdither, pdither;
  const char *format;
  char make_and_model[128];
  int ppm, ppm_color;
  struct { char filename[256]; const void *data; size_t datalen; } icons[3];
  pappl_kind_t kind;
  bool has_supplies, input_face_up, output_face_up;
  ipp_orient_t orient_default;
  pappl_color_mode_t color_supported, color_default;
  int content_default;
  ipp_quality_t quality_default;
  pappl_scaling_t scaling_default;
  pappl_raster_type_t raster_types, force_raster_type;
  pappl_duplex_t duplex;
  pappl_sides_t sides_supported, sides_default;
  pappl_finishings_t finishings;
  int num_resolution;
  int x_resolution[PAPPL_MAX_RESOLUTION], y_resolution[PAPPL_MAX_RESOLUTION];
  int x_default, y_default;
  bool borderless;
  int left_right, bottom_top;
  int num_media;
  const char *media[PAPPL_MAX_MEDIA];
  pappl_media_col_t media_default, media_ready[PAPPL_MAX_SOURCE];
  int num_source;
  const char *source[PAPPL_MAX_SOURCE];
  int left_offset_supported[2], top_offset_supported[2];
  pappl_media_tracking_t tracking_supported;
  int num_type;
  const char *type[PAPPL_MAX_TYPE];
  int num_bin;
  const char *bin[PAPPL_MAX_BIN];
  int bin_default;
  pappl_label_mode_t mode_configured, mode_supported;
  int tear_offset_configured, tear_offset_supported[2];
  int speed_supported[2], speed_default;
  int darkness_default, darkness_configured, darkness_supported;
  unsigned identify_default, identify_supported;
  int num_features;
  const char *features[PAPPL_MAX_VENDOR];
  int num_vendor;
  const char *vendor[PAPPL_MAX_VENDOR];
} pappl_pr_driver_data_t;

typedef struct pappl_pr_driver_s {
  const char *name;
  const char *description;
  const char *device_id;
  const char *extension;
} pappl_pr_driver_t;

typedef bool (*pappl_devopen_cb_t)(pappl_device_t *, const char *, const char *);
typedef void (*pappl_devclose_cb_t)(pappl_device_t *);
typedef ssize_t (*pappl_devwrite_cb_t)(pappl_device_t *, const void *, size_t);

typedef const char *(*pappl_pr_autoadd_cb_t)(const char *, const char *, const char *, void *);
typedef bool (*pappl_pr_driver_cb_t)(pappl_system_t *, const char *, const char *, const char *, pappl_pr_driver_data_t *, ipp_t **, void *);

extern void papplDeviceError(pappl_device_t *, const char *, ...);
extern void papplDeviceSetData(pappl_device_t *, void *);
extern void *papplDeviceGetData(pappl_device_t *);
extern ssize_t papplDeviceWrite(pappl_device_t *, const void *, size_t);
extern ssize_t papplDeviceRead(pappl_device_t *, void *, size_t);
extern void papplDeviceFlush(pappl_device_t *);
extern pappl_preason_t papplDeviceGetStatus(pappl_device_t *);
extern void papplDeviceAddScheme2(const char *, pappl_devtype_t, void *, pappl_devopen_cb_t, pappl_devclose_cb_t, void *, pappl_devwrite_cb_t, void *, void *, void *);

extern const char *papplJobGetFilename(pappl_job_t *);
extern int papplJobGetID(pappl_job_t *);
extern bool papplJobIsCanceled(pappl_job_t *);
extern void papplJobSetImpressions(pappl_job_t *, int);
extern void papplJobSetImpressionsCompleted(pappl_job_t *, int);
extern void papplJobSetData(pappl_job_t *, void *);
extern void *papplJobGetData(pappl_job_t *);
extern pappl_printer_t *papplJobGetPrinter(pappl_job_t *);
extern void papplLogJob(pappl_job_t *, int, const char *, ...);
extern const char *papplPrinterGetDeviceURI(pappl_printer_t *);
extern pappl_device_t *papplPrinterOpenDevice(pappl_printer_t *);
extern void papplPrinterCloseDevice(pappl_printer_t *);
extern void papplPrinterSetReasons(pappl_printer_t *, pappl_preason_t, pappl_preason_t);
extern char *papplCopyString(char *, const char *, size_t);
extern int papplMainloop(int, char **, const char *, const char *, int, pappl_pr_driver_t *, pappl_pr_autoadd_cb_t, pappl_pr_driver_cb_t, const char *, void *, void *, void *, void *);
#endif
