#!/usr/bin/env python3
"""Generate the Fase 2 placeholder audio assets for Studio Run.

Everything is synthesised from scratch with the Python standard library
(``wave``/``math``/``struct``/``array``) and encoded to OGG/Vorbis with
``ffmpeg -c:a libvorbis -q:a 3``.

Musical spec (docs/FASE-2.md):
  * 12.000 s = 4 bars at 80 BPM in 4/4 (3 s per bar).
  * One chord per bar: Am - F - C - G.
  * 20 stems, one per piece in data/pieces.json (``stemPath``).
  * Distinct timbres/patterns per genre (rock, jazz, electronic) and per
    layer (bass, rhythm, lead, arpeggio, fx).
  * 5 ms micro-fades on every stem boundary so looping never clicks.
  * assets/audio/sfx/studio_noise.ogg (12 s ambient loop) and three
    selection SFX shorter than 0.5 s.

Usage:
    python3 tools/generate_audio_assets.py

The script also copies the generated stems (and only those .ogg files) to
../mansion-instrumental/public/studio-run/audio/stems/ keeping the relative
genre folder structure.
"""

from __future__ import annotations

import array
import hashlib
import json
import math
import random
import shutil
import struct
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

# ---------------------------------------------------------------------------
# Paths and constants
# ---------------------------------------------------------------------------

ROOT = Path(__file__).resolve().parent.parent
PIECES_PATH = ROOT / "data" / "pieces.json"
AUDIO_DIR = ROOT / "assets" / "audio"
STEMS_DIR = AUDIO_DIR / "stems"
SFX_DIR = AUDIO_DIR / "sfx"
WEB_STEMS_DIR = (
    ROOT.parent / "mansion-instrumental" / "public" / "studio-run" / "audio" / "stems"
)

SR = 44100
DURATION = 12.0
SAMPLES = int(round(SR * DURATION))  # 529200
BAR = 3.0
BEAT = 0.75  # 80 BPM
FADE_SAMPLES = int(round(0.005 * SR))  # 5 ms
TABLE_SIZE = 4096
TWO_PI = 2.0 * math.pi

# Am - F - C - G.  ``root`` is the bass register MIDI note, ``tones`` is a
# four-note seventh-chord voicing used by comping/arpeggios/leads.
CHORDS = [
    {"name": "Am", "root": 45, "tones": [57, 60, 64, 67]},  # A2 / A3 C4 E4 G4
    {"name": "F", "root": 41, "tones": [53, 57, 60, 64]},   # F2 / F3 A3 C4 E4
    {"name": "C", "root": 48, "tones": [48, 52, 55, 59]},   # C3 / C3 E3 G3 B3
    {"name": "G", "root": 43, "tones": [55, 59, 62, 65]},   # G2 / G3 B3 D4 F4
]

NOISE = [random.Random(0xC0FFEE).uniform(-1.0, 1.0) for _ in range(SAMPLES)]


# ---------------------------------------------------------------------------
# Wavetable synthesis
# ---------------------------------------------------------------------------

def _harmonics(kind: str) -> list[tuple[int, float]]:
    if kind == "sine":
        return [(1, 1.0)]
    if kind == "tri":
        return [(1, 1.0), (3, -1 / 9), (5, 1 / 25), (7, -1 / 49), (9, 1 / 81)]
    if kind == "soft":
        return [(1, 1.0), (2, 0.18), (3, 0.06)]
    if kind == "saw":
        return [(k, 1.0 / k) for k in range(1, 14)]
    if kind == "square":
        return [(k, 1.0 / k) for k in range(1, 17, 2)]
    if kind == "dist_guitar":
        return [(k, 0.95 / (k ** 0.75)) for k in range(1, 18)]
    if kind == "clean_guitar":
        return [(k, 1.0 / (k ** 1.35)) for k in range(1, 9)]
    if kind == "jazz_guitar":
        return [(1, 1.0), (2, 0.42), (3, 0.24), (4, 0.12), (5, 0.06)]
    if kind == "piano":
        return [(1, 1.0), (2, 0.55), (3, 0.36), (4, 0.22), (5, 0.13), (6, 0.08)]
    if kind == "bass":
        return [(1, 1.0), (2, 0.46), (3, 0.22), (4, 0.11), (5, 0.05)]
    if kind == "upright":
        return [(1, 1.0), (2, 0.28), (3, 0.09), (4, 0.04)]
    if kind == "synth_lead":
        return [(1, 1.0), (2, 0.48), (3, 0.36), (4, 0.22), (5, 0.16), (6, 0.1), (7, 0.07)]
    if kind == "square_lead":
        return [(k, 1.0 / k) for k in range(1, 15, 2)]
    if kind == "pad":
        return [(k, 0.8 / k) for k in range(1, 10)]
    raise ValueError(f"unknown timbre {kind!r}")


_DRIVE = {"dist_guitar": 3.2, "square_lead": 1.6}


