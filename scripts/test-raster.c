// Build-time only. Render the one-page test PDF once, independent of user
// print presets and without depending on the macOS print filters at runtime.
#include <CoreGraphics/CoreGraphics.h>
#include <cups/raster.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum { WIDTH = 9921, HEIGHT = 7015, STRIDE = (WIDTH + 7) / 8 };

int main(int argc, char **argv) {
  if (argc != 4) return 1;
  CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)argv[1], strlen(argv[1]), false);
  if (!url) return 2;
  CGPDFDocumentRef pdf = CGPDFDocumentCreateWithURL(url);
  CFRelease(url);
  if (!pdf) return 2;
  if (CGPDFDocumentGetNumberOfPages(pdf) != 1) { CGPDFDocumentRelease(pdf); return 2; }
  CGPDFPageRef page = CGPDFDocumentGetPage(pdf, 1);
  CGRect box = page ? CGPDFPageGetBoxRect(page, kCGPDFMediaBox) : CGRectZero;
  if (CGRectIsEmpty(box)) { CGPDFDocumentRelease(pdf); return 4; }
  CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
  if (!gray) { CGPDFDocumentRelease(pdf); return 3; }
  uint8_t *pixels = malloc((size_t)WIDTH * HEIGHT);
  if (!pixels) { CGColorSpaceRelease(gray); CGPDFDocumentRelease(pdf); return 3; }
  memset(pixels, 255, (size_t)WIDTH * HEIGHT);
  CGContextRef ctx = CGBitmapContextCreate(pixels, WIDTH, HEIGHT, 8, WIDTH, gray, kCGImageAlphaNone);
  CGColorSpaceRelease(gray);
  if (!ctx) { free(pixels); CGPDFDocumentRelease(pdf); return 4; }
  // The head has twice the horizontal resolution. Map PDF points to
  // physical dots independently on the two axes.
  CGContextScaleCTM(ctx, WIDTH / box.size.width, HEIGHT / box.size.height);
  CGContextTranslateCTM(ctx, -box.origin.x, -box.origin.y);
  CGContextDrawPDFPage(ctx, page);
  CGContextRelease(ctx);
  CGPDFDocumentRelease(pdf);

  int fd = open(argv[2], O_CREAT | O_TRUNC | O_WRONLY, 0644);
  if (fd < 0) { free(pixels); return 5; }
  cups_raster_t *r = cupsRasterOpen(fd, CUPS_RASTER_WRITE_PWG);
  cups_page_header2_t h = {0};
  strcpy(h.MediaClass, "PwgRaster");
  strcpy(h.cupsPageSizeName, "iso_a4_210x297mm");
  h.HWResolution[0] = 1200;
  h.HWResolution[1] = 600;
  h.PageSize[0] = 595;
  h.PageSize[1] = 842;
  h.cupsWidth = WIDTH;
  h.cupsHeight = HEIGHT;
  h.cupsBytesPerLine = STRIDE;
  h.cupsBitsPerPixel = h.cupsBitsPerColor = h.cupsNumColors = h.NumCopies = 1;
  h.cupsColorSpace = CUPS_CSPACE_K;
  h.cupsColorOrder = CUPS_ORDER_CHUNKED;
  h.cupsInteger[0] = h.cupsInteger[1] = h.cupsInteger[2] = 1;
  h.cupsInteger[5] = WIDTH;
  h.cupsInteger[6] = HEIGHT;
  int rc = 6;
  FILE *pbm = NULL;
  size_t dots = 0;
  if (!r || !cupsRasterWriteHeader2(r, &h)) goto cleanup;
  static const unsigned bayer[4][4] = {{0,8,2,10},{12,4,14,6},{3,11,1,9},{15,7,13,5}};
  // Keep the exact pre-compression bitmap in the build tree only. The
  // integration test compares its encoded bands against the TCP stream.
  rc = 8;
  pbm = fopen(argv[3], "wb");
  if (!pbm || fprintf(pbm, "P4\n%d %d\n", WIDTH, HEIGHT) < 0) goto cleanup;
  for (int y = 0; y < HEIGHT; y++) {
    unsigned char row[STRIDE] = {0};
    for (int x = 0; x < WIDTH; x++) {
      if (pixels[y * WIDTH + x] < 8 + 16 * bayer[y % 4][x % 4]) {
        row[x / 8] |= 128u >> (x % 8);
        dots++;
      }
    }
    if (fwrite(row, 1, STRIDE, pbm) != STRIDE) { rc = 9; goto cleanup; }
    if (cupsRasterWritePixels(r, row, STRIDE) != STRIDE) { rc = 7; goto cleanup; }
  }
  rc = dots < 10000 || dots > WIDTH * HEIGHT / 2;
cleanup:
  if (pbm && fclose(pbm)) rc = 10;
  if (r) cupsRasterClose(r);
  free(pixels);
  if (close(fd)) rc = 5;
  return rc;
}
