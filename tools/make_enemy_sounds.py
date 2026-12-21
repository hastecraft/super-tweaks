"""Builds Enemy Alerter's four custom alert sounds in HastesSuperTweaks/Sounds/ from scratch, so they are distinct
from WoW's raid/UI sounds and ship under the addon's license. Needs numpy and ffmpeg (with libvorbis) on PATH.

    python tools/make_enemy_sounds.py
"""
import math
import os
import subprocess
import tempfile
import wave

import numpy as np

RATE = 44100


def bandpass(signal, centers, q):
    """Time-varying band-pass biquad whose center follows `centers` (one per sample), updated every 32 samples."""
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


def env_ad(t, start, attack, decay):
    """Exponential attack-decay envelope starting at `start` seconds."""
    dt = t - start
    active = dt >= 0
    dt_pos = np.where(active, dt, 0.0)
    a = np.clip(dt_pos / max(attack, 1e-4), 0.0, 1.0)
    d = np.exp(-dt_pos / decay)
    return np.where(active, a * d, 0.0)


def normalize(mix, peak_db=-1.5):
    mix = mix - np.mean(mix)
    peak = np.max(np.abs(mix))
    if peak > 0:
        mix = mix * (10 ** (peak_db / 20) / peak)
    # Short fade-out at the very end to guarantee zero click.
    tail = min(int(0.015 * RATE), len(mix))
    mix[-tail:] *= np.linspace(1.0, 0.0, tail)
    return mix


def build_detected():
    """Crisp glassy radar double-ping (A5 -> E6): unmistakable 'enemy spotted' blip."""
    t = np.arange(int(RATE * 0.44)) / RATE
    mix = np.zeros_like(t)
    for start, freq, amp, decay in ((0.00, 880.0, 0.85, 0.095), (0.135, 1318.5, 1.0, 0.145)):
        dt = np.maximum(t - start, 0.0)
        e = env_ad(t, start, 0.004, decay)
        # Clean fundamental + subtle glassy overtones
        tone = (
            np.sin(2 * math.pi * freq * dt)
            + 0.28 * np.sin(2 * math.pi * freq * 2.0 * dt) * np.exp(-dt / 0.045)
            + 0.12 * np.sin(2 * math.pi * freq * 3.01 * dt) * np.exp(-dt / 0.025)
        )
        # Tight click transient for clarity through game audio
        click = np.sin(2 * math.pi * freq * 4.5 * dt) * env_ad(t, start, 0.001, 0.008) * 0.25
        mix += amp * (tone * e + click)
    return normalize(mix, -2.0)


def build_stealth():
    """Sharp metallic blade-draw + downward whisper-hiss: unmistakable 'enemy vanished'."""
    rng = np.random.default_rng(2026)
    t = np.arange(int(RATE * 0.54)) / RATE
    # Steel shimmer: inharmonic high partials with crisp onset
    e_steel = env_ad(t, 0.0, 0.006, 0.13)
    steel = (
        0.55 * np.sin(2 * math.pi * 2420 * t)
        + 0.40 * np.sin(2 * math.pi * 3710 * t) * np.exp(-t / 0.10)
        + 0.30 * np.sin(2 * math.pi * 5180 * t) * np.exp(-t / 0.07)
        + 0.18 * np.sin(2 * math.pi * 6890 * t) * np.exp(-t / 0.05)
    ) * e_steel
    # Downward-sweeping filtered air hiss (vanish whoosh)
    noise = rng.standard_normal(len(t))
    sweep = 4800 * np.exp(-t / 0.18) + 650
    hiss = bandpass(noise, sweep, 3.2) * env_ad(t, 0.01, 0.025, 0.18) * 1.4
    # Subtle low drop underneath so it reads even on small speakers
    sub_freq = 150 * np.exp(-t / 0.12) + 58
    sub_phase = 2 * math.pi * np.cumsum(sub_freq) / RATE
    sub = np.sin(sub_phase) * env_ad(t, 0.0, 0.008, 0.11) * 0.45
    mix = np.tanh((steel + hiss + sub) * 1.25)
    return normalize(mix, -1.5)


def build_kos():
    """Tense tactical double-sting (low brassy pulse + tritone bite): unmistakable Kill on Sight."""
    t = np.arange(int(RATE * 0.72)) / RATE
    mix = np.zeros_like(t)
    for start, amp, decay in ((0.00, 0.85, 0.11), (0.21, 1.0, 0.24)):
        dt = np.maximum(t - start, 0.0)
        e = env_ad(t, start, 0.006, decay)
        # Warm brassy saw stack on G3 (196 Hz) + tense tritone C#4 (277.2 Hz) + octave bass G2 (98 Hz)
        pulse = np.zeros_like(t)
        for base, weight in ((98.0, 0.55), (196.0, 0.85), (277.2, 0.65), (392.0, 0.30)):
            for k in range(1, 10):
                # Bright at attack, darkening as it decays
                bright = np.exp(-k / (2.5 + 5.0 * np.exp(-dt / 0.07)))
                pulse += weight * np.sin(2 * math.pi * base * k * dt) * bright / k
        mix += amp * pulse * e
    mix = np.tanh(mix * 1.35)
    return normalize(mix, -1.0)


def build_crowd():
    """Urgent rising triple-pulse (D5 -> F5 -> A5 with warm octave under): multiple enemies nearby."""
    t = np.arange(int(RATE * 0.64)) / RATE
    mix = np.zeros_like(t)
    for start, freq, amp, decay in (
        (0.00, 587.33, 0.80, 0.085),
        (0.145, 698.46, 0.90, 0.085),
        (0.29, 880.00, 1.00, 0.165),
    ):
        dt = np.maximum(t - start, 0.0)
        e = env_ad(t, start, 0.004, decay)
        tone = (
            np.sin(2 * math.pi * freq * dt)
            + 0.45 * np.sin(2 * math.pi * (freq * 0.5) * dt)
            + 0.25 * np.sin(2 * math.pi * (freq * 2.0) * dt) * np.exp(-dt / 0.04)
        )
        mix += amp * tone * e
    mix = np.tanh(mix * 1.15)
    return normalize(mix, -1.5)


SOUNDS = [
    ("EnemyDetected.ogg", build_detected),
    ("EnemyStealth.ogg", build_stealth),
    ("EnemyKOS.ogg", build_kos),
    ("EnemyCrowd.ogg", build_crowd),
]


def write_ogg(samples, path):
    pcm = (np.clip(samples, -1.0, 1.0) * 32767).astype("<i2")
    with tempfile.TemporaryDirectory() as tmp:
        wav = os.path.join(tmp, "out.wav")
        with wave.open(wav, "wb") as f:
            f.setnchannels(1)
            f.setsampwidth(2)
            f.setframerate(RATE)
            f.writeframes(pcm.tobytes())
        subprocess.run(
            ["ffmpeg", "-loglevel", "error", "-y", "-i", wav, "-c:a", "libvorbis", "-q:a", "5", path],
            check=True,
        )


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out_dir = os.path.join(root, "HastesSuperTweaks", "Sounds")
    os.makedirs(out_dir, exist_ok=True)
    for filename, builder in SOUNDS:
        path = os.path.join(out_dir, filename)
        write_ogg(builder(), path)
        print(f"{path} ({os.path.getsize(path):,} bytes)")


if __name__ == "__main__":
    main()