def _build_table(kind: str) -> list[float]:
    table = [0.0] * TABLE_SIZE
    for k, amp in _harmonics(kind):
        if k >= TABLE_SIZE // 2:
            continue
        step = TWO_PI * k / TABLE_SIZE
        for i in range(TABLE_SIZE):
            table[i] += amp * math.sin(step * i)
    drive = _DRIVE.get(kind)
    if drive is not None:
        for i, value in enumerate(table):
            table[i] = math.tanh(value * drive)
    peak = max(abs(v) for v in table) or 1.0
    return [v / peak for v in table]


TABLES = {kind: _build_table(kind) for kind in (
    "sine", "tri", "soft", "saw", "square", "dist_guitar", "clean_guitar",
    "jazz_guitar", "piano", "bass", "upright", "synth_lead", "square_lead", "pad",
)}


# ---------------------------------------------------------------------------
# Rendering primitives
# ---------------------------------------------------------------------------

def _midi_to_hz(midi: float) -> float:
    return 440.0 * (2.0 ** ((midi - 69.0) / 12.0))


def render_note(
    buf: list[float],
    start: float,
    dur: float,
    midi: float,
    timbre: str,
    gain: float,
    *,
    attack: float = 0.006,
    release: float = 0.05,
    decay: float = 0.0,
    vibrato: float = 0.0,
    vib_hz: float = 5.0,
    detune_cents: float = 0.0,
    bend_from: float = 0.0,
    bend_time: float = 0.08,
    echo: float = 0.0,
    echo_delay: float = 0.25,
) -> None:
    """Render one envelope-shaped note into ``buf`` (additive)."""
    if dur <= 0.0 or gain <= 0.0:
        return
    _render_into(
        buf, start, dur, midi, timbre, gain, attack, release, decay,
        vibrato, vib_hz, detune_cents, bend_from, bend_time,
    )
    if echo > 0.0:
        _render_into(
            buf, start + echo_delay, dur, midi, timbre, gain * echo,
            attack, release, decay, vibrato, vib_hz, detune_cents,
            bend_from, bend_time,
        )
        if echo > 0.25:
            _render_into(
                buf, start + echo_delay * 2.0, dur, midi, timbre,
                gain * echo * echo, attack, release, decay, vibrato, vib_hz,
                detune_cents, bend_from, bend_time,
            )


def _render_into(
    buf: list[float],
    start: float,
    dur: float,
    midi: float,
    timbre: str,
    gain: float,
    attack: float,
    release: float,
    decay: float,
    vibrato: float,
    vib_hz: float,
    detune_cents: float,
    bend_from: float,
    bend_time: float,
) -> None:
    table = TABLES[timbre]
    freq = _midi_to_hz(midi + detune_cents / 100.0)
    first = int(round(start * SR))
    length = int(round(dur * SR))
    limit = len(buf)
    if length <= 0 or first >= limit:
        return
    end = min(limit, first + length)
    if end <= 0:
        return

    att = max(1, int(attack * SR))
    rel = max(1, int(release * SR))
    decay_mul = math.exp(-decay / SR) if decay > 0.0 else 1.0
    decay_env = 1.0
    phase = 0.0
    lfo_phase = 0.0
    lfo_step = vib_hz / SR
    base_inc = freq / SR
    bend_samples = max(1, int(bend_time * SR))
    bend_ratio = (2.0 ** (bend_from / 12.0)) - 1.0  # bend_from is semitones
    local = buf
    ts = TABLE_SIZE

    for i in range(0, end - first):
        idx = first + i
        # Amplitude envelope.
        if i < att:
            env = i / att
        elif i > length - rel:
            env = max(0.0, (length - i) / rel)
        else:
            env = 1.0
        if decay > 0.0:
            env *= decay_env
            decay_env *= decay_mul

        # Optional pitch bend (used by rock leads / feedback).
        if bend_from != 0.0 and i < bend_samples:
            bend = 1.0 + bend_ratio * (1.0 - i / bend_samples)
        else:
            bend = 1.0

        x = phase * ts
        j = int(x)
        frac = x - j
        k = j + 1
        if k >= ts:
            k -= ts
        sample = table[j] + (table[k] - table[j]) * frac
        local[idx] += sample * gain * env

        inc = base_inc * bend
        if vibrato > 0.0:
            inc *= 1.0 + vibrato * math.sin(TWO_PI * lfo_phase)
            lfo_phase += lfo_step
            if lfo_phase >= 1.0:
                lfo_phase -= 1.0
        phase += inc
        if phase >= 1.0:
            phase -= int(phase)


def _noise_offset(seed: int, length: int = 2048) -> int:
    return int(hashlib.md5(str(seed).encode()).hexdigest()[:8], 16) % (SAMPLES - length)


