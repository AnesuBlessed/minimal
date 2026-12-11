# shellcheck shell=bash disable=SC2034 # read by tests/smoke/run.sh
# Idle-cost budget for the real shell (tests/smoke/run.sh), measured at rest
# on a GPU-less CI runner with software rendering, which is slower than any
# real laptop. A change that pushes past one of these is a regression to
# explain or fix, not a number to bump casually.
STARTUP_MAX_SECONDS=10     # launch to answering IPC
SHELL_CPU_MAX=10           # % of one core, averaged over 20 s at rest
SHELL_MEMORY_MAX_MB=300    # resident memory after opening every page
NEW_PROCESSES_MAX=50       # per minute at rest, whole container
SHELL_HELPERS_MAX=8        # child processes of the shell at rest
