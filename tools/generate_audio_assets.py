#!/usr/bin/env python3
"""Generate the Fase 3B backing tracks, instrument stems and beatmaps.

Everything is synthesised from scratch with the Python standard library
(``math``/``random``/``wave``/``struct``/``array``) and encoded to OGG/Vorbis
with ``ffmpeg -c:a libvorbis -q:a 3``.

Audio spec
----------
Three 8-bar loops, 4/4:

==================  =====  ===========  ==============
genre               BPM    beats        duration
==================  =====  ===========  ==============
rock                 96    32           20.000 s
jazz                112    32           17.142857 s
electronic          128    32           15.000 s
==================  =====  ===========  ==============

For every genre the generator writes:

* ``assets/audio/backing/backing_<genre>.ogg`` — full band bed.
* ``assets/audio/stems/<genre>/{drums,bass,guitar,keys}.ogg`` — 4 instrument
  stems with the exact duration of the backing track.
* ``data/beatmaps/<genre>_<instrument>.json`` — notes generated from the very
  same event timestamps used by the synthesiser:
  ``{ bpm, loopDuration, notes: [{ time, lane, duration }] }``.

The same 15 OGG files are copied flat to
``../mansion-instrumental/public/studio-run/audio/`` for the web build.

Usage:
    python3 tools/generate_audio_assets.py
"""

from __future__ import annotations

import array
import json
import math
import random
import shutil
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

# ---------------------------------------------------------------------------
# Paths and global constants
# ---------------------------------------------------------------------------

ROOT = Path(__file__).resolve().parent.parent
AUDIO_DIR = ROOT / "assets" / "audio"
BACKING_DIR = AUDIO_DIR / "backing"
STEMS_DIR = AUDIO_DIR / "stems"
BEATMAP_DIR = ROOT / "data" / "beatmaps"
WEB_AUDIO_DIR = (
    ROOT.parent / "mansion-instrumental" / "public" / "studio-run" / "audio"
)

SR = 44100
BARS = 8
BEATS_PER_BAR = 4
TOTAL_BEATS = BARS * BEATS_PER_BAR
FADE_SECONDS = 0.005
STEM_PEAK = 0.92
INSTRUMENTS = ("drums", "bass", "guitar", "keys")
TWO_PI = 2.0 * math.pi

# ---------------------------------------------------------------------------
# Harmony (one chord per bar, 8-bar loops)
# ---------------------------------------------------------------------------

ROCK_CHORDS = [
    {"name": "Em", "root": 40, "tones": [52, 55, 59], "third": 3},
    {"name": "G", "root": 43, "tones": [55, 59, 62], "third": 4},
    {"name": "Am", "root": 45, "tones": [57, 60, 64], "third": 3},
    {"name": "C", "root": 48, "tones": [60, 64, 67], "third": 4},
    {"name": "Em", "root": 40, "tones": [52, 55, 59], "third": 3},
    {"name": "G", "root": 43, "tones": [55, 59, 62], "third": 4},
    {"name": "Am", "root": 45, "tones": [57, 60, 64], "third": 3},
    {"name": "C", "root": 48, "tones": [60, 64, 67], "third": 4},
]

JAZZ_CHORDS = [
    {"name": "Dm7", "root": 38, "tones": [53, 57, 60, 64], "third": 3},
    {"name": "G7", "root": 43, "tones": [53, 57, 59, 62], "third": 4},
    {"name": "Cmaj7", "root": 48, "tones": [52, 55, 59, 62], "third": 4},
    {"name": "Cmaj7", "root": 48, "tones": [52, 55, 59, 62], "third": 4},
    {"name": "Dm7", "root": 38, "tones": [53, 57, 60, 64], "third": 3},
    {"name": "G7", "root": 43, "tones": [53, 57, 59, 62], "third": 4},
    {"name": "Cmaj7", "root": 48, "tones": [52, 55, 59, 62], "third": 4},
    {"name": "Cmaj7", "root": 48, "tones": [52, 55, 59, 62], "third": 4},
]

