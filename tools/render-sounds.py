#!/usr/bin/env python3
"""Render Minimal's event sounds into assets/sounds/.

An original family of soft electric keys, felt taps and glass overtones.
The login chord introduces the suspended ninth used in lighter cues.
Arrivals rise and departures fall. Alerts repeat a lower, drier figure.

Every file is 32 kHz mono 16-bit WAV (pw-play, paplay and aplay all read it
without a decoder). Each is normalised to the same quiet peak (about
-13 dBFS, a little lower for the volume tick, a little higher for the two
urgent ones), because they play over whatever you are listening to;
Settings → Sounds sets their level on top.

The set is generated, so it is ours to ship (no sound theme licence), and
`python3 tools/render-sounds.py` rebuilds it byte for byte (the noise in
the clicks uses fixed seeds). Standard library only.

Short latch, record and shutter transients give physical actions a
recognizable attack even at low volume.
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


# A slightly wide fundamental, a short tine and a very quiet upper octave.
# Only the attack is bright. The tail stays soft on laptop speakers.
KEY = ((1.0, 0.85, 1.0), (1.003, 0.22, 0.85), (2.0, 0.15, 0.52),
       (3.01, 0.08, 0.28), (5.96, 0.027, 0.12))


def key(freq, start, level=1.0, decay=0.14):
    return struck(freq, start, level, decay, KEY, attack=0.009)


SOUNDS = {
    "notification": dict(wet=0.19, voices=[
        key(B4, 0, 0.86, 0.105), key(FS5, 0.062, 0.6, 0.16), key(E5, 0.148, 0.36, 0.13)]),
    "critical": dict(gain=1.1, wet=0.11, voices=[
        key(E5, 0, 1, 0.08), key(E5, 0.13, 0.9, 0.08), key(B4, 0.265, 1, 0.19),
        key(E4, 0.265, 0.44)]),
    "volume": dict(wet=0.025, gain=0.48, voices=[
        key(A5, 0, 0.8, 0.019), knock(E5, 0, 0.26, 0.012, 0.28)]),
    "charger-in": dict(voices=[
        glide(D4, FS4, 0, 0.092, 0.44), key(A4, 0.046), key(E5, 0.134, 0.72, 0.18)]),
    "charger-out": dict(voices=[
        key(E5, 0, 0.8, 0.09), key(A4, 0.074), glide(FS4, D4, 0.11, 0.116, 0.54)]),
    "battery-low": dict(voices=[
        key(B4, 0, 0.94), key(FS4, 0.154, 0.94, 0.185), key(B4 / 2, 0.155, 0.4)]),
    "battery-critical": dict(gain=1.12, wet=0.09, voices=[
        key(B4, 0, 1, 0.09), key(FS4, 0.125, 1, 0.095), key(B4, 0.34, 1, 0.09),
        key(D4, 0.465, 1, 0.15), key(FS4, 0.47, 0.4)]),
    "device-in": dict(wet=0.12, voices=[
        knock(A4, 0, 0.33, 0.025), key(FS4, 0), key(B4, 0.07, 0.84), key(A5, 0.1, 0.19)]),
    "device-out": dict(wet=0.12, voices=[
        key(B4, 0), key(FS4, 0.084, 0.9), knock(A4, 0.084, 0.36, 0.025)]),
    "shutter": dict(wet=0.04, voices=[
        click(0, 0.035, 2040, 1.6, 0.66, seed=3), knock(D4, 0, 0.6, 0.013, 0.76),
        click(0.069, 0.04, 1550, 1.5, 0.56, seed=11), knock(B4 / 2, 0.069, 0.5, 0.018),
        key(FS5, 0.077, 0.12, 0.048)]),
    "record-start": dict(voices=[
        knock(D4, 0, 0.32, 0.021), key(A4, 0, 0.8, 0.07), key(D5, 0.108, 1, 0.155),
        key(FS5, 0.115, 0.42)]),
    "record-stop": dict(voices=[
        key(D5, 0, 0.8, 0.09), key(FS5, 0, 0.3), key(A4, 0.108, 1, 0.108),
        knock(D4, 0.108, 0.42, 0.022)]),
    "error": dict(wet=0.07, voices=[
        struck(FS4, 0, 0.75, 0.056, WOOD), key(E4, 0.097, 1, 0.105),
        knock(B4 / 2, 0.097, 0.35, 0.046)]),
    "lock": dict(wet=0.075, voices=[
        click(0, 0.02, 2400, 3, 0.24, seed=21), key(FS4, 0, 0.45, 0.052),
        knock(A4 / 2, 0.058, 1, 0.034, 0.66), key(D4, 0.058, 0.5, 0.076)]),
    "unlock": dict(wet=0.15, voices=[
        knock(A4 / 2, 0, 0.74, 0.028), click(0.046, 0.022, 2800, 3, 0.18, seed=31),
        key(D4, 0, 0.52, 0.093), key(FS4, 0.055, 0.66), key(E5, 0.117, 0.41, 0.17)]),
    "login": dict(wet=0.24, voices=[
        pad(D4 / 2, 0, 1.58, 0.34), pad(A4 / 2, 0.028, 1.45, 0.28),
        key(FS4, 0, 0.65, 0.28), key(B4, 0.124, 0.53, 0.23),
        key(A4, 0.272, 0.54, 0.32), key(E5, 0.41, 0.5, 0.31),
        pad(D5, 0.424, 1.17, 0.18), key(A5, 0.47, 0.13, 0.23)]),
}


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for name, spec in SOUNDS.items():
        render(name, spec["voices"], spec.get("wet", 0.16), spec.get("gain", 1.0))
        print(f"{name}.wav {(OUT / f'{name}.wav').stat().st_size // 1024} KB")


if __name__ == "__main__":
    main()
