#!/usr/bin/env python3
"""Render Minimal's event sounds into assets/sounds/.

A small instrument set rather than beeps: a soft marimba-like mallet, a
glassy bell and a gliding glass tone, all in one key (D major pentatonic),
so any two sounds that meet still agree. Each note starts with a rounded
attack (nothing clicks) and dies away naturally; a short, dark room reverb
gives them air, and a gentle low-pass keeps the top soft. Sounds that mean
"arrived/started/on" rise, their partners fall.

Every file is 32 kHz mono 16-bit WAV (pw-play, paplay and aplay all read it
without a decoder). Each is normalised to the same quiet peak (about
-13 dBFS, a little lower for the volume tick, a little higher for the two
urgent ones), because they play over whatever you are listening to;
Settings → Sounds sets their level on top.

The set is generated, so it is ours to ship (no sound theme licence), and
`python3 tools/render-sounds.py` rebuilds it byte for byte (the noise in
the clicks uses fixed seeds). Standard library only.

Lock, unlock and the screenshot are tactile instead of tonal: a latch
closing and opening, and a two-curtain camera shutter, built from felt
knocks (a low tone whose pitch drops as it is struck) and resonant clicks
(a noise burst rung through a band-pass, like a small metal part).
"""
import math
import random
import struct
import wave
from pathlib import Path

RATE = 32000
PEAK = 0.22  # about -13 dBFS
OUT = Path(__file__).resolve().parent.parent / "assets/sounds"

# D major pentatonic.
D4, E4, FS4, A4, B4 = 293.66, 329.63, 369.99, 440.0, 493.88
D5, E5, FS5, A5, B5 = 587.33, 659.25, 739.99, 880.0, 987.77
D6, E6 = 1174.66, 1318.51

# Partials as (frequency ratio, level, decay scale).
MALLET = ((1.0, 1.0, 1.0), (3.93, 0.20, 0.22), (9.2, 0.05, 0.08))
BELL = ((1.0, 1.0, 1.0), (2.0, 0.22, 0.55), (2.76, 0.16, 0.42), (5.4, 0.05, 0.2))
WOOD = ((1.0, 1.0, 1.0), (2.45, 0.18, 0.35))


def onset(local, attack):
    """A raised-cosine fade-in: no click at the start of a note."""
    if local >= attack:
        return 1.0
    return 0.5 - 0.5 * math.cos(math.pi * local / attack)


def struck(freq, start, level=1.0, decay=0.32, partials=MALLET, attack=0.004):
    """A struck note (mallet, bell, wood): each partial dies away at its own
    rate, the high ones first, as on a real bar."""
    length = decay * 9  # about -78 dB: nothing is cut off audibly

    def voice(t):
        local = t - start
        if local < 0 or local > length:
            return 0.0
        rise = onset(local, attack)
        value = 0.0
        for ratio, weight, scale in partials:
            value += weight * math.exp(-local / (decay * scale)) * math.sin(2 * math.pi * freq * ratio * local)
        return level * rise * value
    return voice


def glide(freq, to, start, length, level=1.0, attack=0.012):
    """A glass tone that bends smoothly (on a musical, exponential curve)
    from one pitch to another, then rings out."""
    ring = length * 8  # rings out to about -60 dB before it stops

    def voice(t):
        local = t - start
        if local < 0 or local > ring:
            return 0.0
        # Phase of an exponential sweep that settles on `to` after `length`.
        if local < length:
            k = math.log(to / freq) / length
            phase = 2 * math.pi * freq * (math.exp(k * local) - 1) / k
        else:
            k = math.log(to / freq) / length
            phase = 2 * math.pi * (freq * (math.exp(k * length) - 1) / k + to * (local - length))
        envelope = onset(local, attack) * math.exp(-local / (length * 0.9))
        return level * envelope * (math.sin(phase) + 0.12 * math.sin(2 * phase))
    return voice


def pad(freq, start, length, level=1.0):
    """A soft, slightly detuned sustained tone under the login chime."""
    def voice(t):
        local = t - start
        if local < 0 or local > length:
            return 0.0
        envelope = onset(local, 0.09) * math.exp(-2.2 * local / length)
        envelope *= min(1.0, (length - local) / (0.3 * length))
        value = sum(math.sin(2 * math.pi * freq * detune * local) for detune in (0.997, 1.0, 1.003))
        return level * envelope * value / 3
    return voice