ELECTRONIC_CHORDS = [
    {"name": "Am", "root": 45, "tones": [57, 60, 64], "third": 3},
    {"name": "F", "root": 41, "tones": [53, 57, 60], "third": 4},
    {"name": "C", "root": 48, "tones": [55, 60, 64], "third": 4},
    {"name": "G", "root": 43, "tones": [55, 59, 62], "third": 4},
    {"name": "Am", "root": 45, "tones": [57, 60, 64], "third": 3},
    {"name": "F", "root": 41, "tones": [53, 57, 60], "third": 4},
    {"name": "C", "root": 48, "tones": [55, 60, 64], "third": 4},
    {"name": "G", "root": 43, "tones": [55, 59, 62], "third": 4},
]

GENRES = {
    "rock": {"bpm": 96, "chords": ROCK_CHORDS},
    "jazz": {"bpm": 112, "chords": JAZZ_CHORDS},
    "electronic": {"bpm": 128, "chords": ELECTRONIC_CHORDS},
}


def beat_duration(bpm: float) -> float:
    return 60.0 / float(bpm)


def loop_duration(bpm: float) -> float:
    return TOTAL_BEATS * beat_duration(bpm)


def midi_to_freq(note: int) -> float:
    return 440.0 * (2.0 ** ((float(note) - 69.0) / 12.0))


def zeros(count: int) -> array.array:
    return array.array("d", [0.0]) * count


def make_noise(count: int, seed: int = 0xC0FFEE) -> array.array:
    rng = random.Random(seed)
    return array.array("d", (rng.uniform(-1.0, 1.0) for _ in range(count)))


# ---------------------------------------------------------------------------
# Event model
# ---------------------------------------------------------------------------

def add_event(events: list[dict], bpm: float, start_beat: float, dur_beats: float,
              note: int, velocity: float, lane: int, kind: str) -> None:
    events.append({
        "time": round(start_beat * beat_duration(bpm), 6),
        "duration": round(dur_beats * beat_duration(bpm), 6),
        "note": int(note),
        "vel": float(velocity),
        "lane": int(lane) % 4,
        "kind": kind,
    })


