# shellcheck shell=bash disable=SC2034 # read by tests/smoke/run.sh
# Idle-cost budget for the real shell (tests/smoke/run.sh), measured at rest
# on a GPU-less CI runner with software rendering, which is slower than any
# real laptop. A change that pushes past one of these is a regression to
# explain or fix, not a number to bump casually.
STARTUP_MAX_SECONDS=10     # launch to answering IPC
SHELL_CPU_MAX=10           # % of one core, averaged over a minute at rest
SHELL_MEMORY_MAX_MB=300    # QuickShell RSS after the page pass
SESSION_CPU_MAX=20         # managed session stack, % of one core
SESSION_MEMORY_MAX_MB=500  # PSS: shell/helpers, compositor and core daemons
# The whole-host /proc/stat counter includes unrelated logins, threads and
# CI daemons; budget only processes owned by the test user instead. The host
# number is still emitted by perf-snapshot.sh as an upper-bound diagnostic.
SESSION_TASKS_MAX=50       # new surviving processes/min owned by the test user
SHELL_HELPERS_MAX=8        # child processes of the shell at rest
