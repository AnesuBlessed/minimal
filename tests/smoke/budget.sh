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
NEW_PROCESSES_MAX=50       # whole-host task starts per minute, including threads
SHELL_HELPERS_MAX=8        # child processes of the shell at rest