def add_kick(buf: list[float], start: float, gain: float = 0.8, seed: int = 0) -> None:
    first = int(round(start * SR))
    length = int(0.34 * SR)
    off = _noise_offset(seed, length + 1)
    phase = 0.0
    decay_mul = math.exp(-8.0 / SR)
    env = 1.0
    for i in range(length):
        idx = first + i
        if idx >= len(buf):
            break
        t = i / SR
        freq = 45.0 + 120.0 * math.exp(-t * 30.0)
        phase += freq / SR
        if phase >= 1.0:
            phase -= 1.0
        click = NOISE[off + i] * math.exp(-t * 200.0) * 0.35
        buf[idx] += (math.sin(TWO_PI * phase) * env + click) * gain
        env *= decay_mul


def add_snare(buf: list[float], start: float, gain: float = 0.5, seed: int = 0) -> None:
    first = int(round(start * SR))
    length = int(0.22 * SR)
    off = _noise_offset(seed, length + 1)
    noise_env = 1.0
    tone_env = 1.0
    noise_mul = math.exp(-14.0 / SR)
    tone_mul = math.exp(-22.0 / SR)
    phase = 0.0
    prev = 0.0
    for i in range(length):
        idx = first + i
        if idx >= len(buf):
            break
        raw = NOISE[off + i]
        high = (raw - prev) * 0.5
        prev = raw
        phase += 185.0 / SR
        if phase >= 1.0:
            phase -= 1.0
        buf[idx] += (
            high * noise_env + math.sin(TWO_PI * phase) * tone_env * 0.35
        ) * gain
        noise_env *= noise_mul
        tone_env *= tone_mul


def add_hat(
    buf: list[float], start: float, gain: float = 0.15, seed: int = 0,
    length: float = 0.07, decay: float = 60.0,
) -> None:
    first = int(round(start * SR))
    count = int(length * SR)
    off = _noise_offset(seed + 77, count + 1)
    env = 1.0
    env_mul = math.exp(-decay / SR)
    prev = 0.0
    for i in range(count):
        idx = first + i
        if idx >= len(buf):
            break
        raw = NOISE[off + i]
        high = (raw - prev) * 0.5
        prev = raw
        # A touch of metallic partials under the noise.
        metal = math.sin(TWO_PI * 3100.0 * i / SR) * 0.15
        buf[idx] += (high + metal) * env * gain
        env *= env_mul


def add_ride(buf: list[float], start: float, gain: float = 0.12, seed: int = 0) -> None:
    add_hat(buf, start, gain, seed, length=0.42, decay=9.5)


def add_clap(buf: list[float], start: float, gain: float = 0.35, seed: int = 0) -> None:
    first = int(round(start * SR))
    length = int(0.18 * SR)
    off = _noise_offset(seed + 191, length)
    env = 1.0
    env_mul = math.exp(-28.0 / SR)
    prev = 0.0
    for i in range(length):
        idx = first + i
        if idx >= len(buf):
            break
        t = i / SR
        raw = NOISE[off + i]
        high = (raw - prev) * 0.5
        prev = raw
        flam = 0.55
        if 0.016 <= t < 0.028 or 0.032 <= t < 0.044:
            flam = 1.0
        buf[idx] += high * env * gain * flam * 2.0
        env *= env_mul


def add_sweep(
    buf: list[float], start: float, length: float, gain: float, seed: int = 0,
) -> None:
    """Filtered-noise riser / downlifter for fx stems."""
    first = int(round(start * SR))
    count = int(length * SR)
    off = _noise_offset(seed + 313, count)
    low = 0.0
    for i in range(count):
        idx = first + i
        if idx >= len(buf):
            break
        progress = i / max(1, count - 1)
        cutoff = 0.008 + 0.30 * (progress ** 1.7)
        low += cutoff * (NOISE[off + i] - low)
        env = math.sin(math.pi * progress) ** 2
        buf[idx] += low * env * gain


# ---------------------------------------------------------------------------
# Stem composition
# ---------------------------------------------------------------------------

def variant_of(piece_id: str) -> int:
    return int(hashlib.md5(piece_id.encode("utf-8")).hexdigest()[:8], 16)


def _power_chord(buf: list[float], start: float, dur: float, root: int, gain: float,
                 decay: float = 6.0, vibrato: float = 0.0) -> None:
    for semi in (12, 19, 24):
        render_note(
            buf, start, dur, root + semi, "dist_guitar", gain,
            attack=0.004, release=0.04, decay=decay, vibrato=vibrato,
        )


def bass_rock(buf: list[float], variant: int) -> None:
    patterns = (
        [0, 0, 12, 0, 0, 12, 7, 12],
        [0, 0, 0, 12, 7, 0, 12, 7],
        [0, 12, 0, 0, 12, 0, 7, 12],
    )
    pattern = patterns[variant % len(patterns)]
    detune = (-3.0, 0.0, 3.0)[variant % 3]
    for bar, chord in enumerate(CHORDS):
        base = bar * BAR
        for step, semi in enumerate(pattern):
            render_note(
                buf, base + step * (BEAT / 2.0), 0.30, chord["root"] + semi,
                "bass", 0.95, attack=0.004, release=0.03, decay=9.0,
                detune_cents=detune,
            )