def knock(freq, start, level=1.0, decay=0.04, drop=0.6):
    """A felt-damped body knock (the "thock" of a latch or a key): a low
    tone whose pitch falls quickly onto `freq` as it is struck, dying away
    fast like a padded surface."""
    length = decay * 10

    def voice(t):
        local = t - start
        if local < 0 or local > length:
            return 0.0
        # The pitch starts `drop` above and settles within ~10 ms; this is
        # the phase of that bend, integrated in closed form.
        phase = 2 * math.pi * freq * (local + drop * 0.008 * (1 - math.exp(-local / 0.008)))
        envelope = onset(local, 0.0012) * math.exp(-local / decay)
        # Overtones carry the knock on small laptop speakers, which play
        # little below ~200 Hz.
        return level * envelope * (math.sin(phase) + 0.35 * math.sin(2 * phase) + 0.12 * math.sin(3 * phase))
    return voice


def click(start, length, center, q=2.0, level=1.0, seed=5):
    """A short resonant click: a noise burst through a band-pass at
    `center` Hz, so it rings like a small part (a latch tongue, a shutter
    leaf) instead of hissing."""
    rng = random.Random(seed)
    count = int(length * RATE) + 2
    w0 = 2 * math.pi * center / RATE
    alpha = math.sin(w0) / (2 * q)
    a0 = 1 + alpha
    b0, b2 = alpha / a0, -alpha / a0
    a1, a2 = -2 * math.cos(w0) / a0, (1 - alpha) / a0
    x1 = x2 = y1 = y2 = 0.0
    out = []
    for i in range(count):
        local = i / RATE
        # The burst itself is very short; the band-pass rings on after it.
        x = rng.uniform(-1, 1) * onset(local, 0.0008) * math.exp(-local / (length * 0.18))
        y = b0 * x + b2 * x2 - a1 * y1 - a2 * y2
        x2, x1, y2, y1 = x1, x, y1, y
        out.append(y)
    top = max(abs(v) for v in out) or 1.0
    out = [v / top for v in out]

    def voice(t):
        local = t - start
        if local < 0 or local >= length:
            return 0.0
        # Fade the ring out over the last third (it never stops on a step).
        tail = min(1.0, (length - local) / (length / 3))
        return level * out[int(local * RATE)] * tail
    return voice


def reverb(dry, wet):
    """A small, dark room (Schroeder: four damped combs, two all-passes)."""
    if wet <= 0:
        return dry
    n = len(dry)
    rooms = [0.0] * n
    for delay_ms, feedback in ((29.7, 0.70), (37.1, 0.68), (41.1, 0.66), (43.7, 0.64)):
        delay = int(delay_ms * RATE / 1000)
        line = [0.0] * delay
        damp, index = 0.0, 0
        for i in range(n):
            out = line[index]
            damp += 0.45 * (out - damp)  # darker with each echo
            line[index] = dry[i] + feedback * damp
            index = (index + 1) % delay
            rooms[i] += out / 4
    for delay_ms, gain in ((5.0, 0.7), (1.7, 0.7)):
        delay = int(delay_ms * RATE / 1000)
        line = [0.0] * delay
        index = 0
        for i in range(n):
            buffered = line[index]
            value = rooms[i] + gain * buffered
            line[index] = value
            rooms[i] = buffered - gain * value
            index = (index + 1) % delay
    return [d + wet * r for d, r in zip(dry, rooms)]


