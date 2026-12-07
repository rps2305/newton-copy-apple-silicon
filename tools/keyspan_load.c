// keyspan_load: load EZ-USB firmware (Linux ihex_binrec format) into RAM of a
// Keyspan USA-28X (06cd:0102). RAM only; replugging restores the cold state.
// Build: cc keyspan_load.c -o keyspan_load $(pkg-config --cflags --libs libusb-1.0)
#include <libusb.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

#define VID 0x06cd
#define CPUCS 0x7F92

static int ez_write(libusb_device_handle *h, uint16_t addr, const uint8_t *d, uint16_t n) {
    return libusb_control_transfer(h, 0x40, 0xA0, addr, 0, (uint8_t *)d, n, 1000);
}

static int set_reset(libusb_device_handle *h, uint8_t v) {
    return ez_write(h, CPUCS, &v, 1);
}

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: %s usa28x.fw [--dry-run]\n", argv[0]); return 2; }
    int dry = argc > 2 && !strcmp(argv[2], "--dry-run");
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror("fw"); return 1; }
    fseek(f, 0, SEEK_END); long sz = ftell(f); rewind(f);
    uint8_t *buf = malloc(sz);
    if (fread(buf, 1, sz, f) != (size_t)sz) { perror("read"); return 1; }
    fclose(f);

    // Validate the whole image first.
    long off = 0; int recs = 0; long bytes = 0;
    while (off + 6 <= sz) {
        uint32_t a = (buf[off]<<24)|(buf[off+1]<<16)|(buf[off+2]<<8)|buf[off+3];
        uint16_t l = (buf[off+4]<<8)|buf[off+5];
        if (l == 0) break;
        if (off + 6 + l > sz || a + l > 0x4000) { fprintf(stderr, "bad record at %ld\n", off); return 1; }
        recs++; bytes += l;
        off += (6 + l + 3) & ~3;
    }
    printf("firmware ok: %d records, %ld bytes\n", recs, bytes);
    if (dry) return 0;

    libusb_context *ctx;
    if (libusb_init(&ctx)) return 1;
    libusb_device_handle *h = libusb_open_device_with_vid_pid(ctx, VID, 0x0102);
    if (!h) { fprintf(stderr, "Keyspan 06cd:0102 (cold) not found/openable\n"); return 1; }
    libusb_set_auto_detach_kernel_driver(h, 1);
    int r = libusb_claim_interface(h, 0);
    if (r) fprintf(stderr, "claim: %s (continuing; control transfers may still work)\n", libusb_error_name(r));

    if ((r = set_reset(h, 1)) < 0) { fprintf(stderr, "reset-hold: %s\n", libusb_error_name(r)); return 1; }
    off = 0;
    while (off + 6 <= sz) {
        uint32_t a = (buf[off]<<24)|(buf[off+1]<<16)|(buf[off+2]<<8)|buf[off+3];
        uint16_t l = (buf[off+4]<<8)|buf[off+5];
        if (l == 0) break;
        r = ez_write(h, a, buf + off + 6, l);
        if (r != l) { fprintf(stderr, "write @%04x: %s\n", a, r < 0 ? libusb_error_name(r) : "short"); return 1; }
        off += (6 + l + 3) & ~3;
    }
    if ((r = set_reset(h, 0)) < 0) { fprintf(stderr, "reset-release: %s\n", libusb_error_name(r)); return 1; }
    printf("firmware loaded, CPU released; waiting for re-enumeration...\n");
    libusb_close(h);

    for (int i = 0; i < 20; i++) {
        usleep(500000);
        libusb_device_handle *n = libusb_open_device_with_vid_pid(ctx, VID, 0x0110);
        if (n) { printf("re-enumerated as 06cd:0110\n"); libusb_close(n); libusb_exit(ctx); return 0; }
    }
    fprintf(stderr, "did not re-enumerate as 0110 (check ioreg for the new PID)\n");
    libusb_exit(ctx);
    return 1;
}
