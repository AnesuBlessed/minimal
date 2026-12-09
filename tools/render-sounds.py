#!/usr/bin/env python3
"""Render Minimal's event sounds into assets/sounds/.

Soft, short tones made from sine waves with gentle attacks and long smooth
tails: nothing clicks, buzzes or rings on. Every file is 16 kHz mono 16-bit
WAV (pw-play, paplay and aplay all read it without a decoder) and stays well
under 30 KB. The peak level is low (about -14 dBFS) because these play over
whatever you are listening to; Settings → Sounds sets their volume on top.

The set is generated, so it is ours to ship (no sound theme licence), and
`python3 tools/render-sounds.py` rebuilds it byte for byte (the shutter's
noise uses a fixed seed). Standard library only.
"""
import math
import random
import struct
import wave
from pathlib import Path

RATE = 16000
PEAK = 0.2  # about -14 dBFS
OUT = Path(__file__).resolve().parent.parent / "assets/sounds"


def note(freq, start, length, level=1.0, attack=0.008, harmonics=(1.0, 0.18, 0.05), glide=None):
    """One soft note: a quick fade-in, then an exponential fade to silence.
    `glide` bends the pitch to that frequency over the note."""
    def voice(t):
        if t < start or t > start + length:
            return 0.0
        local = t - start
        envelope = min(1.0, local / attack) * math.exp(-5.0 * local / length)
        # The last 15 % fades to exactly zero, so the file ends silent.
        tail = min(1.0, (start + length - t) / (0.15 * length))
        if glide:
            # Phase of a linear sweep from freq to glide.
            k = (glide - freq) / length
            phase = 2 * math.pi * (freq * local + 0.5 * k * local * local)
        else:
            phase = 2 * math.pi * freq * local
        tone = sum(weight * math.sin(phase * (index + 1)) for index, weight in enumerate(harmonics))
        return level * envelope * tail * tone / sum(harmonics)
    return voice


def noise_burst(start, length, level=1.0, seed=7):
    """A short, low-passed noise click (the shutter)."""
    rng = random.Random(seed)
    samples = [rng.uniform(-1, 1) for _ in range(int(length * RATE) + 2)]
    smooth, out = 0.0, []
    for value in samples:
        smooth += 0.35 * (value - smooth)  # one-pole low-pass: no hiss
        out.append(smooth)

    def voice(t):
        if t < start or t >= start + length:
            return 0.0
        local = t - start
        envelope = min(1.0, local / 0.002) * math.exp(-9.0 * local / length)
        return level * envelope * out[int(local * RATE)] * 2.2
    return voice


def render(name, duration, voices):
    frames = bytearray()
    total = int(duration * RATE)
    for i in range(total):
        t = i / RATE
        value = sum(voice(t) for voice in voices)
        frames += struct.pack("<h", int(max(-1.0, min(1.0, value * PEAK)) * 32767))
    with wave.open(str(OUT / f"{name}.wav"), "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(bytes(frames))


C5, D5, E5, G5, A5, B5 = 523.25, 587.33, 659.25, 783.99, 880.0, 987.77
C6, E6 = 1046.5, 1318.5
G4, A4, F4, E4 = 392.0, 440.0, 349.23, 329.63

SOUNDS = {
    # A light two-note tick.
    "notification": (0.38, [note(E6, 0, 0.22, 0.8), note(B5, 0.07, 0.3, 0.7)]),
    # Distinct but not harsh: three notes, rising then back.
    "critical": (0.62, [note(A5, 0, 0.2), note(C6, 0.15, 0.2), note(A5, 0.3, 0.3)]),
    # Two soft clicks, like a camera's shutter.
    "shutter": (0.2, [noise_burst(0, 0.05, 0.9, seed=3), noise_burst(0.075, 0.08, 0.7, seed=11)]),
    "record-start": (0.42, [note(C5, 0, 0.18, 0.8), note(G5, 0.11, 0.3)]),
    "record-stop": (0.42, [note(G5, 0, 0.18, 0.8), note(C5, 0.11, 0.3)]),
    # Gentle glides: up when power arrives, down when it leaves.
    "charger-in": (0.4, [note(A4, 0, 0.36, glide=E5)]),
    "charger-out": (0.4, [note(E5, 0, 0.36, glide=A4)]),
    "battery-low": (0.62, [note(G4, 0, 0.24, 0.9), note(G4, 0.28, 0.3, 0.9)]),
    "battery-critical": (0.82, [note(F4, 0, 0.22), note(F4, 0.25, 0.22), note(F4, 0.5, 0.3)]),
    # The volume keys' tick: very short and quiet.
    "volume": (0.07, [note(1000, 0, 0.06, 0.55, attack=0.003, harmonics=(1.0,))]),
    "lock": (0.32, [note(G4, 0, 0.3, 0.8, glide=E4)]),
    "unlock": (0.34, [note(E4, 0, 0.32, 0.8, glide=B5 / 2)]),
    # A short rising arpeggio.
    "login": (0.85, [note(C5, 0, 0.5, 0.7), note(E5, 0.1, 0.5, 0.7), note(G5, 0.2, 0.5, 0.7),
                     note(C6, 0.3, 0.55, 0.6)]),
    "device-in": (0.34, [note(D5, 0, 0.16, 0.8), note(A5, 0.09, 0.24, 0.8)]),
    "device-out": (0.34, [note(A5, 0, 0.16, 0.8), note(D5, 0.09, 0.24, 0.8)]),
    # A low double tone: something did not work.
    "error": (0.4, [note(A4 / 2, 0, 0.16, harmonics=(1.0, 0.3, 0.1)),
                    note(A4 / 2, 0.18, 0.2, harmonics=(1.0, 0.3, 0.1))]),
}


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for name, (duration, voices) in SOUNDS.items():
        render(name, duration, voices)
        print(f"{name}.wav {(OUT / f'{name}.wav').stat().st_size // 1024} KB")


if __name__ == "__main__":
    main()