def render(name, voices, wet=0.16, gain=1.0, longest=2.4):
    """Mix, add the room, soften, then end the file where the sound has
    died away (below -50 dB of its peak) with a short fade, so no note is
    cut off and no file carries silence."""
    total = int(longest * RATE)
    signal = [sum(voice(i / RATE) for voice in voices) for i in range(total)]
    signal = reverb(signal, wet)
    # Gentle low-pass (about 6.5 kHz): soft on the ears, no sizzle.
    smooth, softened = 0.0, []
    alpha = 1 - math.exp(-2 * math.pi * 6500 / RATE)
    for value in signal:
        smooth += alpha * (value - smooth)
        softened.append(smooth)
    peak = max(abs(v) for v in softened) or 1.0
    floor = peak * 10 ** (-50 / 20)
    end = max(i for i, v in enumerate(softened) if abs(v) > floor)
    end = min(total, end + int(0.02 * RATE))
    softened = softened[:end]
    # A raised-cosine fade over the last 60 ms ends the file at exactly zero.
    fade = min(end, int(0.06 * RATE))
    for i in range(end - fade, end):
        softened[i] *= 0.5 + 0.5 * math.cos(math.pi * (i - (end - fade)) / fade)
    softened[-1] = 0.0
    scale = PEAK * gain / peak
    frames = bytearray()
    for value in softened:
        frames += struct.pack("<h", int(round(max(-1.0, min(1.0, value * scale)) * 32767)))
    with wave.open(str(OUT / f"{name}.wav"), "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(bytes(frames))


SOUNDS = {
    # A soft two-note droplet, rising.
    "notification": dict(voices=[struck(A5, 0, 0.8, 0.11), struck(D6, 0.075, 0.62, 0.14)]),
    # The urgent one: three bell notes, clear but round.
    "critical": dict(gain=1.12, voices=[
        struck(D6, 0, 0.8, 0.13, BELL), struck(A5, 0.13, 0.75, 0.13, BELL), struck(D6, 0.26, 0.8, 0.2, BELL)]),
    # Volume keys: one tiny wooden tick at the new level.
    "volume": dict(wet=0.05, gain=0.6, voices=[struck(E6, 0, 1.0, 0.025, WOOD, attack=0.002)]),
    # Power arrives: a glass glide up a fifth, with a little sparkle on top.
    "charger-in": dict(voices=[glide(A4, E5, 0, 0.16), struck(E6, 0.15, 0.16, 0.1)]),
    # Power leaves: the same glide, down.
    "charger-out": dict(voices=[glide(E5, A4, 0, 0.16)]),
    # A gentle falling third: worth a look.
    "battery-low": dict(voices=[struck(FS5, 0, 0.8, 0.12), struck(D5, 0.16, 0.8, 0.17)]),
    # Three falling notes over a low bell: plug in soon.
    "battery-critical": dict(gain=1.12, voices=[
        struck(A5, 0, 0.8, 0.12), struck(FS5, 0.14, 0.8, 0.12), struck(D5, 0.28, 0.85, 0.2),
        struck(D4, 0.28, 0.35, 0.24, BELL)]),
    # Devices: a quick mallet fifth, up when one arrives, down when it goes.
    "device-in": dict(voices=[struck(D5, 0, 0.75, 0.09), struck(A5, 0.08, 0.75, 0.12)]),
    "device-out": dict(voices=[struck(A5, 0, 0.75, 0.09), struck(D5, 0.08, 0.75, 0.12)]),
    # A camera shutter, softly: the first curtain (a leaf ringing over a low
    # body thump), then the second one a beat later, a little lighter.
    "shutter": dict(wet=0.05, voices=[
        click(0, 0.035, 2300, 1.4, 0.75, seed=3), click(0.001, 0.03, 5000, 7.0, 0.22, seed=4),
        knock(A4 / 2, 0, 0.5, 0.011, 0.9),
        click(0.088, 0.04, 1900, 1.4, 0.6, seed=11), click(0.089, 0.032, 4400, 7.0, 0.18, seed=12),
        knock(FS4 / 2, 0.088, 0.4, 0.012, 0.9)]),
    # Recording: bells, so they never pass for a device or a notification.
    "record-start": dict(voices=[struck(D5, 0, 0.7, 0.12, BELL), struck(A5, 0.1, 0.75, 0.16, BELL)]),
    "record-stop": dict(voices=[struck(A5, 0, 0.7, 0.12, BELL), struck(D5, 0.1, 0.75, 0.16, BELL)]),
    # Something did not work: a low, muted double knock, never a buzz.
    "error": dict(wet=0.1, voices=[struck(E4, 0, 0.9, 0.06, WOOD), struck(D4, 0.12, 0.9, 0.08, WOOD)]),
    # Lock: a latch closing, "tk-thock": a small high catch, then a soft,
    # deep padded knock as it seats. Falls, like every "off" sound.
    "lock": dict(wet=0.08, voices=[
        click(0, 0.025, 3300, 4.0, 0.28, seed=21), knock(A4, 0, 0.22, 0.014, 0.4),
        knock(A4 / 2, 0.055, 1.0, 0.03, 0.7), click(0.055, 0.03, 1100, 2.0, 0.42, seed=22)]),
    # Unlock: the latch opening, "thock-tk": a lighter knock, a brighter
    # catch above it, and a faint shimmer as it lets go. Rises.
    "unlock": dict(wet=0.1, voices=[
        knock(D4, 0, 0.8, 0.028, 0.6), click(0, 0.028, 1500, 2.0, 0.35, seed=31),
        click(0.06, 0.025, 3700, 4.0, 0.3, seed=32), knock(D5, 0.06, 0.3, 0.02, 0.35),
        struck(A5 * 2, 0.07, 0.06, 0.06, BELL)]),
    # Login: a warm rising arpeggio over a soft chord, the room a little bigger.
    "login": dict(wet=0.22, voices=[
        pad(D4, 0, 1.5, 0.35), pad(A4, 0.05, 1.4, 0.25),
        struck(D5, 0, 0.6, 0.2), struck(FS5, 0.11, 0.6, 0.2), struck(A5, 0.22, 0.6, 0.24),
        struck(D6, 0.34, 0.55, 0.3, BELL), struck(E6, 0.5, 0.25, 0.28, BELL)]),
}


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for name, spec in SOUNDS.items():
        render(name, spec["voices"], spec.get("wet", 0.16), spec.get("gain", 1.0))
        print(f"{name}.wav {(OUT / f'{name}.wav').stat().st_size // 1024} KB")


if __name__ == "__main__":
    main()