def build_events(genre: str, instrument: str) -> list[dict]:
    spec = GENRES[genre]
    bpm = float(spec["bpm"])
    chords: list[dict] = spec["chords"]
    events: list[dict] = []

    for bar in range(BARS):
        b = bar * 4.0
        chord = chords[bar]
        root = int(chord["root"])
        tones = chord["tones"]

        if instrument == "drums":
            if genre == "rock":
                if bar % 4 == 0:
                    add_event(events, bpm, b, 1.5, 49, 0.55, 3, "crash")
                add_event(events, bpm, b, 0.12, 36, 0.95, 0, "kick")
                add_event(events, bpm, b + 2.0, 0.12, 36, 0.88, 0, "kick")
                if bar % 2 == 1:
                    add_event(events, bpm, b + 2.75, 0.10, 36, 0.65, 0, "kick")
                add_event(events, bpm, b + 1.0, 0.16, 38, 0.85, 1, "snare")
                add_event(events, bpm, b + 3.0, 0.16, 38, 0.92, 1, "snare")
                for hit in range(8):
                    add_event(events, bpm, b + hit * 0.5, 0.06, 42,
                              0.58 if hit % 2 == 0 else 0.42, 2, "hat")
            elif genre == "jazz":
                if bar % 4 == 0:
                    add_event(events, bpm, b, 1.0, 49, 0.45, 3, "crash")
                add_event(events, bpm, b, 0.10, 36, 0.50, 0, "kick")
                add_event(events, bpm, b + 2.667, 0.10, 36, 0.42, 0, "kick")
                add_event(events, bpm, b + 1.0, 0.08, 42, 0.32, 3, "hat")
                add_event(events, bpm, b + 3.0, 0.08, 42, 0.30, 3, "hat")
                for offset in (0.0, 0.667, 1.0, 1.667, 2.0, 2.667, 3.0, 3.667):
                    add_event(events, bpm, b + offset, 0.22, 51, 0.42,
                              2, "ride")
                if bar % 2 == 0:
                    add_event(events, bpm, b + 1.333, 0.12, 38, 0.48, 1, "snare")
                    add_event(events, bpm, b + 3.333, 0.12, 38, 0.42, 1, "snare")
                else:
                    add_event(events, bpm, b + 2.333, 0.12, 38, 0.46, 1, "snare")
            else:  # electronic
                if bar % 4 == 0:
                    add_event(events, bpm, b, 2.0, 49, 0.60, 3, "crash")
                for beat in range(4):
                    add_event(events, bpm, b + beat, 0.12, 36, 0.96, 0, "kick")
                add_event(events, bpm, b + 1.0, 0.14, 39, 0.72, 1, "clap")
                add_event(events, bpm, b + 3.0, 0.14, 39, 0.76, 1, "clap")
                for offset in (0.5, 1.5, 2.5, 3.5):
                    add_event(events, bpm, b + offset, 0.06, 42, 0.46, 2, "hat")
                add_event(events, bpm, b + 3.75, 0.25, 46, 0.30, 3, "openhat")
            continue

        if instrument == "bass":
            if genre == "rock":
                add_event(events, bpm, b, 0.45, root, 0.92, 0, "bass")
                add_event(events, bpm, b + 0.5, 0.40, root, 0.74, 0, "bass")
                add_event(events, bpm, b + 1.0, 0.45, root + 7, 0.84, 2, "bass")
                add_event(events, bpm, b + 1.5, 0.40, root, 0.74, 0, "bass")
                add_event(events, bpm, b + 2.0, 0.45, root, 0.90, 0, "bass")
                add_event(events, bpm, b + 2.5, 0.40, root + 7, 0.80, 2, "bass")
                add_event(events, bpm, b + 3.0, 0.90, root, 0.90, 0, "bass")
                add_event(events, bpm, b + 3.5, 0.40, root + 7, 0.72, 2, "bass")
            elif genre == "jazz":
                next_root = int(chords[(bar + 1) % BARS]["root"])
                third = root + int(chord["third"])
                fifth = root + 7
                approach = next_root - 1 if next_root >= root else next_root + 1
                for index, (note, lane) in enumerate((
                    (root, 0), (third, 1), (fifth, 2), (approach, 3)
                )):
                    add_event(events, bpm, b + index, 0.90, note,
                              0.82 - index * 0.03, lane, "bass")
            else:  # electronic
                add_event(events, bpm, b, 0.40, root, 0.94, 0, "bass")
                add_event(events, bpm, b + 0.75, 0.25, root, 0.70, 0, "bass")
                add_event(events, bpm, b + 1.5, 0.50, root + 7, 0.85, 2, "bass")
                add_event(events, bpm, b + 2.0, 0.40, root, 0.90, 0, "bass")
                add_event(events, bpm, b + 2.75, 0.25, root + 12, 0.70, 3, "bass")
                add_event(events, bpm, b + 3.0, 1.00, root, 0.88, 0, "bass")
            continue

        if instrument == "guitar":
            if genre == "rock":
                add_event(events, bpm, b, 2.00, root + 12, 0.90, 0, "guitar")
                add_event(events, bpm, b + 0.02, 1.95, root + 19, 0.78, 1, "guitar")
                add_event(events, bpm, b + 1.5, 0.50, root + 12, 0.82, 0, "guitar")
                add_event(events, bpm, b + 1.52, 0.46, root + 19, 0.70, 1, "guitar")
                add_event(events, bpm, b + 2.0, 0.50, root + 12, 0.86, 0, "guitar")
                add_event(events, bpm, b + 2.02, 0.46, root + 19, 0.74, 1, "guitar")
                add_event(events, bpm, b + 3.25, 0.75, root + 12, 0.90, 0, "guitar")
                add_event(events, bpm, b + 3.27, 0.72, root + 19, 0.78, 1, "guitar")
            elif genre == "jazz":
                for offset, duration in ((0.0, 1.20), (1.5, 0.80),
                                         (2.5, 1.00), (3.333, 0.50)):
                    for index, tone in enumerate(tones[:3]):
                        add_event(events, bpm, b + offset + index * 0.015,
                                  duration, tone, 0.62 - index * 0.05,
                                  index, "guitar")
            else:  # electronic
                arp = (0.0, 0.25, 0.75, 1.0, 1.25, 1.75, 2.0, 2.25, 3.0, 3.25)
                for index, offset in enumerate(arp):
                    tone = tones[index % len(tones)]
                    add_event(events, bpm, b + offset, 0.20, tone,
                              0.72 - (index % 3) * 0.06, index % 4, "guitar")
                for index, tone in enumerate(tones[:3]):
                    add_event(events, bpm, b + 2.5 + index * 0.012, 1.50, tone,
                              0.55, index, "guitar")
            continue

        # keys
        if genre == "rock":
            for index, tone in enumerate(tones[:3]):
                add_event(events, bpm, b, 1.90, tone, 0.56, index, "keys")
                add_event(events, bpm, b + 2.0, 1.60, tone, 0.50, index, "keys")
        elif genre == "jazz":
            for offset, duration in ((0.0, 2.2), (1.333, 0.8),
                                     (2.5, 1.4), (3.166, 0.6)):
                for index, tone in enumerate(tones[:4]):
                    add_event(events, bpm, b + offset + index * 0.012,
                              duration, tone, 0.54 - index * 0.04,
                              index, "keys")
        else:  # electronic
            for index, tone in enumerate(tones[:3]):
                add_event(events, bpm, b, 3.50, tone, 0.50, index, "keys")
            for offset in (0.5, 1.5, 2.5):
                for index, tone in enumerate(tones[:3]):
                    add_event(events, bpm, b + offset, 0.35, tone,
                              0.60 - index * 0.05, index, "keys")

    events.sort(key=lambda event: (event["time"], event["lane"]))
    return events


