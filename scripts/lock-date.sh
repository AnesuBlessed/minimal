#!/bin/sh
# lock-date.sh — medium-weight date for hyprlock (Pango markup).
# Keeps the date on Noto Sans and slightly heavier than body text so it reads
# like the reference without needing the removed Zenith Display family.
printf '<span weight="medium">%s</span>' "$(date '+%A, %-d %B')"
