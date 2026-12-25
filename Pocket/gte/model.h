// The GTE as psx-spx describes it, one command at a time; checked against the console recordings too.
#include <algorithm>
#include <cstdint>
static int64_t clamp(int64_t v, int64_t lo, int64_t hi) { return v < lo ? lo : v > hi ? hi : v; }
struct Gte {
  uint32_t d[32] = {}, c[32] = {};
  int64_t mac(int n, int64_t v) { // 44-bit accumulator
    if (v > 0x7ffffffffffLL) c[31] |= 1u << (31 - n);
    if (v < -0x80000000000LL) c[31] |= 1u << (28 - n);
    return (int64_t)((uint64_t)v << 20) >> 20;
  }
  int64_t lim(int64_t v, int64_t lo, int64_t hi, int bit) {
    if (v < lo || v > hi) c[31] |= 1u << bit;
    return clamp(v, lo, hi);
  }
  int32_t s16(uint32_t v) { return (int16_t)v; }
  int32_t ir(int n) { return s16(d[8 + n]); }
  void set(int n, int64_t v, int shift, bool lm) {
    d[24 + n] = (uint32_t)(v >> shift);
    d[8 + n] = (uint32_t)lim((int32_t)d[24 + n], lm ? 0 : -0x8000, 0x7fff, 25 - n);
  }
  int64_t mac0(int64_t v) {
    if (v > 0x7fffffffLL) c[31] |= 1 << 16;
    if (v < -0x80000000LL) c[31] |= 1 << 15;
    d[24] = (uint32_t)v;
    return v;
  }
  int32_t half(int reg, bool high) { return s16(c[reg] >> (high ? 16 : 0)); }
  int32_t m(int k, int row, int col) { int e = row * 3 + col; return half(k * 8 + e / 2, e & 1); }
  void push() {
    uint32_t v = d[6] & 0xff000000u;
    for (int n = 0; n < 3; n++) v |= (uint32_t)lim((int32_t)d[25 + n] >> 4, 0, 255, 21 - n) << (8 * n);
    d[20] = d[21]; d[21] = d[22]; d[22] = v;
  }
  uint32_t divide(uint32_t h, uint32_t z) {
    if (h >= z * 2) { c[31] |= 1 << 17; return 0x1ffff; }
    int s = 0; while (!((z << s) & 0x8000)) s++;
    uint64_t n = (uint64_t)h << s; uint32_t v = z << s;
    int i = (v - 0x7fc0) >> 7, u = std::max(0, (0x40000 / (i + 0x100) + 1) / 2 - 0x101) + 0x101;
    uint64_t e = (0x2000080 - v * (uint64_t)u) >> 8; e = (0x80 + e * u) >> 8;
    return (uint32_t)std::min<uint64_t>(0x1ffff, (n * e + 0x8000) >> 16);
  }
  void vec(const int64_t t[3], int k, int64_t x, int64_t y, int64_t z, int sh, bool lm) {
    for (int n = 0; n < 3; n++)
      set(n + 1, mac(n + 1, mac(n + 1, mac(n + 1, t[n] * 4096 + m(k, n, 0) * x) + m(k, n, 1) * y) + m(k, n, 2) * z), sh, lm);
  }
  void t3(int reg, int64_t t[3]) { for (int n = 0; n < 3; n++) t[n] = (int32_t)c[reg + n]; }
  void run(uint32_t op) {
    int fn = op & 63, sh = op >> 19 & 1 ? 12 : 0; bool lm = op >> 10 & 1;
    int64_t t[3] = {0, 0, 0}, in[3];
    c[31] = 0;
    auto V = [&](int i, int64_t v[3]) { v[0] = s16(d[2 * i]); v[1] = s16(d[2 * i] >> 16); v[2] = s16(d[2 * i + 1]); };
    auto fogged = [&] {
      int64_t f[3]; t3(21, f);
      for (int n = 0; n < 3; n++) set(n + 1, mac(n + 1, f[n] * 4096 - in[n]), sh, false);
      for (int n = 0; n < 3; n++) set(n + 1, mac(n + 1, (int64_t)ir(n + 1) * ir(0) + in[n]), sh, lm);
      push();
    };
    auto colour = [&] { for (int n = 0; n < 3; n++) in[n] = (int64_t)(d[6] >> 8 * n & 255) * ir(n + 1) * 16; };
    auto light = [&] { t3(13, t); vec(t, 2, ir(1), ir(2), ir(3), sh, lm); };
    switch (fn) {
    case 0x01: case 0x30: for (int i = 0; i < (fn == 1 ? 1 : 3); i++) {
      int64_t v[3], r[3]; V(i, v); t3(5, t);
      for (int n = 0; n < 3; n++) r[n] = mac(n + 1, mac(n + 1, mac(n + 1, t[n] * 4096 + m(0, n, 0) * v[0]) + m(0, n, 1) * v[1]) + m(0, n, 2) * v[2]);
      set(1, r[0], sh, lm); set(2, r[1], sh, lm);
      d[27] = (uint32_t)(r[2] >> sh); lim((int32_t)(r[2] >> 12), -0x8000, 0x7fff, 22);
      d[11] = clamp((int32_t)d[27], lm ? 0 : -0x8000, 0x7fff);
      d[16] = d[17]; d[17] = d[18]; d[18] = d[19]; d[19] = (uint32_t)lim((int32_t)(r[2] >> 12), 0, 0xffff, 18);
      int64_t q = divide(c[26] & 0xffff, d[19]);
      int64_t x = mac0(q * ir(1) + (int32_t)c[24]) >> 16, y = mac0(q * ir(2) + (int32_t)c[25]) >> 16;
      uint32_t xy = (uint32_t)(lim(x, -1024, 1023, 14) & 0xffff) | (uint32_t)lim(y, -1024, 1023, 13) << 16;
      d[12] = d[13]; d[13] = d[14]; d[14] = xy;
      if (fn == 1 || i == 2) d[8] = (uint32_t)lim(mac0(q * s16(c[27]) + (int32_t)c[28]) >> 12, 0, 0x1000, 12);
    } break;
    case 0x06: {
      int64_t x[3], y[3]; for (int i = 0; i < 3; i++) x[i] = s16(d[12 + i]), y[i] = s16(d[12 + i] >> 16);
      mac0(x[0] * y[1] + x[1] * y[2] + x[2] * y[0] - x[0] * y[2] - x[1] * y[0] - x[2] * y[1]); } break;
    case 0x0c: {
      int64_t a = m(0, 0, 0), b = m(0, 1, 1), e = m(0, 2, 2), i1 = ir(1), i2 = ir(2), i3 = ir(3);
      set(1, b * i3 - e * i2, sh, lm); set(2, e * i1 - a * i3, sh, lm); set(3, a * i2 - b * i1, sh, lm); } break;
    case 0x10: for (int n = 0; n < 3; n++) in[n] = (int64_t)(d[6] >> 8 * n & 255) << 16; fogged(); break;
    case 0x2a: for (int i = 0; i < 3; i++) { for (int n = 0; n < 3; n++) in[n] = (int64_t)(d[20] >> 8 * n & 255) << 16; fogged(); } break;
    case 0x11: for (int n = 0; n < 3; n++) in[n] = (int64_t)ir(n + 1) * 4096; fogged(); break;
    case 0x29: colour(); fogged(); break;
    case 0x14: light(); colour(); fogged(); break;
    case 0x1c: light(); colour(); for (int n = 0; n < 3; n++) set(n + 1, mac(n + 1, in[n]), sh, lm); push(); break;
    case 0x13: case 0x16: case 0x1b: case 0x3f: case 0x1e: case 0x20:
      for (int i = 0; i < (fn == 0x16 || fn == 0x3f || fn == 0x20 ? 3 : 1); i++) {
        int64_t v[3], z[3] = {0, 0, 0}; V(i, v); vec(z, 1, v[0], v[1], v[2], sh, lm); light();
        if (fn == 0x13 || fn == 0x16) { colour(); fogged(); continue; }
        if (fn == 0x1b || fn == 0x3f) { colour(); for (int n = 0; n < 3; n++) set(n + 1, mac(n + 1, in[n]), sh, lm); }
        push();
      } break;
    case 0x12: {
      int k = op >> 17 & 3, vs = op >> 15 & 3, tx = op >> 13 & 3; int64_t v[3], a[3][3];
      if (vs == 3) for (int n = 0; n < 3; n++) v[n] = ir(n + 1); else V(vs, v);
      if (tx != 3) t3(5 + 8 * tx, t);
      for (int n = 0; n < 3; n++) for (int e = 0; e < 3; e++) a[n][e] = k < 3 ? m(k, n, e) : n == 1 ? m(0, 0, 2) : m(0, 1, 1);
      if (k == 3) { a[0][1] = (d[6] & 255) << 4; a[0][0] = -a[0][1]; a[0][2] = ir(0); }
      for (int n = 0; n < 3; n++) {
        if (tx != 2) { set(n + 1, mac(n + 1, mac(n + 1, mac(n + 1, t[n] * 4096 + a[n][0] * v[0]) + a[n][1] * v[1]) + a[n][2] * v[2]), sh, lm); continue; }
        lim((int32_t)(mac(n + 1, t[n] * 4096 + a[n][0] * v[0]) >> sh), -0x8000, 0x7fff, 24 - n);
        set(n + 1, mac(n + 1, mac(n + 1, a[n][1] * v[1]) + a[n][2] * v[2]), sh, lm);
      } } break;
    case 0x28: for (int n = 1; n < 4; n++) set(n, (int64_t)ir(n) * ir(n), sh, lm); break;
    case 0x2d: case 0x2e: {
      int64_t v = (int64_t)s16(c[fn - 0x2d + 29]) * ((fn == 0x2e ? d[16] : 0) + d[17] + d[18] + d[19]);
      mac0(v); d[7] = (uint32_t)lim((int32_t)(v >> 12), 0, 0xffff, 18); } break;
    case 0x3d: case 0x3e: for (int n = 1; n < 4; n++)
      set(n, mac(n, (fn == 0x3e ? (int64_t)(int32_t)d[24 + n] << sh : 0) + (int64_t)ir(0) * ir(n)), sh, lm); push(); break;
    }
  }
  void write(int n, uint32_t v) {
    if (n >= 32) {
      n -= 32; bool s = n == 4 || n == 12 || n == 20 || n == 26 || n == 27 || n == 29 || n == 30;
      c[n] = n == 31 ? v & 0x7ffff000 : s ? (uint32_t)s16(v) : v; return;
    }
    switch (n) {
    case 1: case 3: case 5: case 8: case 9: case 10: case 11: d[n] = (uint32_t)s16(v); break;
    case 7: case 16: case 17: case 18: case 19: d[n] = v & 0xffff; break;
    case 15: d[12] = d[13]; d[13] = d[14]; d[14] = v; break;
    case 28: for (int k = 0; k < 3; k++) d[9 + k] = (v >> 5 * k & 31) << 7; break;
    case 29: case 31: break;
    default: d[n] = v;
    }
  }
  uint32_t read(int n) {
    if (n == 63) return c[31] | (c[31] & 0x7f87e000 ? 1u << 31 : 0);
    if (n >= 32) return c[n - 32];
    if (n == 15) return d[14];
    if (n >= 8 && n < 12) return (uint32_t)s16(d[n]);
    if (n == 28 || n == 29) { uint32_t v = 0; for (int k = 0; k < 3; k++) v |= (uint32_t)clamp(ir(k + 1) >> 7, 0, 31) << 5 * k; return v; }
    if (n == 31) { uint32_t v = (int32_t)d[30] < 0 ? ~d[30] : d[30]; return v ? (uint32_t)__builtin_clz(v) : 32; }
    return d[n];
  }
};
