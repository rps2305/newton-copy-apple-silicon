// keyspan_listen: configure port 1 of a warm Keyspan USA-28X (06cd:0110) and
// passively dump received bytes. Sends NO data bytes to the attached device.
// Message layout/endpoints per InnoSys usa26msg.h (BSD-style) and public driver tables.
// Build: cc keyspan_listen.c -o keyspan_listen $(pkg-config --cflags --libs libusb-1.0)
// Usage: keyspan_listen [baud=38400] [seconds=20]
#include <libusb.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <time.h>

#define EP_DATA_IN   0x81   // port 1 data in
#define EP_CTRL_OUT  0x05   // port 1 control out
#define EP_STAT_IN   0x87   // status in
#define BAUDCLK      12000000UL  // USA-28X

#pragma pack(push,1)
typedef struct {
    uint8_t setClocking, baudLo, baudHi, externalClock_txClocking, rxClocking,
            setLcr, lcr, setFlowControl, ctsFlowControl, xonFlowControl, xonChar, xoffChar,
            setTxTriState_setRts, txTriState_rts, setHskoa_setDtr, hskoa_dtr,
            setPrescaler, prescaler,
            forwardingLength, reportHskiaChanges_dsrFlowControl, txAckThreshold, loopbackMode,
            _txOn, _txOff, txFlush, txBreak, rxOn, rxOff, rxFlush, rxForward, returnStatus, resetDataToggle;
} PortControl;
#pragma pack(pop)

static int calc_baud(uint32_t baud, uint8_t *hi, uint8_t *lo, uint8_t *pre) {
    uint32_t b16 = baud * 16, best_diff = 0xffffffff; int best = 0;
    if (!b16) return -1;
    for (int i = 8; i <= 0xff; i++) {
        uint32_t clk = (BAUDCLK * 8) / i, div = clk / b16;
        if (!div) continue;
        uint32_t res = clk / div, diff = res > b16 ? res - b16 : b16 - res;
        if (diff < best_diff) { best = i; best_diff = diff; }
    }
    if (!best) return -1;
    uint32_t div = ((BAUDCLK * 8) / best) / b16;
    *lo = div & 0xff; *hi = (div >> 8) & 0xff; *pre = best;
    return 0;
}

static void dump(const char *tag, const uint8_t *d, int n) {
    struct timespec t; clock_gettime(CLOCK_REALTIME, &t);
    printf("%ld.%03ld %s [%d] ", (long)t.tv_sec % 100000, t.tv_nsec / 1000000, tag, n);
    for (int i = 0; i < n; i++) printf("%02x ", d[i]);
    printf(" |");
    for (int i = 0; i < n; i++) putchar(d[i] >= 32 && d[i] < 127 ? d[i] : '.');
    printf("|\n"); fflush(stdout);
}

int main(int argc, char **argv) {
    uint32_t baud = argc > 1 ? atoi(argv[1]) : 38400;
    int secs = argc > 2 ? atoi(argv[2]) : 20;
    libusb_context *ctx; libusb_init(&ctx);
    libusb_device_handle *h = libusb_open_device_with_vid_pid(ctx, 0x06cd, 0x0110);
    if (!h) { fprintf(stderr, "warm Keyspan 06cd:0110 not found (run keyspan_load first)\n"); return 1; }
    int r = libusb_claim_interface(h, 0);
    if (r) { fprintf(stderr, "claim: %s\n", libusb_error_name(r)); return 1; }

    PortControl m; memset(&m, 0, sizeof m);
    if (calc_baud(baud, &m.baudHi, &m.baudLo, &m.prescaler)) { fprintf(stderr, "bad baud\n"); return 1; }
    m.setClocking = 0xff; m.setPrescaler = 0xff;
    m.lcr = 0x03;                  // 8 data bits, no parity, 1 stop
    m.setLcr = 0xff;
    m.ctsFlowControl = 0; m.xonFlowControl = 0; m.setFlowControl = 0xff;
    m.forwardingLength = 16; m.xonChar = 17; m.xoffChar = 19;
    m._txOn = 1; m.rxOn = 1; m.rxFlush = 1; m.resetDataToggle = 0xff;
    m.setTxTriState_setRts = 0xff; m.txTriState_rts = 1;
    m.setHskoa_setDtr = 0xff;      m.hskoa_dtr = 1;
    printf("baud=%u -> prescaler=%u divisor=0x%02x%02x, msg=%zu bytes\n", baud, m.prescaler, m.baudHi, m.baudLo, sizeof m);

    int xfer = 0;
    r = libusb_bulk_transfer(h, EP_CTRL_OUT, (uint8_t *)&m, sizeof m, &xfer, 2000);
    printf("control message: %s (%d bytes)\n", r ? libusb_error_name(r) : "ok", xfer);
    if (r) return 1;

    time_t end = time(NULL) + secs; int got = 0;
    printf("listening %ds on port 1 (RX only)...\n", secs);
    while (time(NULL) < end) {
        uint8_t b[64];
        r = libusb_bulk_transfer(h, EP_STAT_IN, b, sizeof b, &xfer, 100);
        if (r == 0 && xfer) dump("STAT", b, xfer);
        r = libusb_bulk_transfer(h, EP_DATA_IN, b, sizeof b, &xfer, 100);
        if (r == 0 && xfer) { dump("RX  ", b, xfer); got += xfer; }
        else if (r && r != LIBUSB_ERROR_TIMEOUT) { fprintf(stderr, "rx: %s\n", libusb_error_name(r)); break; }
    }
    printf("done, %d RX bytes\n", got);
    libusb_release_interface(h, 0); libusb_close(h); libusb_exit(ctx);
    return 0;
}