def bass_jazz(buf: list[float], variant: int) -> None:
    walks = ([0, 4, 7, 11], [0, 3, 7, 10], [0, 4, 7, 10], [0, 5, 7, 10])
    walk = walks[variant % len(walks)]
    for bar, chord in enumerate(CHORDS):
        base = bar * BAR
        for step, semi in enumerate(walk):
            render_note(
                buf, base + step * BEAT, 0.62, chord["root"] + semi,
                "upright", 0.9, attack=0.012, release=0.08, decay=4.2,
                vibrato=0.0025, vib_hz=4.0,
            )


def bass_electronic(buf: list[float], variant: int) -> None:
    patterns = (
        [0, 12, 0, 12, 7, 12, 0, 12, 0, 12, 7, 12, 0, 12, 7, 12],
        [0, 0, 12, 0, 7, 0, 12, 0, 0, 0, 12, 0, 7, 12, 0, 7],
    )
    pattern = patterns[variant % len(patterns)]
    for bar, chord in enumerate(CHORDS):
        base = bar * BAR
        for step, semi in enumerate(pattern):
            render_note(
                buf, base + step * (BEAT / 4.0), 0.105, chord["root"] + semi,
                "saw", 0.72, attack=0.003, release=0.02, decay=15.0,
            )


def rhythm_rock(buf: list[float], variant: int) -> None:
    for bar, chord in enumerate(CHORDS):
        base = bar * BAR
        root = chord["root"]
        if variant % 2 == 0:
            # Driving quarter-note power chords.
            for beat in (0.0, 1.0, 2.0, 3.0):
                _power_chord(buf, base + beat * BEAT, 0.42, root, 0.20, decay=5.0)
            for step in range(8):
                if step % 2 == 1:
                    render_note(
                        buf, base + step * (BEAT / 2.0), 0.14, root + 12,
                        "dist_guitar", 0.12, attack=0.002, decay=22.0,
                    )
        else:
            # Palm-muted eighths with accents on 1 and 3.
            for step in range(8):
                accented = step % 4 == 0
                _power_chord(
                    buf, base + step * (BEAT / 2.0),
                    0.34 if accented else 0.13, root,
                    0.19 if accented else 0.11, decay=10.0,
                )
        # Drums: kick / snare / hats.
        kicks = (0.0, 2.0, 2.5) if variant % 2 == 0 else (0.0, 1.5, 2.0)
        for beat in kicks:
            add_kick(buf, base + beat * BEAT, 0.62, seed=bar * 10 + int(beat))
        for beat in (1.0, 3.0):
            add_snare(buf, base + beat * BEAT, 0.3, seed=bar * 10 + int(beat))
        for step in range(16):
            t = base + step * (BEAT / 4.0)
            accent = 1.0 if step % 4 == 0 else 0.6
            add_hat(buf, t, 0.10 * accent, seed=bar * 32 + step)


def rhythm_jazz(buf: list[float], variant: int) -> None:
    comps = (
        (0.0, 1.66, 2.66),
        (0.66, 1.66, 2.66),
        (0.0, 0.66, 2.0, 2.66),
    )
    comp = comps[variant % len(comps)]
    for bar, chord in enumerate(CHORDS):
        base = bar * BAR
        for beat in comp:
            for idx, note in enumerate(chord["tones"]):
                render_note(
                    buf, base + beat * BEAT + idx * 0.012, 0.46, note,
                    "jazz_guitar", 0.17, attack=0.01, release=0.10,
                    decay=7.0, detune_cents=2.0,
                )
        # Ride cymbal swing pattern.
        for beat in (0.0, 0.66, 1.0, 1.66, 2.0, 2.66):
            add_ride(buf, base + beat * BEAT, 0.10, seed=bar * 20 + int(beat * 10))
        # Brushed snare on 2 and 4.
        for beat in (1.0, 3.0):
            add_snare(buf, base + beat * BEAT, 0.07, seed=bar * 20 + int(beat))
        add_kick(buf, base, 0.12, seed=bar)


def rhythm_electronic(buf: list[float], variant: int) -> None:
    for bar, chord in enumerate(CHORDS):
        base = bar * BAR
        root = chord["root"]
        for beat in range(4):
            add_kick(buf, base + beat * BEAT, 0.6, seed=bar * 4 + beat)
        for beat in (1.0, 3.0):
            add_clap(buf, base + beat * BEAT, 0.3, seed=bar * 4 + int(beat))
        for step in range(8):
            if step % 2 == 1:
                add_hat(
                    buf, base + step * (BEAT / 2.0),
                    0.16 if step % 4 == 3 else 0.10,
                    seed=bar * 16 + step,
                )
        if variant % 2 == 0:
            for step in range(16):
                if step % 2 == 0:
                    add_hat(buf, base + step * (BEAT / 4.0), 0.035,
                            seed=bar * 16 + step, length=0.035, decay=110.0)
        stabs = (0.0, 2.0) if variant % 2 == 0 else (1.0, 3.0)
        for beat in stabs:
            for idx, semi in enumerate((12, 19, 24, 28)):
                render_note(
                    buf, base + beat * BEAT + idx * 0.008, 0.24, root + semi,
                    "synth_lead", 0.13, attack=0.004, release=0.05,
                    decay=9.0,
                )


