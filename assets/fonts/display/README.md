# Poster typefaces

Used for the poster moments: the big date on the lock screen, the Calendar
card and the Dashboard date card, the Weather view, headline readings
(gauges, battery, processor) and the tracked capitals that label sections.
Everyday UI text is Inter (installed by `install.sh`). See
`core/Typefaces.qml` for which face goes where.

| File | Family | Source |
| --- | --- | --- |
| `BebasNeue-Regular.ttf` | Bebas Neue | google/fonts `ofl/bebasneue` |
| `Montserrat-Bold.ttf`, `Montserrat-SemiBold.ttf` | Montserrat | JulietaUla/Montserrat `fonts/ttf` |
| `Jost-Regular.ttf`, `Jost-Medium.ttf` | Jost | google/fonts `ofl/jost`, static instances of `Jost[wght].ttf` |

All three are licensed under the SIL Open Font License 1.1 (`OFL-*.txt`) and
declare no Reserved Font Name. The files are subset to Latin, Latin Extended
and general punctuation, with hinting removed, to keep the repository small.

The shell loads them with `FontLoader` (`core/Typefaces.qml`). The installer
also links this folder into `~/.local/share/fonts/zenith` so Hyprlock can
use them through fontconfig.
