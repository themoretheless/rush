// Exercise a streaming wrapper on a thread where SIGALRM is normally
// delivered. Verify that a signal already blocked on entry stays blocked.
#pragma once
#include "harness.h"
#include <signal.h>
#include <sys/time.h>

typedef struct {
  struct sigaction action;
  sigset_t mask;
} Alarm;
static volatile sig_atomic_t delivered;
static void tick(int sig) {
  (void)sig;
  delivered++;
  // Force the handler to use the floating point registers.
  __asm__ volatile("fmov d0, xzr" ::: "v0");
}

static void start_alarm(Alarm *save) {
  struct sigaction act = {.sa_handler = tick, .sa_flags = SA_RESTART};
  sigemptyset(&act.sa_mask);
  CHECK(!sigaction(SIGALRM, &act, &save->action), "install handler");
  sigset_t mask;
  sigemptyset(&mask);
  sigaddset(&mask, SIGUSR1);
  CHECK(!pthread_sigmask(SIG_SETMASK, &mask, &save->mask), "set mask");
  delivered = 0;
  struct itimerval timer = {{0, 20}, {0, 20}};
  CHECK(!setitimer(ITIMER_REAL, &timer, NULL), "setitimer");
}

static void stop_alarm(Alarm *save) {
  struct itimerval off = {{0, 0}, {0, 0}};
  CHECK(!setitimer(ITIMER_REAL, &off, NULL), "stop timer");
  sigset_t after;
  CHECK(!pthread_sigmask(SIG_SETMASK, NULL, &after), "get mask");
  CHECK(sigismember(&after, SIGUSR1) && !sigismember(&after, SIGALRM), "signal mask changed");
  CHECK(delivered > 0, "no interrupts delivered");
  // Drop any alarm already pending before restoring the default action.
  signal(SIGALRM, SIG_IGN);
  CHECK(!sigaction(SIGALRM, &save->action, NULL), "restore handler");
  CHECK(!pthread_sigmask(SIG_SETMASK, &save->mask, NULL), "restore mask");
}
