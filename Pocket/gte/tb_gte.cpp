// Replays GTE register states recorded on a console through the GTE module alone.
// usage: Vgte LOG [max failures printed per command]
//        Vgte random N: N random commands and register moves in a row, against model.h
// LOG: "> r[n] = 0x…" (64 inputs), "GTE 0xNN NAME (sf=, lm=, tx=, vx=, mx=)", "< r[n] = 0x…" (64 results)
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include "Vgte.h"
#include "verilated.h"
#include "model.h"
static Vgte *t;
static uint64_t clk = 0;
static void tick() { t->eval(); t->m_clock = 1; t->eval(); t->m_clock = 0; t->eval(); clk++; }
static void idle() {
  for (int i = 0; t->running; i++) { if (i > 2000) { puts("FAIL: GTE never finishes"); exit(1); } tick(); }
}
static void write(int n, uint32_t v) {
  idle(); t->rt_data = v; t->rd = n & 31; (n < 32 ? t->MTC2 : t->CTC2) = 1; tick(); t->MTC2 = t->CTC2 = 0; idle();
}
static uint32_t read(int n) {
  idle(); t->rd = n & 31; (n < 32 ? t->MFC2 : t->CFC2) = 1; tick(); t->MFC2 = t->CFC2 = 0; idle(); return t->dout;
}
#ifdef SHARED
static bool start(int, int v) { t->CMD = v; return true; } // the module decodes op itself
#else
static bool start(int c, int v) {
  switch (c) {
  case 0x01: t->RTPS = v; break; case 0x06: t->NCLIP = v; break; case 0x0c: t->OP = v; break;
  case 0x10: t->DPCS = v; break; case 0x11: t->INTPL = v; break; case 0x12: t->MVMVA = v; break;
  case 0x13: t->NCDS = v; break; case 0x16: t->NCDT = v; break; case 0x1b: t->NCCS = v; break;
  case 0x1c: t->CC = v; break; case 0x1e: t->NCS = v; break; case 0x20: t->NCT = v; break;
  case 0x28: t->SQR = v; break; case 0x2a: t->DPCT = v; break; case 0x2d: t->AVSZ3 = v; break;
  case 0x2e: t->AVSZ4 = v; break; case 0x30: t->RTPT = v; break; case 0x3d: t->GPF = v; break;
  case 0x3e: t->GPL = v; break; case 0x3f: t->NCCT = v; break;
#ifdef HAVE_CDP
  case 0x14: t->CDP = v; break; case 0x29: t->DCPL = v; break;
#endif
  default: return false;
  }
  return true;
}
#endif
struct Stat { int tests = 0, bad = 0, regs[64] = {}; uint64_t clocks = 0; };
static uint32_t rnd() { static uint32_t x = 0x2545f491; x ^= x << 13; x ^= x >> 17; return x ^= x << 5; }
static uint32_t value(int mode) { // whole range, or the size that games use
  uint32_t r = rnd(), a = rnd();
  if (mode) return (uint32_t)((int32_t)(r << 19) >> 19) << 16 | ((uint32_t)((int32_t)(a << 19) >> 19) & 0xffff);
  switch (r & 7) { case 0: return 0; case 1: return 0x7fff7fff; case 2: return 0x80008000; case 3: return 0xffffffff; default: return a; }
}
static int sequence(int count) {
  static const int fn[] = {1, 6, 0xc, 0x10, 0x11, 0x12, 0x13, 0x14, 0x16, 0x1b, 0x1c, 0x1e, 0x20, 0x28, 0x29, 0x2a, 0x2d, 0x2e, 0x30, 0x3d, 0x3e, 0x3f};
  Gte g; int bad = 0;
  for (int i = 0; i < 64; i++) { uint32_t v = value(0); write(i, v); g.write(i, v); }
  for (int k = 0; k < count && bad < 10; k++) {
    int mode = k >> 10 & 1;
    for (int w = rnd() % 6; w; w--) { int r = rnd() & 63; uint32_t v = value(mode); write(r, v); g.write(r, v); }
    uint32_t op = 0x4a000000u | (rnd() & 0xfe400) | fn[rnd() % 22];
    idle(); t->op = op; start(op & 63, 1); tick(); start(op & 63, 0); g.run(op);
    for (int w = (k & 15) == 15 ? 64 : rnd() % 4, r = rnd(); w; w--, r++) {
      uint32_t a = read(r & 63), b = g.read(r & 63);
      if (a != b) { bad++; printf("  command %d, op %08x: r[%d] = %08x, model %08x\n", k, op, r & 63, a, b); }
    }
  }
  printf("GTE: %d commands in a row, %d differences from the model\n", count, bad);
  return bad != 0;
}
int main(int argc, char **argv) {
  if (argc > 2 && !strcmp(argv[1], "random")) {
    t = new Vgte; t->m_clock = 0; t->p_reset = 1; tick(); tick(); t->p_reset = 0; tick(); tick();
    return sequence(atoi(argv[2]));
  }
  FILE *f = fopen(argv[1], "r"); int show = argc > 2 ? atoi(argv[2]) : 0;
  if (!f) { puts("FAIL: no log"); return 1; }
  t = new Vgte; t->m_clock = 0; t->p_reset = 1; tick(); tick(); t->p_reset = 0; tick(); tick();
  std::map<std::string, Stat> st; Gte g; int model_bad = 0; char l[256]; uint32_t in[64], got[64] = {}; int n; uint32_t v; Stat *s = nullptr;
  std::string name; bool run = false, bad = false; int test = 0;
  while (fgets(l, sizeof l, f)) {
    int c, sf, lm, tx, vx, mx; char nm[16];
    if (l[0] == '-') s = nullptr; // a new section; the last one (0x40) holds no commands
    if (sscanf(l, "Test %d", &n) == 1) test = n;
    if (sscanf(l, "> r[%d] = 0x%x", &n, &v) == 2) in[n] = v;
    if (sscanf(l, "GTE 0x%x %15s (sf=%d, lm=%d, tx=%d, vx=%d, mx=%d)", &c, nm, &sf, &lm, &tx, &vx, &mx) == 7) {
      for (int i = 0; i < 64; i++) write(i, in[i]);
      t->op = 0x4a000000u | sf << 19 | mx << 17 | vx << 15 | tx << 13 | lm << 10 | c;
      name = nm; char key[40]; snprintf(key, sizeof key, "%02x %-5s sf=%d", c, nm, sf); s = &st[key];
      run = start(c, 1); s->tests++; bad = false;
      uint64_t t0 = clk; if (run) { tick(); start(c, 0); } idle(); s->clocks += clk - t0;
      for (int i = 0; i < 64; i++) got[i] = read(i);
      for (int i = 0; i < 64; i++) g.write(i, in[i]);
      g.run(t->op);
    }
    if (sscanf(l, "< r[%d] = 0x%x", &n, &v) == 2 && s) {
      model_bad += g.read(n) != v;
      if (!run || got[n] != v) {
        s->regs[n]++;
        if (!bad) { bad = true; s->bad++; }
        if (run && s->bad <= show) printf("  %s test %d r[%d] = %08x, console %08x (op %08x)\n", name.c_str(), test, n, got[n], v, t->op);
      }
    }
  }
  int total = 0, fails = 0;
  for (auto &p : st) {
    Stat &x = p.second; total += x.tests; fails += x.bad;
    printf("%-15s %3d tests %3d differ, %2d clocks", p.first.c_str(), x.tests, x.bad, x.tests ? (int)(x.clocks / x.tests) : 0);
    for (int i = 0; i < 64; i++) if (x.regs[i]) printf(" r%d:%d", i, x.regs[i]);
    puts("");
  }
  if (model_bad) printf("model.h: %d register values differ from the console\n", model_bad);
  printf("GTE: %d of %d console results reproduced\n", total - fails, total);
  return fails || model_bad || !total;
}
