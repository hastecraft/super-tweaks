"""Builds Aura Sounds' extra attack lightsaber swing (HastesSuperTweaks/Sounds/Lightsaber.ogg) from scratch: a humming
sawtooth that rises in pitch and brightness as it swings past, with a rasp and a rush of air on top. Made here, not
taken from anywhere, so it ships under the addon's license. Needs numpy and ffmpeg (with libvorbis) on PATH.

    python tools/make_lightsaber.py [out.ogg]
"""
import math
import os
import subprocess
import sys
import tempfile
import wave

import numpy as np

RATE = 44100
LENGTH = 0.95  # seconds
SWING_AT, SWING_WIDTH = 0.30, 0.14  # the peak of the swing, and how long it takes to pass


def bell(t, at, width):
    return np.exp(-((t - at) / width) ** 2)


def bandpass(signal, centers, q):
    """A band-pass biquad whose center follows `centers` (one per sample), updated every 32 samples."""
    out = np.zeros_like(signal)
    x1 = x2 = y1 = y2 = 0.0
    b0 = b2 = a1 = a2 = 0.0
    for i, x in enumerate(signal):
        if i % 32 == 0:
            w = 2 * math.pi * centers[i] / RATE
            alpha = math.sin(w) / (2 * q)
            a0 = 1 + alpha
            b0, b2 = alpha / a0, -alpha / a0
            a1, a2 = -2 * math.cos(w) / a0, (1 - alpha) / a0
        y = b0 * x + b2 * x2 - a1 * y1 - a2 * y2
        x2, x1, y2, y1 = x1, x, y1, y
        out[i] = y
    return out


def build():
    rng = np.random.default_rng(1977)
    t = np.arange(int(RATE * LENGTH)) / RATE
    swing = bell(t, SWING_AT, SWING_WIDTH)
    # In fast, out with a long tail: the blade hums on after it passes.
    level = np.clip(t / 0.03, 0, 1) * np.clip((LENGTH - t) / 0.35, 0, 1) ** 1.5

    # The hum: two slightly detuned sawtooths (beating), rising with the swing like a doppler shift.
    hum = np.zeros_like(t)
    for detune, weight in ((1.0, 1.0), (1.013, 0.7)):
        freq = 88 * detune * (1 + 0.55 * swing)
        phase = 2 * math.pi * np.cumsum(freq) / RATE
        brightness = 5 + 22 * swing
        for k in range(1, 48):
            hum += weight * np.sin(k * phase) * np.exp(-k / brightness) / k
    # The rasp: a buzzing overtone that comes in as it swings.
    freq = 88 * (1 + 0.55 * swing)
    phase = 2 * math.pi * np.cumsum(freq) / RATE
    rasp = np.sign(np.sin(13 * phase)) * 0.08 * swing ** 1.5

    # The rush of air: noise through a band that sweeps up and back down with the swing.
    noise = rng.standard_normal(len(t))
    whoosh = bandpass(noise, 600 + 2600 * swing, 2.2) * 0.9 * swing ** 2

    mix = (hum * (0.30 + 0.70 * swing) + rasp + whoosh) * level
    mix = np.tanh(mix * 1.6)  # grit
    mix *= 10 ** (-1 / 20) / np.max(np.abs(mix))  # peak at -1 dBFS
    return mix


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(root, "HastesSuperTweaks", "Sounds", "Lightsaber.ogg")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    samples = (build() * 32767).astype("<i2")
    with tempfile.TemporaryDirectory() as tmp:
        wav = os.path.join(tmp, "lightsaber.wav")
        with wave.open(wav, "wb") as f:
            f.setnchannels(1)
            f.setsampwidth(2)
            f.setframerate(RATE)
            f.writeframes(samples.tobytes())
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", wav, "-c:a", "libvorbis", "-q:a", "5", out],
                       check=True)
    print(out)


if __name__ == "__main__":
    main()