def lead_rock(buf: list[float], variant: int) -> None:
    motifs = (
        [(0.0, 12, 0.6, 0), (0.66, 15, 0.3, 0), (1.0, 19, 0.7, 2),
         (1.83, 17, 0.5, 0), (2.5, 15, 0.4, 0), (2.83, 12, 0.25, 0)],
        [(0.0, 19, 0.9, 2), (1.0, 17, 0.45, 0), (1.5, 15, 0.35, 0),
         (2.0, 12, 0.6, 0), (2.66, 14, 0.3, 0)],
        [(0.0, 24, 0.7, -2), (0.83, 19, 0.4, 0), (1.33, 22, 0.5, 0),
         (2.0, 19, 0.3, 0), (2.33, 17, 0.6, 2), (2.83, 15, 0.25, 0)],
    )
    motif = motifs[variant % len(motifs)]
    for bar, chord in enumerate(CHORDS):
        base = bar * BAR
        for start, semi, dur, bend in motif:
            render_note(
                buf, base + start * BEAT, dur, chord["root"] + semi + 12,
                "dist_guitar", 0.42, attack=0.006, release=0.06,
                decay=3.2, vibrato=0.004 if dur >= 0.5 else 0.0,
                vib_hz=5.4, bend_from=bend, bend_time=0.09,
                detune_cents=(-4.0, 0.0, 3.0)[variant % 3],
            )
        # Occasional screaming harmonic.
        if variant % 2 == 0:
            render_note(
                buf, base + 2.5 * BEAT, 0.34, chord["root"] + 31,
                "dist_guitar", 0.16, attack=0.01, release=0.05,
                decay=6.0, vibrato=0.006, vib_hz=6.0,
            )


def lead_jazz(buf: list[float], variant: int) -> None:
    motifs = (
        [(0.0, 12, 0.5), (0.66, 15, 0.35), (1.33, 19, 0.55),
         (2.0, 17, 0.4), (2.66, 14, 0.3)],
        [(0.0, 16, 0.6), (0.66, 19, 0.4), (1.66, 21, 0.6),
         (2.33, 19, 0.35), (2.66, 16, 0.25)],
        [(0.0, 19, 0.8), (1.0, 17, 0.5), (1.66, 15, 0.4),
         (2.0, 12, 0.6), (2.66, 10, 0.3)],
    )
    motif = motifs[variant % len(motifs)]
    for bar, chord in enumerate(CHORDS):
        base = bar * BAR
        for start, semi, dur in motif:
            render_note(
                buf, base + start * BEAT, dur, chord["root"] + semi + 12,
                "jazz_guitar" if variant % 2 == 0 else "clean_guitar",
                0.34, attack=0.012, release=0.12, decay=2.2,
                vibrato=0.0035, vib_hz=4.4, detune_cents=1.5,
            )
        render_note(
            buf, base + 2.5 * BEAT, 0.3, chord["root"] + 24,
            "soft", 0.10, attack=0.02, release=0.12, decay=3.0,
        )


def lead_electronic(buf: list[float], variant: int) -> None:
    patterns = (
        [12, 19, 24, 19, 15, 19, 24, 22],
        [24, 22, 19, 15, 12, 15, 19, 22],
        [12, 12, 19, 24, 26, 24, 19, 15],
    )
    pattern = patterns[variant % len(patterns)]
    echo = 0.32 if variant % 2 == 0 else 0.22
    for bar, chord in enumerate(CHORDS):
        base = bar * BAR
        for step, semi in enumerate(pattern):
            render_note(
                buf, base + step * (BEAT / 2.0), 0.19,
                chord["root"] + semi + 12,
                "square_lead", 0.30, attack=0.003, release=0.04,
                decay=7.5, echo=echo, echo_delay=0.375,
            )
        if variant % 3 == 0:
            render_note(
                buf, base + 3.5 * BEAT, 0.3, chord["root"] + 36,
                "synth_lead", 0.18, attack=0.004, release=0.06,
                decay=5.0, echo=0.3, echo_delay=0.5,
            )


def arpeggio_electronic(buf: list[float], variant: int) -> None:
    octave = 12 if variant % 2 == 0 else 24
    order = (0, 1, 2, 3, 2, 1, 0, 1, 0, 1, 2, 3, 2, 1, 0, 1)
    for bar, chord in enumerate(CHORDS):
        base = bar * BAR
        tones = chord["tones"]
        for step, idx in enumerate(order):
            render_note(
                buf, base + step * (BEAT / 4.0), 0.10,
                tones[idx] + octave,
                "square" if variant % 2 == 0 else "saw", 0.26,
                attack=0.002, release=0.025, decay=17.0,
                echo=0.18, echo_delay=0.25,
            )


