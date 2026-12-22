// POSIX names Horizon's newlib lacks, for the Switch build of the runtime, Starlet and the
// frontend (forced into every source by switch-toolchain.cmake).
#pragma once
#include <time.h>
#include <signal.h>

// CPU clocks, with newlib's numbers (it defines them only under _POSIX_CPUTIME and
// _POSIX_THREAD_CPUTIME). libnx answers CLOCK_REALTIME and CLOCK_MONOTONIC alone; nx_posix.cpp
// wraps clock_gettime to answer these two from the kernel's thread tick counts. They must stay
// apart from CLOCK_MONOTONIC (4), which every timed wait and the runtime's clock read.
#ifndef CLOCK_PROCESS_CPUTIME_ID
#define CLOCK_PROCESS_CPUTIME_ID 2
#endif
#ifndef CLOCK_THREAD_CPUTIME_ID
#define CLOCK_THREAD_CPUTIME_ID 3
#endif
#if CLOCK_THREAD_CPUTIME_ID == CLOCK_MONOTONIC || CLOCK_PROCESS_CPUTIME_ID == CLOCK_MONOTONIC || \
    CLOCK_THREAD_CPUTIME_ID == CLOCK_REALTIME || CLOCK_PROCESS_CPUTIME_ID == CLOCK_REALTIME
#error "CPU clocks must not alias the wall clocks"
#endif
#ifndef SA_RESTART
#define SA_RESTART 0
#endif