# ---------------------------------------------------------------------------
# DSP building blocks
# ---------------------------------------------------------------------------

NOISE = make_noise(int(22 * SR) + SR)


def _fade_edges(buf: array.array, seconds: float = FADE_SECONDS) -> None:
    count = max(1, int(seconds * SR))
    if count * 2 >= len(buf):
        return
    for i in range(count):
        gain = i / float(count)
        buf[i] *= gain
        buf[-1 - i] *= gain


def _prepare(raw: array.array, peak: float = STEM_PEAK) -> array.array:
    """Return a copy normalised to ``peak`` with 5 ms edge fades."""
    out = array.array("d", raw)
    max_abs = 0.0
    for value in out:
        if abs(value) > max_abs:
            max_abs = abs(value)
    if max_abs > 1e-9:
        gain = peak / max_abs
        for i in range(len(out)):
            out[i] *= gain
    _fade_edges(out)
    return out


def _write_wav(path: Path, buf: array.array) -> None:
    frames = array.array("h")
    append = frames.append
    for value in buf:
        if value > 1.0:
            value = 1.0
        elif value < -1.0:
            value = -1.0
        append(int(value * 32767.0))
    with wave.open(str(path), "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(SR)
        handle.writeframes(frames.tobytes())


def _encode_ogg(wav_path: Path, ogg_path: Path) -> None:
    ogg_path.parent.mkdir(parents=True, exist_ok=True)
    command = [
        "ffmpeg", "-y", "-loglevel", "error", "-i", str(wav_path),
        "-map_metadata", "-1", "-c:a", "libvorbis", "-q:a", "3", str(ogg_path),
    ]
    subprocess.run(command, check=True)


def render_ogg(buf: array.array, ogg_path: Path, temp_dir: Path) -> int:
    wav_path = temp_dir / (ogg_path.stem + ".wav")
    _write_wav(wav_path, buf)
    _encode_ogg(wav_path, ogg_path)
    wav_path.unlink(missing_ok=True)
    return ogg_path.stat().st_size


# ---------------------------------------------------------------------------
# Drums
# ---------------------------------------------------------------------------

def _render_drums(events: list[dict], total_samples: int, genre: str) -> array.array:
    out = zeros(total_samples)
    rng = random.Random(0xD00D + (0 if genre == "rock" else 7 if genre == "jazz" else 13))
    taper = {"rock": 1.0, "jazz": 0.72, "electronic": 1.15}[genre]

    for event in events:
        start = int(round(event["time"] * SR))
        if start >= total_samples:
            continue
        velocity = float(event["vel"]) * taper
        kind = str(event["kind"])
        noise_offset = (start * 7919) % (len(NOISE) - SR)

        if kind == "kick":
            length = min(total_samples - start, int(0.34 * SR))
            phase = 0.0
            prev = 0.0
            for i in range(length):
                t = i / SR
                freq = 45.0 + 95.0 * math.exp(-t / 0.045)
                phase += TWO_PI * freq / SR
                amp = math.exp(-t / 0.115)
                click = math.exp(-t / 0.0045) * NOISE[noise_offset + i] * 0.35
                value = math.sin(phase) * amp + click
                # Soft clip keeps the sub thump dense without crackling.
                out[start + i] += math.tanh(value * 1.7) * velocity * 0.62
            continue

        if kind in ("snare", "clap"):
            length = min(total_samples - start, int(0.30 * SR))
            phase = 0.0
            prev_x = 0.0
            prev_y = 0.0
            for i in range(length):
                t = i / SR
                phase += TWO_PI * 190.0 / SR
                body = math.sin(phase + 0.45 * math.sin(TWO_PI * 287.0 * t))
                body *= math.exp(-t / 0.095)
                x = NOISE[noise_offset + i]
                hp = 0.965 * (prev_y + x - prev_x)
                prev_x = x
                prev_y = hp
                noise = hp * math.exp(-t / (0.13 if kind == "clap" else 0.085))
                if kind == "clap":
                    noise *= 0.55 + 0.45 * math.sin(min(1.0, t / 0.02) * math.pi)
                    value = 0.18 * body + 0.95 * noise
                else:
                    value = 0.55 * body + 0.85 * noise
                out[start + i] += value * velocity * 0.55
            continue

        # hats / ride / crash: filtered noise + inharmonic metallic partials.
        if kind in ("crash",):
            length = min(total_samples - start, int(1.10 * SR))
            decay = 0.55
            cutoff = 0.55
        elif kind in ("openhat",):
            length = min(total_samples - start, int(0.55 * SR))
            decay = 0.22
            cutoff = 0.72
        elif kind == "ride":
            length = min(total_samples - start, int(0.35 * SR))
            decay = 0.20
            cutoff = 0.60
        else:
            length = min(total_samples - start, int(0.10 * SR))
            decay = 0.030
            cutoff = 0.80

        prev_x1 = prev_y1 = 0.0
        prev_x2 = prev_y2 = 0.0
        phases = [rng.uniform(0.0, TWO_PI) for _ in range(3)]
        for i in range(length):
            t = i / SR
            x = NOISE[noise_offset + i]
            # Two cascaded one-pole high-passes => bright, airy metal noise.
            hp1 = cutoff * (prev_y1 + x - prev_x1)
            prev_x1, prev_y1 = x, hp1
            hp2 = 0.90 * (prev_y2 + hp1 - prev_x2)
            prev_x2, prev_y2 = hp1, hp2
            metal = (
                math.sin(TWO_PI * 5231.0 * t + phases[0])
                + math.sin(TWO_PI * 6847.0 * t + phases[1])
                + math.sin(TWO_PI * 8123.0 * t + phases[2])
            ) / 3.0
            envelope = math.exp(-t / decay)
            value = (0.75 * hp2 + 0.30 * metal) * envelope
            out[start + i] += value * velocity * 0.40

    return out


# ---------------------------------------------------------------------------
# Bass
# ---------------------------------------------------------------------------

def _render_bass(events: list[dict], total_samples: int, genre: str) -> array.array:
    out = zeros(total_samples)
    cfg = {
        "rock": {"fm": 2.4, "saw": 0.34, "drive": 2.0, "decay": 0.16, "cut": 1100.0},
        "jazz": {"fm": 1.1, "saw": 0.12, "drive": 1.05, "decay": 0.22, "cut": 850.0},
        "electronic": {"fm": 3.4, "saw": 0.42, "drive": 2.6, "decay": 0.12, "cut": 1300.0},
    }[genre]
    lp_coef = 1.0 - math.exp(-TWO_PI * cfg["cut"] / SR)

    for event in events:
        start = int(round(event["time"] * SR))
        if start >= total_samples:
            continue
        freq = midi_to_freq(int(event["note"]))
        duration = float(event["duration"])
        length = min(total_samples - start,
                     int((duration + 0.12) * SR), int(1.25 * SR))
        velocity = float(event["vel"])
        phase = 0.0
        lp = 0.0
        for i in range(length):
            t = i / SR
            phase += TWO_PI * freq / SR
            fm_index = cfg["fm"] * math.exp(-t / 0.055) + 0.35
            fm_value = math.sin(phase + fm_index * math.sin(2.0 * phase))
            saw = 0.0
            for harmonic in range(1, 6):
                saw += math.sin(harmonic * phase) / harmonic
            saw *= cfg["saw"]
            attack = min(1.0, t / 0.006)
            body = 0.58 + 0.42 * math.exp(-t / cfg["decay"])
            if t < duration:
                release = 1.0
            else:
                release = max(0.0, 1.0 - (t - duration) / 0.06)
            value = math.tanh(cfg["drive"] * (fm_value * 0.75 + saw)) * 0.42
            value += NOISE[i % len(NOISE)] * math.exp(-t / 0.004) * 0.05
            lp += lp_coef * (value - lp)
            out[start + i] += lp * attack * body * release * velocity

    return out


# ---------------------------------------------------------------------------
# Guitar (Karplus-Strong + soft tube drive)
# ---------------------------------------------------------------------------

def _ks_note(freq: float, length: int, rng: random.Random,
             damping: float) -> array.array:
    period = max(2, int(round(SR / max(freq, 20.0))))
    buffer = [rng.uniform(-1.0, 1.0) for _ in range(period)]
    # Pre-filter the excitation for a warmer pluck.
    for i in range(period):
        buffer[i] = 0.55 * buffer[i] + 0.45 * buffer[(i + 1) % period]
    result = zeros(length)
    index = 0
    for i in range(length):
        value = buffer[index]
        nxt = buffer[(index + 1) % period]
        buffer[index] = (value + nxt) * 0.5 * damping
        result[i] = value
        index += 1
        if index == period:
            index = 0
    return result


def _render_guitar(events: list[dict], total_samples: int,
                   genre: str) -> array.array:
    out = zeros(total_samples)
    cfg = {
        "rock": {"damping": 0.9955, "drive": 2.2, "cut": 3600.0, "gain": 0.34},
        "jazz": {"damping": 0.9972, "drive": 1.05, "cut": 6200.0, "gain": 0.40},
        "electronic": {"damping": 0.9945, "drive": 1.7, "cut": 4600.0, "gain": 0.32},
    }[genre]
    rng = random.Random(0x60A7 + (0 if genre == "rock" else 3 if genre == "jazz" else 9))
    lp_coef = 1.0 - math.exp(-TWO_PI * cfg["cut"] / SR)

    for event in events:
        start = int(round(event["time"] * SR))
        if start >= total_samples:
            continue
        duration = float(event["duration"])
        length = min(total_samples - start,
                     int((duration + 0.10) * SR), int(1.5 * SR))
        if length <= 0:
            continue
        frequency = midi_to_freq(int(event["note"]))
        body = _ks_note(frequency, length,
                        random.Random(rng.getrandbits(32)), cfg["damping"])
        fade_start = int(duration * SR)
        release = max(1, int(0.10 * SR))
        velocity = float(event["vel"])
        for i in range(length):
            value = body[i]
            if i > fade_start:
                value *= max(0.0, 1.0 - (i - fade_start) / release)
            out[start + i] += value * velocity
        # Pick noise transient.
        click_len = min(length, int(0.006 * SR))
        click_offset = (start * 3571) % (len(NOISE) - SR)
        for i in range(click_len):
            out[start + i] += NOISE[click_offset + i] * math.exp(-i / (0.0015 * SR)) * 0.14

    # Amplifier stage: soft tanh drive then low-pass (speaker/cab).
    lp = 0.0
    drive = cfg["drive"]
    gain = cfg["gain"]
    for i in range(total_samples):
        driven = math.tanh(out[i] * drive) * gain
        lp += lp_coef * (driven - lp)
        out[i] = lp
    return out


# ---------------------------------------------------------------------------
# Electric piano / keys (FM + chorus)
# ---------------------------------------------------------------------------

def _render_keys(events: list[dict], total_samples: int,
                 genre: str) -> array.array:
    out = zeros(total_samples)
    cfg = {
        "rock": {"body": 0.62, "tine": 0.20, "bell": 0.10, "decay": 0.55,
                 "mod": 1.6, "chorus": 0.18},
        "jazz": {"body": 0.58, "tine": 0.42, "bell": 0.06, "decay": 0.62,
                 "mod": 2.1, "chorus": 0.34},
        "electronic": {"body": 0.48, "tine": 0.55, "bell": 0.16, "decay": 0.42,
                       "mod": 3.0, "chorus": 0.22},
    }[genre]

    for event in events:
        start = int(round(event["time"] * SR))
        if start >= total_samples:
            continue
        freq = midi_to_freq(int(event["note"]))
        duration = float(event["duration"])
        length = min(total_samples - start,
                     int((duration + 0.18) * SR), int(1.6 * SR))
        velocity = float(event["vel"])
        phase = 0.0
        for i in range(length):
            t = i / SR
            phase += TWO_PI * freq / SR
            bright = math.exp(-t / 0.045)
            index = cfg["mod"] * (0.20 + 0.80 * bright)
            tine = math.sin(phase * 7.0 + index * math.sin(phase))
            body = math.sin(phase + 0.75 * math.sin(phase * 1.0013))
            bell = math.sin(phase * 2.0 + 0.4)
            value = (cfg["body"] * body + cfg["tine"] * tine * bright
                     + cfg["bell"] * bell * bright)
            attack = min(1.0, t / 0.004)
            sustain = 0.34 + 0.66 * math.exp(-t / cfg["decay"])
            if t < duration:
                release = 1.0
            else:
                release = max(0.0, 1.0 - (t - duration) / 0.10)
            out[start + i] += value * attack * sustain * release * velocity

    # Time-varying delay (chorus) for the warm electric-piano body.
    mix = cfg["chorus"]
    base_delay = 0.012 * SR
    depth = 0.0028 * SR
    chorused = zeros(total_samples)
    for i in range(total_samples):
        delay = base_delay + depth * math.sin(TWO_PI * 0.45 * i / SR)
        position = i - delay
        if position >= 1.0:
            j = int(position)
            frac = position - j
            chorused[i] = out[j] * (1.0 - frac) + out[j + 1] * frac
        else:
            chorused[i] = out[i]
    for i in range(total_samples):
        out[i] = out[i] * (1.0 - mix) + chorused[i] * mix
    return out


RENDERERS = {
    "drums": _render_drums,
    "bass": _render_bass,
    "guitar": _render_guitar,
    "keys": _render_keys,
}


# ---------------------------------------------------------------------------
# Backing mix
# ---------------------------------------------------------------------------

def _mix_backing(raw: dict[str, array.array], total_samples: int) -> array.array:
    gains = {"drums": 0.95, "bass": 0.82, "guitar": 0.50, "keys": 0.58}
    out = zeros(total_samples)
    for instrument, gain in gains.items():
        stem = raw[instrument]
        for i in range(total_samples):
            out[i] += stem[i] * gain
    # Gentle bus saturation glues the band together.
    for i in range(total_samples):
        out[i] = math.tanh(out[i] * 0.85)
    return out


# ---------------------------------------------------------------------------
# Beatmaps and output
# ---------------------------------------------------------------------------

def write_beatmap(genre: str, instrument: str, events: list[dict]) -> Path:
    bpm = float(GENRES[genre]["bpm"])
    payload = {
        "bpm": int(bpm),
        "loopDuration": round(loop_duration(bpm), 6),
        "notes": [
            {
                "time": event["time"],
                "lane": int(event["lane"]),
                "duration": event["duration"],
            }
            for event in events
        ],
    }
    path = BEATMAP_DIR / f"{genre}_{instrument}.json"
    path.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n",
                    encoding="utf-8")
    return path


