// keyspan_dock: configure port 1 of a warm Keyspan USA-28X (06cd:0110) and
// run a READ-ONLY Newton dock session (MNP + dock handshake, store names, disconnect).
// Message layout/endpoints per InnoSys usa26msg.h (BSD-style) and public driver tables.
// Build: cc keyspan_dock.c -o keyspan_dock $(pkg-config --cflags --libs libusb-1.0)
// Usage: keyspan_dock [baud=38400] [seconds=20]
#include <libusb.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <time.h>
#include <sys/time.h>
#include <CommonCrypto/CommonCryptor.h>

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
static int build_frame(const uint8_t *body, int n, uint8_t *out) {
    int o = 0; out[o++] = 0x16; out[o++] = 0x10; out[o++] = 0x02;
    uint8_t tmp[600]; memcpy(tmp, body, n); tmp[n] = 0x03;
    for (int i = 0; i < n; i++) { out[o++] = body[i]; if (body[i] == 0x10) out[o++] = 0x10; }
    out[o++] = 0x10; out[o++] = 0x03;
    uint16_t c = crc16(tmp, n + 1); out[o++] = c & 0xff; out[o++] = c >> 8;
    return o;
}
static libusb_device_handle *H; static int flip = 0;
static void send_raw(const uint8_t *d, int n) {
    for (int off = 0; off < n; off += 63) {
        int m = n - off > 63 ? 63 : n - off; uint8_t buf[64]; buf[0] = 0; memcpy(buf + 1, d + off, m);
        int x; int r = libusb_bulk_transfer(H, flip ? 0x02 : 0x01, buf, m + 1, &x, 2000); flip ^= 1;
        if (r) fprintf(stderr, "tx error %s\n", libusb_error_name(r));
    }
}
static uint8_t tx_seq = 1, rx_seq = 1;
static void send_la(uint8_t seq) { uint8_t b[4] = {3, 5, seq, 8}, f[16]; send_raw(f, build_frame(b, 4, f)); }
static void send_lt(const uint8_t *d, int n) {
    for (int off = 0; off < n; off += 256) {
        int m = n - off > 256 ? 256 : n - off; uint8_t b[300], f[700];
        b[0] = 2; b[1] = 4; b[2] = tx_seq++; memcpy(b + 3, d + off, m);
        send_raw(f, build_frame(b, m + 3, f));
    }
}
static const char *cname(uint32_t c, char *s) { s[0]=c>>24; s[1]=c>>16; s[2]=c>>8; s[3]=c; s[4]=0; return s; }
static void send_dock(const char *cmd, const uint8_t *p, int n) {
    uint8_t pk[600]; memset(pk, 0, sizeof pk); memcpy(pk, "newtdock", 8); memcpy(pk + 8, cmd, 4);
    pk[12] = n >> 24; pk[13] = n >> 16; pk[14] = n >> 8; pk[15] = n; memcpy(pk + 16, p, n);
    printf("  >> dock '%.4s' (%d bytes)\n", cmd, n); send_lt(pk, 16 + ((n + 3) & ~3));
}
static void hexd(const uint8_t *d, int n) {
    for (int i = 0; i < n; i += 16) { printf("     %04x  ", i); for (int k = i; k < i + 16; k++) k < n ? printf("%02x ", d[k]) : printf("   ");
        printf(" |"); for (int k = i; k < i + 16 && k < n; k++) putchar(d[k] >= 32 && d[k] < 127 ? d[k] : '.'); printf("|\n"); }
}
static uint8_t db[4096]; static int dn;
static uint8_t nkey[8]; static int have_nkey = 0, stim_sent = 0;
static int connected = 0, sent_gsto = 0, done = 0, linked = 0;
static void on_dock(const char *cmd, const uint8_t *p, int n) {
    printf("  << dock '%.4s' (%d bytes)\n", cmd, n); hexd(p, n > 256 ? 256 : n);
    if (!memcmp(cmd, "rtdk", 4)) { uint8_t s[4] = {0, 0, 0, 1}; send_dock("dock", s, 4); }
    else if (!memcmp(cmd, "name", 4)) {
        static const uint8_t dinf[] = {0,0,0,10, 0,0,0,0, 0x64,0x23,0xef,0x02,0xfb,0xcd,0xc5,0xa5, 0,0,0,1, 0,0,0,1,
          0x02,0x05,0x01,0x06,0x03,0x07,0x02,0x69,0x64,0x07,0x04,0x6e,0x61,0x6d,0x65,0x07,0x07,0x76,0x65,0x72,0x73,0x69,0x6f,0x6e,
          0x00,0x08,0x08,0x38,0x00,0x4e,0x00,0x65,0x00,0x77,0x00,0x74,0x00,0x6f,0x00,0x6e,0x00,0x20,0x00,0x43,0x00,0x6f,0x00,0x6e,
          0x00,0x6e,0x00,0x65,0x00,0x63,0x00,0x74,0x00,0x69,0x00,0x6f,0x00,0x6e,0x00,0x20,0x00,0x55,0x00,0x74,0x00,0x69,0x00,0x6c,
          0x00,0x69,0x00,0x74,0x00,0x69,0x00,0x65,0x00,0x73,0x00,0x00,0x00,0x04};
        send_dock("dinf", dinf, sizeof dinf); }
    else if (!memcmp(cmd, "ninf", 4)) { if (n >= 12) { memcpy(nkey, p + 4, 8); have_nkey = 1; } stim_sent = 0; uint8_t s[4] = {0, 0, 0, 63}; send_dock("wicn", s, 4); }
    else if (!memcmp(cmd, "dres", 4)) { if (!stim_sent && !connected) { stim_sent = 1; uint8_t s[4] = {0, 0, 0, 5}; send_dock("stim", s, 4); } }
    else if (!memcmp(cmd, "pass", 4)) {
        const uint8_t *ch = nkey; if (!have_nkey) { printf("  no Newton key from ninf\n"); done = 1; return; }
        uint8_t key[8] = {0xe4,0x0f,0x7e,0x9f,0x0a,0x36,0x2c,0xfa}, out[16]; size_t moved = 0;
        CCCrypt(kCCEncrypt, kCCAlgorithmDES, kCCOptionECBMode, key, 8, NULL, ch, 8, out, 16, &moved);
        printf("  pass reply bytes:"); for (int i=0;i<8;i++) printf(" %02x", out[i]); printf(" (Newton key:"); for (int i=0;i<8;i++) printf(" %02x", ch[i]); printf(")\n"); send_dock("pass", out, 8); connected = 1; printf("  ** dock handshake complete (password response sent)\n"); }
    else if (!memcmp(cmd, "stor", 4)) { printf("  ** store names received; disconnecting\n"); send_dock("opdn", NULL, 0); send_dock("disc", NULL, 0); done = 1; }
}