def arpeggio_jazz(buf: list[float], variant: int) -> None:
    order = (0, 2, 1, 3, 2, 1, 3, 2)
    octave = 12 if variant % 3 else 24
    for bar, chord in enumerate(CHORDS):
        base = bar * BAR
        tones = chord["tones"]
        for step, idx in enumerate(order):
            render_note(
                buf, base + step * BEAT, 0.17, tones[idx] + octave,
                "piano", 0.32, attack=0.004, release=0.08, decay=7.0,
                detune_cents=1.0,
            )


def fx_rock(buf: list[float], variant: int) -> None:
    for bar, chord in enumerate(CHORDS):
        base = bar * BAR
        root = chord["root"]
        if variant % 2 == 0:
            # Fuzz swells plus feedback.
            for idx, semi in enumerate((12, 19)):
                render_note(
                    buf, base, 2.35, root + semi, "dist_guitar", 0.16,
                    attack=0.18, release=0.25, decay=0.35,
                    vibrato=0.006, vib_hz=5.8,
                )
            render_note(
                buf, base + 1.0 * BEAT, 1.4, root + 36, "dist_guitar",
                0.13, attack=0.05, release=0.2, decay=1.2,
                vibrato=0.012, vib_hz=6.5, bend_from=-2.0, bend_time=0.25,
            )
            add_sweep(buf, base, 0.7, 0.05, seed=bar * 11)
        else:
            # Amp feedback drone and noise wash.
            render_note(
                buf, base, 2.7, root + 31, "sine", 0.10,
                attack=0.3, release=0.3, decay=0.4,
                vibrato=0.015, vib_hz=5.2, bend_from=-1.0, bend_time=0.6,
            )
            add_sweep(buf, base + 0.4, 2.2, 0.07, seed=bar * 13)
            render_note(
                buf, base + 1.5, 1.0, root + 24, "dist_guitar", 0.10,
                attack=0.12, release=0.2, decay=1.4,
            )
    # Low amp hum.
    render_note(buf, 0.0, DURATION - 0.02, 33, "sine", 0.025,
                attack=0.2, release=0.2)


def fx_jazz(buf: list[float], variant: int) -> None:
    # Warm swells (Blues Driver) and vinyl crackle.
    for bar, chord in enumerate(CHORDS):
        base = bar * BAR
        for idx, note in enumerate(chord["tones"][:3]):
            render_note(
                buf, base + idx * 0.05, 2.1, note - 12, "clean_guitar",
                0.10, attack=0.22, release=0.3, decay=0.5,
                vibrato=0.002, vib_hz=3.8,
            )
    rng = random.Random(0xBEEF + variant)
    t = 0.12
    while t < DURATION - 0.1:
        t += rng.uniform(0.07, 0.22)
        idx = int(t * SR)
        if idx >= SAMPLES:
            break
        amp = rng.uniform(0.01, 0.035)
        for j in range(3):
            k = idx + j
            if k < SAMPLES:
                buf[k] += NOISE[(idx * 3 + j) % SAMPLES] * amp
    render_note(buf, 0.0, DURATION - 0.02, 36, "sine", 0.02,
                attack=0.3, release=0.3, vibrato=0.001, vib_hz=3.0)


def fx_electronic(buf: list[float], variant: int) -> None:
    # Filtered sweeps and delayed synth blips.
    for bar, chord in enumerate(CHORDS):
        base = bar * BAR
        add_sweep(buf, base, 2.6, 0.12, seed=bar * 17 + variant)
        render_note(
            buf, base + 0.5, 0.25, chord["root"] + 36, "square_lead",
            0.16, attack=0.004, release=0.05, decay=9.0,
            echo=0.35, echo_delay=0.5,
        )
        render_note(
            buf, base + 2.0, 0.18, chord["root"] + 31, "saw", 0.12,
            attack=0.003, release=0.04, decay=12.0,
            echo=0.4, echo_delay=0.375,
        )
    # Airy high pad.
    render_note(buf, 0.0, DURATION - 0.02, 72, "pad", 0.035,
                attack=0.6, release=0.6, vibrato=0.004, vib_hz=0.7)


COMPOSERS = {
    ("rock", "bass"): bass_rock,
    ("rock", "rhythm"): rhythm_rock,
    ("rock", "lead"): lead_rock,
    ("rock", "arpeggio"): arpeggio_jazz,  # unused by data, keeps 1:1 safe
    ("rock", "fx"): fx_rock,
    ("jazz", "bass"): bass_jazz,
    ("jazz", "rhythm"): rhythm_jazz,
    ("jazz", "lead"): lead_jazz,
    ("jazz", "arpeggio"): arpeggio_jazz,
    ("jazz", "fx"): fx_jazz,
    ("electronic", "bass"): bass_electronic,
    ("electronic", "rhythm"): rhythm_electronic,
    ("electronic", "lead"): lead_electronic,
    ("electronic", "arpeggio"): arpeggio_electronic,
    ("electronic", "fx"): fx_electronic,
}


