// keyspan_mnp: configure port 1 of a warm Keyspan USA-28X (06cd:0110) and
// answer a Newton MNP Link Request (handshake only, no Newton data touched).
// Message layout/endpoints per InnoSys usa26msg.h (BSD-style) and public driver tables.
// Build: cc keyspan_mnp.c -o keyspan_mnp $(pkg-config --cflags --libs libusb-1.0)
// Usage: keyspan_mnp [baud=38400] [seconds=20]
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


static uint16_t crc16(const uint8_t *b, int n) {
    uint16_t c = 0;
    for (int i = 0; i < n; i++) { c ^= b[i]; for (int k = 0; k < 8; k++) c = (c & 1) ? (c >> 1) ^ 0xA001 : c >> 1; }
    return c;
}

// Frame: SYN DLE STX | body (DLE doubled) | DLE ETX | CRC16 LE over body+ETX
static int build_frame(const uint8_t *body, int n, uint8_t *out) {
    int o = 0; out[o++] = 0x16; out[o++] = 0x10; out[o++] = 0x02;
    uint8_t tmp[128]; memcpy(tmp, body, n); tmp[n] = 0x03;
    for (int i = 0; i < n; i++) { out[o++] = body[i]; if (body[i] == 0x10) out[o++] = 0x10; }
    out[o++] = 0x10; out[o++] = 0x03;
    uint16_t c = crc16(tmp, n + 1); out[o++] = c & 0xff; out[o++] = c >> 8;
    return o;
}

static libusb_device_handle *H; static int flip = 0;
static int send_bytes(const uint8_t *d, int n) {
    uint8_t buf[64]; if (n > 63) return -1;
    buf[0] = 0; memcpy(buf + 1, d, n);
    int x = 0; int r = libusb_bulk_transfer(H, flip ? 0x02 : 0x01, buf, n + 1, &x, 2000);
    flip ^= 1; return r;
}

// incremental frame parser
static uint8_t fb[600]; static int fn, st; // st: 0 idle(sync) 1 inside 2 afterDLE 3 crc1 4 crc2
static uint16_t rxcrc; static int syn;
static int handle_frame(const uint8_t *body, int n) {
    printf("  frame body %d bytes: type=%d\n", n, n > 1 ? body[1] : -1);
    return n > 1 ? body[1] : -1;
}
static int feed(uint8_t b, int *replies, int maxr) {
    switch (st) {
    case 0: // look for 16 10 02
        if (syn == 0 && b == 0x16) syn = 1; else if (syn == 1 && b == 0x10) syn = 2;
        else if (syn == 2 && b == 0x02) { st = 1; fn = 0; syn = 0; } else syn = (b == 0x16);
        break;
    case 1: if (b == 0x10) st = 2; else if (fn < (int)sizeof fb) fb[fn++] = b; break;
    case 2: if (b == 0x10) { fb[fn++] = b; st = 1; } else if (b == 0x03) st = 3; else st = 0; break;
    case 3: rxcrc = b; st = 4; break;
    case 4: {
        rxcrc |= (uint16_t)b << 8; st = 0;
        uint8_t t[600]; memcpy(t, fb, fn); t[fn] = 0x03;
        if (crc16(t, fn + 1) != rxcrc) { printf("  bad CRC\n"); break; }
        int type = handle_frame(fb, fn);
        if (type == 1 && fn >= 22 && *replies < maxr) { // LR from Newton: answer with LR echoing params
            uint8_t resp[32]; int o = 0;
            resp[o++] = 0x17; resp[o++] = 0x01; resp[o++] = 0x02;
            const uint8_t c2[8] = {1,6,1,0,0,0,0,0xff}; memcpy(resp + o, c2, 8); o += 8;
            resp[o++] = 2; resp[o++] = 1; resp[o++] = fb[13];                 // framing mode
            resp[o++] = 3; resp[o++] = 1; resp[o++] = fb[16];                 // k
            resp[o++] = 4; resp[o++] = 2; resp[o++] = fb[19]; resp[o++] = fb[20]; // N401
            resp[o++] = 8; resp[o++] = 1; resp[o++] = fb[23];                 // optimization
            uint8_t fr[96]; int fl = build_frame(resp, o, fr);
            dump("TX  ", fr, fl);
            int r = send_bytes(fr, fl); printf("  sent LR response: %s\n", r ? libusb_error_name(r) : "ok");
            (*replies)++;
        }
        break; }
    }
    return 0;
}

int main(int argc, char **argv) {
    uint32_t baud = argc > 1 ? atoi(argv[1]) : 38400;
    int secs = argc > 2 ? atoi(argv[2]) : 30;
    libusb_context *ctx; libusb_init(&ctx);
    H = libusb_open_device_with_vid_pid(ctx, 0x06cd, 0x0110);
    if (!H) { fprintf(stderr, "warm Keyspan not found\n"); return 1; }
    if (libusb_claim_interface(H, 0)) { fprintf(stderr, "claim failed\n"); return 1; }
    PortControl m; memset(&m, 0, sizeof m);
    if (calc_baud(baud, &m.baudHi, &m.baudLo, &m.prescaler)) return 1;
    m.setClocking = 0xff; m.setPrescaler = 0xff; m.lcr = 0x03; m.setLcr = 0xff; m.setFlowControl = 0xff;
    m.forwardingLength = 16; m.xonChar = 17; m.xoffChar = 19;
    m._txOn = 1; m.rxOn = 1; m.rxFlush = 1; m.resetDataToggle = 0xff;
    m.setTxTriState_setRts = 0xff; m.txTriState_rts = 1; m.setHskoa_setDtr = 0xff; m.hskoa_dtr = 1;
    int xfer = 0;
    if (libusb_bulk_transfer(H, EP_CTRL_OUT, (uint8_t *)&m, sizeof m, &xfer, 2000)) return 1;
    printf("port 1 configured at %u 8N1; waiting up to %ds (max 3 LR replies)\n", baud, secs);
    time_t end = time(NULL) + secs; int replies = 0, dummy = 0; (void)dummy;
    while (time(NULL) < end) {
        uint8_t b[64]; int r;
        r = libusb_bulk_transfer(H, EP_STAT_IN, b, sizeof b, &xfer, 50);
        r = libusb_bulk_transfer(H, EP_DATA_IN, b, sizeof b, &xfer, 100);
        if (r == 0 && xfer > 1) { dump("RX  ", b + 1, xfer - 1); for (int i = 1; i < xfer; i++) feed(b[i], &replies, 3); }
    }
    libusb_release_interface(H, 0); libusb_close(H); libusb_exit(ctx); return 0;
}
