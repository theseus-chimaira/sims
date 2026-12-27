#!/usr/bin/env python3
"""Compile the real sleep calibration with deterministic host sleep timing."""
import pathlib
import subprocess
import sys
import tempfile

source = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).with_name('sim_timer.c')).read_text()
start = source.index('#define sleep1Samples')
end = source.index('\n#if defined(MS_MIN_GRANULARITY)', source.index('return sim_os_sleep_min_ms;', start))
calibration = source[start:end]
harness = r'''
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
typedef uint32_t uint32;
#define PRIORITY_ABOVE_NORMAL 1
#define PRIORITY_NORMAL 0
static uint32 sim_os_sleep_min_ms, sim_os_sleep_inc_ms;
static uint32 elapsed, tick;
#if defined(MS_MIN_GRANULARITY)
static uint32 real_sim_os_sleep_min_ms, real_sim_os_sleep_inc_ms;
#define real_sim_idle_ms_sleep sim_idle_ms_sleep
#endif
static void sim_os_set_thread_priority(int p) { (void)p; }
static uint32 sim_idle_ms_sleep(unsigned int ms) {
    uint32 actual = tick ? ((ms + tick - 1) / tick) * tick : 0;
    elapsed += actual;
    return actual;
}
'''
harness += calibration
harness += r'''
int main(int argc, char **argv) {
    tick = (uint32)atoi(argv[1]);
    _compute_minimum_sleep();
    printf("tick=%u min=%u increment=%u elapsed=%u ms\n",
           tick, sim_os_sleep_min_ms, sim_os_sleep_inc_ms, elapsed);
    if (sim_os_sleep_min_ms != tick || sim_os_sleep_inc_ms != tick)
        return 1;
    #if defined(MS_MIN_GRANULARITY)
    if (real_sim_os_sleep_min_ms != tick || real_sim_os_sleep_inc_ms != tick)
        return 1;
#endif
    if (elapsed > 1000 * (argc > 2 ? 2 : 1)) {
        fprintf(stderr, "FAIL: calibration exceeds 1 second on a coarse clock\n");
        return 1;
    }
    return 0;
}
'''
with tempfile.TemporaryDirectory() as directory:
    c = pathlib.Path(directory) / 'calibration.c'
    exe = pathlib.Path(directory) / 'calibration'
    c.write_text(harness)
    failed = False
    for flags in ([], ['-DMS_MIN_GRANULARITY=20']):
        subprocess.run(['cc', '-Wall', '-Wextra', '-Werror', *flags, str(c), '-o', str(exe)], check=True)
        for tick in (0, 1, 10, 16, 20):
            args = [str(exe), str(tick)] + (['extra-sampling'] if flags else [])
            failed |= subprocess.run(args, timeout=5).returncode != 0
    sys.exit(int(failed))