def make_stem(piece: dict) -> list[float]:
    genre = piece["genre"]
    layer = piece.get("audioLayer", piece["layer"])
    variant = variant_of(piece["id"])
    composer = COMPOSERS[(genre, layer)]
    buf = [0.0] * SAMPLES
    composer(buf, variant)

    # A subtle genre-specific salt so the 20 files never feel like clones.
    if genre == "electronic":
        render_note(buf, 0.0, DURATION - 0.01, 48, "sine", 0.015,
                    attack=0.5, release=0.5)
    elif genre == "rock":
        render_note(buf, 0.0, DURATION - 0.01, 41, "sine", 0.012,
                    attack=0.4, release=0.4)
    return buf


# ---------------------------------------------------------------------------
# Post-processing, WAV and OGG
# ---------------------------------------------------------------------------

def finalize(buf: list[float], peak_target: float = 0.82) -> None:
    peak = max((abs(v) for v in buf), default=0.0)
    if peak <= 1e-9:
        raise RuntimeError("synthesised buffer is silent")
    scale = peak_target / peak
    for i, value in enumerate(buf):
        buf[i] = math.tanh(value * scale * 1.05) * 0.98
    # 5 ms cosine micro-fades: loop boundaries never click.
    fade = FADE_SAMPLES
    for i in range(fade):
        gain = 0.5 - 0.5 * math.cos(math.pi * i / fade)
        buf[i] *= gain
        buf[len(buf) - 1 - i] *= gain


def write_wav(path: Path, buf: list[float]) -> None:
    frames = array.array("h")
    for value in buf:
        clipped = 1.0 if value > 1.0 else (-1.0 if value < -1.0 else value)
        frames.append(int(round(clipped * 32767.0)))
    if sys.byteorder == "big":
        frames.byteswap()
    with wave.open(str(path), "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(SR)
        handle.writeframes(frames.tobytes())


def encode_ogg(wav_path: Path, ogg_path: Path) -> None:
    ogg_path.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [
            "ffmpeg", "-y", "-loglevel", "error",
            "-i", str(wav_path),
            "-c:a", "libvorbis", "-q:a", "3",
            "-ar", str(SR), "-ac", "1",
            str(ogg_path),
        ],
        check=True,
    )


def render_and_encode(buf: list[float], ogg_path: Path, temp_dir: Path) -> None:
    finalize(buf)
    wav_path = temp_dir / (ogg_path.stem + ".wav")
    write_wav(wav_path, buf)
    encode_ogg(wav_path, ogg_path)
    wav_path.unlink(missing_ok=True)


# ---------------------------------------------------------------------------
# Extra assets: ambient noise and UI SFX
# ---------------------------------------------------------------------------

def make_studio_noise() -> list[float]:
    rng = random.Random(0x51A7)
    buf = [0.0] * SAMPLES
    low = 0.0
    slow = 0.0
    for i in range(SAMPLES):
        t = i / SR
        # Brown-ish noise with a slowly breathing low-pass and a soft hum.
        cutoff = 0.0025 + 0.0035 * (0.5 + 0.5 * math.sin(TWO_PI * t / 6.0))
        low += cutoff * (rng.uniform(-1.0, 1.0) - low)
        slow += 0.0009 * (low - slow)
        breath = 0.55 + 0.20 * math.sin(TWO_PI * t / 6.0) + 0.10 * math.sin(TWO_PI * t / 2.7)
        buf[i] = slow * breath + 0.006 * math.sin(TWO_PI * 55.0 * t)
    # Gentle seam crossfade so the 12 s ambient loop is inaudible on repeat.
    cross = int(0.06 * SR)
    for i in range(cross):
        ratio = i / cross
        buf[i] = buf[i] * ratio + buf[SAMPLES - cross + i] * (1.0 - ratio)
    finalize(buf, peak_target=0.35)
    return buf