static void dock_feed(const uint8_t *d, int n) {
    if (dn + n > (int)sizeof db) { dn = 0; return; }
    memcpy(db + dn, d, n); dn += n;
    while (dn >= 16) {
        if (memcmp(db, "newtdock", 8)) { dn = 0; return; }
        uint32_t len = (db[12] << 24) | (db[13] << 16) | (db[14] << 8) | db[15];
        int total = 16 + ((len + 3) & ~3); if (total > (int)sizeof db) { dn = 0; return; }
        if (dn < total) return;
        char cmd[5]; memcpy(cmd, db + 8, 4); cmd[4] = 0;
        uint8_t pl[4096]; memcpy(pl, db + 16, len); memmove(db, db + total, dn - total); dn -= total;
        on_dock(cmd, pl, len);
    }
}
static uint8_t fb[700]; static int fn, st, syn; static uint16_t rxcrc; static int lr_replies = 0;
static void on_frame(uint8_t *b, int n) {
    int type = n > 1 ? b[1] : -1;
    if (connected) { printf("  [mnp type=%d len=%d seq=%d]\n", type, n, n > 2 ? b[2] : -1); }
    if (type == 1 && n >= 24 && lr_replies < 3) {
        uint8_t r[32]; int o = 0; r[o++]=0x17; r[o++]=1; r[o++]=2; const uint8_t c2[8]={1,6,1,0,0,0,0,0xff}; memcpy(r+o,c2,8); o+=8;
        r[o++]=2; r[o++]=1; r[o++]=b[13]; r[o++]=3; r[o++]=1; r[o++]=b[16]; r[o++]=4; r[o++]=2; r[o++]=b[19]; r[o++]=b[20]; r[o++]=8; r[o++]=1; r[o++]=b[23];
        uint8_t f[96]; send_raw(f, build_frame(r, o, f)); lr_replies++; printf("[%ld] MNP: LR received, response sent\n", (long)time(NULL) % 1000);
    } else if (type == 5) { if (!linked) printf("MNP: link established (LA)\n"); linked = 1; }
    else if (type == 2) { printf("MNP: LD (disconnect) from Newton; resetting, waiting for a new attempt\n"); rx_seq = 1; tx_seq = 1; linked = 0; lr_replies = 0; dn = 0; connected = 0; sent_gsto = 0; have_nkey = 0; stim_sent = 0; }
    else if (type == 4 && n >= 3) {
        uint8_t seq = b[2];
        if (seq == rx_seq) { rx_seq++; send_la(seq); dock_feed(b + 3, n - 3); }
        else send_la(seq);
    }
}
static void feed(uint8_t c) {
    switch (st) {
    case 0: if (syn == 0 && c == 0x16) syn = 1; else if (syn == 1 && c == 0x10) syn = 2; else if (syn == 2 && c == 0x02) { st = 1; fn = 0; syn = 0; } else syn = (c == 0x16); break;
    case 1: if (c == 0x10) st = 2; else if (fn < (int)sizeof fb) fb[fn++] = c; break;
    case 2: if (c == 0x10) { fb[fn++] = c; st = 1; } else if (c == 0x03) st = 3; else st = 0; break;
    case 3: rxcrc = c; st = 4; break;
    case 4: { rxcrc |= (uint16_t)c << 8; st = 0; uint8_t t[700]; memcpy(t, fb, fn); t[fn] = 3;
        if (crc16(t, fn + 1) == rxcrc) on_frame(fb, fn); else { printf("bad CRC frame (%d bytes, rx %04x calc %04x):", fn, rxcrc, crc16(t, fn + 1)); for (int i = 0; i < fn && i < 40; i++) printf(" %02x", fb[i]); printf("\n"); } break; }
    }
}
static uint8_t ring[1<<16]; static volatile unsigned rhead, rtail;
static void LIBUSB_CALL rx_cb(struct libusb_transfer *t) {
    if (t->status == LIBUSB_TRANSFER_COMPLETED) {
        if (t->endpoint == EP_DATA_IN && t->actual_length > 1)
            for (int i = 1; i < t->actual_length; i++) ring[rhead++ & 0xffff] = t->buffer[i];
    }
    if (t->status != LIBUSB_TRANSFER_CANCELLED && t->status != LIBUSB_TRANSFER_NO_DEVICE) libusb_submit_transfer(t);
}
static void start_rx(libusb_context *ctx, uint8_t ep, int count) {
    for (int i = 0; i < count; i++) {
        struct libusb_transfer *t = libusb_alloc_transfer(0); uint8_t *b = malloc(64);
        libusb_fill_bulk_transfer(t, H, ep, b, 64, rx_cb, NULL, 0);
        libusb_submit_transfer(t);
    }
}
int main(int argc, char **argv) {
    uint32_t baud = argc > 1 ? atoi(argv[1]) : 38400; int secs = argc > 2 ? atoi(argv[2]) : 60;
    libusb_context *ctx; libusb_init(&ctx);
    H = libusb_open_device_with_vid_pid(ctx, 0x06cd, 0x0110);
    if (!H || libusb_claim_interface(H, 0)) { fprintf(stderr, "warm Keyspan unavailable\n"); return 1; }
    PortControl m; memset(&m, 0, sizeof m);
    if (calc_baud(baud, &m.baudHi, &m.baudLo, &m.prescaler)) return 1;
    m.setClocking = 0xff; m.setPrescaler = 0xff; m.lcr = 0x03; m.setLcr = 0xff; m.setFlowControl = 0xff;
    m.forwardingLength = 16; m.xonChar = 17; m.xoffChar = 19; m._txOn = 1; m.rxOn = 1; m.rxFlush = 1; m.resetDataToggle = 0xff;
    m.setTxTriState_setRts = 0xff; m.txTriState_rts = 1; m.setHskoa_setDtr = 0xff; m.hskoa_dtr = 1;
    int xfer; if (libusb_bulk_transfer(H, EP_CTRL_OUT, (uint8_t *)&m, sizeof m, &xfer, 2000)) return 1;
    printf("port 1 @ %u 8N1; read-only dock session, max %ds\n", baud, secs);
    time_t end = time(NULL) + secs, t_conn = 0;
    start_rx(ctx, EP_DATA_IN, 4); start_rx(ctx, EP_STAT_IN, 1);
    while (time(NULL) < end && !done) {
        struct timeval tv = {0, 20000}; libusb_handle_events_timeout(ctx, &tv);
        while (rtail != rhead) feed(ring[rtail++ & 0xffff]);
        if (connected && !t_conn) t_conn = time(NULL);
        if (connected && !sent_gsto && time(NULL) - t_conn >= 1) { send_dock("dsnc", NULL, 0); send_dock("gsto", NULL, 0); sent_gsto = 1; }
    }
    printf("session end (%s)\n", done ? "completed" : "timeout");
    libusb_release_interface(H, 0); libusb_close(H); libusb_exit(ctx); return 0;
}