def main() -> int:
    if shutil.which("ffmpeg") is None:
        raise SystemExit("ffmpeg is required to encode OGG/Vorbis")

    BACKING_DIR.mkdir(parents=True, exist_ok=True)
    STEMS_DIR.mkdir(parents=True, exist_ok=True)
    BEATMAP_DIR.mkdir(parents=True, exist_ok=True)

    print("== Studio Run Fase 3B audio generator ==")
    print(f"SR={SR} bars={BARS} beats/bar={BEATS_PER_BAR}")
    print("")

    web_copies: list[tuple[Path, str]] = []
    audio_bytes = 0

    with tempfile.TemporaryDirectory(prefix="studio_run_fase3b_") as tmp:
        temp_dir = Path(tmp)

        for genre in GENRES:
            bpm = float(GENRES[genre]["bpm"])
            duration = loop_duration(bpm)
            total_samples = int(round(duration * SR))
            print(f"[{genre}] {bpm:.0f} BPM · {duration:.6f} s · "
                  f"{total_samples} samples")

            raw: dict[str, array.array] = {}
            for instrument in INSTRUMENTS:
                events = build_events(genre, instrument)
                buffer = RENDERERS[instrument](events, total_samples, genre)
                raw[instrument] = buffer
                stem_path = STEMS_DIR / genre / f"{instrument}.ogg"
                size = render_ogg(_prepare(buffer), stem_path, temp_dir)
                audio_bytes += size
                write_beatmap(genre, instrument, events)
                print(f"  stem {instrument:<6} {size / 1024.0:7.1f} KB · "
                      f"{len(events):3d} notes")
                web_copies.append((stem_path, f"{genre}_{instrument}.ogg"))

            backing = _mix_backing(raw, total_samples)
            backing_path = BACKING_DIR / f"backing_{genre}.ogg"
            size = render_ogg(_prepare(backing, 0.90), backing_path, temp_dir)
            audio_bytes += size
            print(f"  backing         {size / 1024.0:7.1f} KB")
            web_copies.append((backing_path, backing_path.name))
            print("")

    WEB_AUDIO_DIR.mkdir(parents=True, exist_ok=True)
    for source, flat_name in web_copies:
        shutil.copy2(source, WEB_AUDIO_DIR / flat_name)
    print(f"Copied {len(web_copies)} OGG files to {WEB_AUDIO_DIR}")

    images_dir = ROOT / "assets" / "images"
    image_bytes = 0
    if images_dir.is_dir():
        for path in images_dir.rglob("*"):
            if path.is_file():
                image_bytes += path.stat().st_size

    combined = audio_bytes + image_bytes
    print("")
    print(f"Audio (15 OGG):     {audio_bytes / (1024 * 1024):.2f} MB")
    print(f"Images:             {image_bytes / (1024 * 1024):.2f} MB")
    print(f"Combined:           {combined / (1024 * 1024):.2f} MB "
          f"(budget 5.5 MB)")

    if combined >= int(5.5 * 1024 * 1024):
        print("ERROR: assets/audio + assets/images exceed 5.5 MB.",
              file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