def make_sfx(kind: str) -> list[float]:
    if kind == "common":
        length = 0.18
    elif kind == "rare":
        length = 0.34
    else:
        length = 0.46
    buf = [0.0] * int(length * SR)
    if kind == "common":
        render_note(buf, 0.0, 0.09, 84, "sine", 0.8, attack=0.002,
                    release=0.04, decay=14.0)
        render_note(buf, 0.05, 0.12, 91, "soft", 0.55, attack=0.002,
                    release=0.06, decay=16.0)
    elif kind == "rare":
        render_note(buf, 0.0, 0.34, 96, "sine", 0.5, attack=0.002,
                    release=0.16, decay=8.0)
        render_note(buf, 0.0, 0.34, 103, "soft", 0.32, attack=0.002,
                    release=0.16, decay=9.0)
        render_note(buf, 0.04, 0.28, 108, "sine", 0.22, attack=0.002,
                    release=0.14, decay=11.0)
        add_hat(buf, 0.0, 0.12, seed=41, length=0.12, decay=30.0)
    else:
        for step, midi in enumerate((84, 88, 91, 96)):
            render_note(buf, step * 0.075, 0.22, midi, "soft", 0.55,
                        attack=0.003, release=0.12, decay=6.0)
            render_note(buf, step * 0.075, 0.18, midi + 12, "sine", 0.18,
                        attack=0.003, release=0.1, decay=10.0)
        render_note(buf, 0.30, 0.16, 108, "sine", 0.22, attack=0.002,
                    release=0.12, decay=9.0)
        add_hat(buf, 0.0, 0.08, seed=51, length=0.2, decay=18.0)
    peak = max(abs(v) for v in buf) or 1.0
    scale = 0.72 / peak
    for i, value in enumerate(buf):
        buf[i] = math.tanh(value * scale * 1.05) * 0.98
    fade = min(FADE_SAMPLES, len(buf) // 4)
    for i in range(fade):
        gain = 0.5 - 0.5 * math.cos(math.pi * i / fade)
        buf[i] *= gain
        buf[len(buf) - 1 - i] *= gain
    return buf


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

def load_pieces() -> list[dict]:
    if not PIECES_PATH.exists():
        raise SystemExit(f"missing {PIECES_PATH}")
    pieces = json.loads(PIECES_PATH.read_text(encoding="utf-8"))
    if not isinstance(pieces, list) or len(pieces) != 20:
        raise SystemExit(f"{PIECES_PATH} must contain exactly 20 pieces")
    seen: set[str] = set()
    for piece in pieces:
        piece_id = piece["id"]
        if piece_id in seen:
            raise SystemExit(f"duplicate piece id: {piece_id}")
        seen.add(piece_id)
        genre = piece["genre"]
        if genre not in ("rock", "jazz", "electronic"):
            raise SystemExit(f"unknown genre for {piece_id}: {genre}")
        if "audioLayer" not in piece:
            piece["audioLayer"] = piece["layer"]
        expected = f"res://assets/audio/stems/{genre}/{piece_id}.ogg"
        stem_path = piece.get("stemPath", "")
        if not stem_path.startswith("res://assets/audio/stems/") or not stem_path.endswith(
            piece_id + ".ogg"
        ):
            print(f"  normalizing stemPath for {piece_id}: {stem_path or '<missing>'} -> {expected}")
            piece["stemPath"] = expected
    return pieces


def res_to_disk(res_path: str) -> Path:
    if not res_path.startswith("res://"):
        raise SystemExit(f"not a res:// path: {res_path}")
    return ROOT / res_path[len("res://"):]


def main() -> int:
    pieces = load_pieces()
    SFX_DIR.mkdir(parents=True, exist_ok=True)
    STEMS_DIR.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory(prefix="studio_run_audio_") as tmp:
        temp_dir = Path(tmp)

        print(f"== Studio Run Fase 2 audio generator ==")
        print(f"SR={SR} duration={DURATION:.3f}s samples={SAMPLES} tempo=80 BPM")
        print(f"Generating {len(pieces)} stems...")
        total_stem_bytes = 0
        stem_files: list[tuple[Path, Path]] = []
        for index, piece in enumerate(pieces, start=1):
            ogg_path = res_to_disk(piece["stemPath"])
            buf = make_stem(piece)
            render_and_encode(buf, ogg_path, temp_dir)
            size = ogg_path.stat().st_size
            total_stem_bytes += size
            stem_files.append((ogg_path, str(piece["stemPath"])))
            print(
                f"  [{index:02d}/20] {piece['genre']:<10} {piece['audioLayer']:<9} "
                f"{piece['id']:<28} {size / 1024.0:6.1f} KB"
            )

        print("Generating ambient noise...")
        noise_path = SFX_DIR / "studio_noise.ogg"
        render_and_encode(make_studio_noise(), noise_path, temp_dir)
        print(f"  studio_noise.ogg {noise_path.stat().st_size / 1024.0:6.1f} KB")

        print("Generating selection SFX...")
        sfx_bytes = noise_path.stat().st_size
        for kind in ("common", "rare", "legendary"):
            path = SFX_DIR / f"select_{kind}.ogg"
            render_and_encode(make_sfx(kind), path, temp_dir)
            sfx_bytes += path.stat().st_size
            print(f"  select_{kind}.ogg {path.stat().st_size / 1024.0:6.1f} KB")

    # Copy stems (only .ogg, relative structure preserved) for the future web replay.
    print(f"Copying stems to {WEB_STEMS_DIR} ...")
    for source, res_path in stem_files:
        rel = Path(res_path[len("res://assets/audio/stems/"):])
        target = WEB_STEMS_DIR / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target)

    total_bytes = total_stem_bytes + sfx_bytes
    print("")
    print(f"Stems total:     {total_stem_bytes / (1024 * 1024):.2f} MB")
    print(f"SFX total:       {sfx_bytes / (1024 * 1024):.2f} MB")
    print(f"Audio total:     {total_bytes / (1024 * 1024):.2f} MB")
    if total_bytes >= 4 * 1024 * 1024:
        print("ERROR: assets/audio exceeds 4 MB; lower the Vorbis quality.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
