// A table of costs: every kernel next to the best other implementation on the machine.
// Cycles of a performance core per element, the fewest of many rounds, for arrays that
// lie in L1 (32 KiB together), L2 (2 MiB) and memory (256 MiB).
#pragma once
#include "harness.h"

static double budget = 0.03;

// Cycles per element of code that works on n elements
#define PER(n, code) ({ Cost per_; long reps_ = 200000 / (n) + 1; MEASURE(per_, budget, reps_, code); per_.cycles / (double)(n); })

static void cell(double cycles) { if (cycles > 1e100) printf("%9s", "-"); else printf("%9.*f", cycles < 0.1 ? 4 : cycles < 10 ? 3 : 1, cycles); }

// row("name", "alternative", bytes per element of all arrays, count n; own; other)
#define ROW(name, other_name, bytes, own, other) do { \
  static const long sizes[] = {32l << 10, 2l << 20, 256l << 20}; \
  printf("%-22s", name); \
  double o_[3]; \
  for (int s_ = 0; s_ < 3; s_++) { long n = sizes[s_] / (bytes); if (s_ == 2 && skip_memory) { o_[s_] = 1e300; cell(1e300); continue; } cell(PER(n, own)); fflush(stdout); o_[s_] = PER(n, other); } \
  printf("  | %-22s", other_name); \
  for (int s_ = 0; s_ < 3; s_++) cell(o_[s_]); \
  puts(""); fflush(stdout); } while (0)

static bool skip_memory;
static u8 *big;                          // 3 arrays of 256 MiB would be too much: they share one

static void *part(int i, size_t each) { return big + i * ((each + 3 * PAGE) / PAGE * PAGE) + i * 1024; }

static void head(const char *title) { printf("\n%-22s%9s%9s%9s  | %-22s%9s%9s%9s\n", title, "L1", "L2", "memory", "", "L1", "L2", "memory"); }
