#!/usr/bin/env python3
"""Generate the Studio Run: Guitar Flash Edition soundtrack.

Everything is synthesised from scratch with the Python standard library and
encoded to OGG/Vorbis with ``ffmpeg -c:a libvorbis -q:a 2``.

Audio spec
----------
Twelve original multi-genre loops (4/4). Each loop lasts 18-24 s and is written twice:

* ``assets/audio/songs/backing_<songId>.ogg`` — rock drums + picked bass +
  distorted rhythm power chords.
* ``assets/audio/songs/lead_<songId>.ogg`` — thick distorted lead guitar with
  pinch harmonics, vibrato on long notes and a short slapback delay.

For each song and difficulty a millisecond-accurate beatmap is written to
``data/beatmaps/<songId>_<difficulty>.json``:

``{ bpm, loopDuration, notes: [{ time, lane, duration }] }``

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
SONGS_DIR = AUDIO_DIR / "songs"
LEGACY_BACKING_DIR = AUDIO_DIR / "backing"
LEGACY_STEMS_DIR = AUDIO_DIR / "stems"
BEATMAP_DIR = ROOT / "data" / "beatmaps"
WEB_SONGS_DIR = (
    ROOT.parent / "mansion_instrumental" / "public" / "studio-run" / "audio" / "songs"
)
WEB_AUDIO_ROOT = ROOT.parent / "mansion_instrumental" / "public" / "studio-run" / "audio"

SR = 44100
BEATS_PER_BAR = 4
FADE_SECONDS = 0.005
STEM_PEAK = 0.92
TWO_PI = 2.0 * math.pi
DIFFICULTIES = ("easy", "normal", "hard", "expert")


def chord(root: int, third: int, fifth: int) -> dict:
    """Small helper: chord root, third and fifth as MIDI numbers."""
    return {
        "root": root,
        "third": root + third,
        "fifth": root + fifth,
        "tones": [root + 12, root + 12 + third, root + 12 + fifth],
    }


E_MINOR = chord(40, 3, 7)
G_MAJOR = chord(43, 4, 7)
A_MINOR = chord(45, 3, 7)
B_MAJOR = chord(47, 4, 7)
B_MINOR = chord(47, 3, 7)
C_MAJOR = chord(36, 4, 7)
D_MAJOR = chord(38, 4, 7)
D_MINOR = chord(38, 3, 7)
E_MAJOR = chord(40, 4, 7)
F_MAJOR = chord(41, 4, 7)
G_MINOR = chord(43, 3, 7)
A_MAJOR = chord(45, 4, 7)
D5_ROOT = chord(38, 3, 7)
A5_ROOT = chord(33, 4, 7)
B5_MINOR = chord(35, 3, 7)
FS_MINOR = chord(30, 3, 7)

ALL_DIFFICULTIES = ("easy", "normal", "hard", "expert")

# 12 multi-genre songs. Each loop lasts 18-24 s (9-12 bars at its BPM).
SONGS = [
    {
        "id": "smoke_classic",
        "bpm": 112,
        "bars": 9,
        "style": "classic",
        "difficulties": ALL_DIFFICULTIES,
        "chords": [E_MINOR, G_MAJOR, A_MINOR, E_MINOR],
    },
    {
        "id": "back_thunder",
        "bpm": 122,
        "bars": 10,
        "style": "arena",
        "difficulties": ALL_DIFFICULTIES,
        "chords": [A_MAJOR, E_MAJOR, D_MAJOR, A_MAJOR],
    },
    {
        "id": "hotel_solo",
        "bpm": 86,
        "bars": 7,
        "style": "ballad",
        "difficulties": ALL_DIFFICULTIES,
        "chords": [A_MINOR, F_MAJOR, C_MAJOR, G_MAJOR, A_MINOR, E_MAJOR, A_MINOR],
    },
    {
        "id": "sweet_lead",
        "bpm": 126,
        "bars": 10,
        "style": "sweet80",
        "difficulties": ALL_DIFFICULTIES,
        "chords": [D_MAJOR, C_MAJOR, G_MAJOR, D_MAJOR],
    },
    {
        "id": "master_metal",
        "bpm": 148,
        "bars": 12,
        "style": "metal",
        "difficulties": ALL_DIFFICULTIES,
        "chords": [E_MINOR, F_MAJOR, G_MAJOR, E_MINOR],
    },
    {
        "id": "iron_gallop",
        "bpm": 138,
        "bars": 11,
        "style": "power",
        "difficulties": ALL_DIFFICULTIES,
        "chords": [E_MINOR, C_MAJOR, D_MAJOR, B_MINOR],
    },
    {
        "id": "musica_ligera",
        "bpm": 124,
        "bars": 10,
        "style": "latin",
        "difficulties": ALL_DIFFICULTIES,
        "chords": [A_MINOR, F_MAJOR, C_MAJOR, G_MAJOR],
    },
    {
        "id": "persiana_neon",
        "bpm": 118,
        "bars": 10,
        "style": "neon",
        "difficulties": ALL_DIFFICULTIES,
        "chords": [D_MINOR, G_MINOR, A_MAJOR, D_MINOR],
    },
    {
        "id": "basket_punk",
        "bpm": 160,
        "bars": 12,
        "style": "punk",
        "difficulties": ALL_DIFFICULTIES,
        "chords": [A_MAJOR, D_MAJOR, E_MAJOR, A_MAJOR],
    },
    {
        "id": "smells_grunge",
        "bpm": 116,
        "bars": 10,
        "style": "grunge",
        "difficulties": ALL_DIFFICULTIES,
        "chords": [FS_MINOR, A_MAJOR, E_MAJOR, FS_MINOR],
    },
    {
        "id": "pop_anthem",
        "bpm": 128,
        "bars": 10,
        "style": "pop",
        "difficulties": ALL_DIFFICULTIES,
        "chords": [C_MAJOR, G_MAJOR, A_MINOR, F_MAJOR],
    },
    {
        "id": "canon_shred",
        "bpm": 132,
        "bars": 11,
        "style": "neoclassical",
        "difficulties": ALL_DIFFICULTIES,
        "chords": [D_MAJOR, A5_ROOT, B5_MINOR, FS_MINOR, G_MAJOR, D_MAJOR, G_MAJOR, A5_ROOT],
    },
]


def beat_duration(bpm: float) -> float:
    return 60.0 / float(bpm)


def loop_duration(song: dict) -> float:
    return song["bars"] * BEATS_PER_BAR * beat_duration(song["bpm"])


def midi_to_freq(note: int) -> float:
    return 440.0 * (2.0 ** ((float(note) - 69.0) / 12.0))


def zeros(count: int) -> array.array:
    return array.array("d", [0.0]) * count


def make_noise(count: int, seed: int = 0xC0FFEE) -> array.array:
    rng = random.Random(seed)
    return array.array("d", (rng.uniform(-1.0, 1.0) for _ in range(count)))


NOISE = make_noise(int(24 * SR) + SR)


# ---------------------------------------------------------------------------
# Event model
# ---------------------------------------------------------------------------

def add_event(events: list[dict], bpm: float, start_beat: float, dur_beats: float,
              note: int, velocity: float, lane: int, kind: str,
              accent: bool = False) -> None:
    events.append({
        "time": round(start_beat * beat_duration(bpm), 6),
        "duration": round(dur_beats * beat_duration(bpm), 6),
        "dur_beats": float(dur_beats),
        "note": int(note),
        "vel": float(velocity),
        "lane": int(lane) % 4,
        "kind": kind,
        "accent": bool(accent),
    })


def _lead_scale(chord_data: dict, style: str) -> list[int]:
    root = int(chord_data["root"]) + 24
    third = int(chord_data["third"])
    fifth = int(chord_data["fifth"])
    if style in ("metal", "power"):
        # Phrygian / harmonic-minor colour for metal soloing.
        return [root, root + 1, root + 4, root + 5, root + 7, root + 8, root + 11, root + 12]
    if style == "neoclassical":
        return [
            root, root + 2, root + 3, root + 5, root + 7, root + 8,
            root + 10, root + 12, root + 14, root + 15,
        ]
    if style == "latin":
        # Harmonic minor: the Spanish/latin-rock signature.
        return [root, root + 2, root + 3, root + 5, root + 7, root + 8,
                root + 11, root + 12, root + 14]
    if style == "neon":
        # Dorian mode for the neon-latin groove.
        return [root, root + 2, root + 3, root + 5, root + 7, root + 9,
                root + 10, root + 12, root + 14]
    if style in ("arena", "pop", "punk"):
        return [root, root + 2, root + 4, root + 5, root + 7, root + 9,
                root + 12, root + 14, root + 16]
    if style == "grunge":
        return [root, root + 3, root + 5, root + 6, root + 7, root + 10,
                root + 12, root + 15]
    if third == root + 15:
        # Minor colour: minor pentatonic + blue note.
        return [root, root + 3, root + 5, root + 7, root + 10, root + 12, root + 15]
    return [root, root + 2, root + 4, root + 7, root + 9, root + 12, root + 14]


def build_lead_events(song: dict) -> list[dict]:
    bpm = float(song["bpm"])
    style = str(song["style"])
    events: list[dict] = []
    index = 0
    for bar in range(int(song["bars"])):
        b = bar * 4.0
        chord_data = song["chords"][bar % len(song["chords"])]
        scale = _lead_scale(chord_data, style)

        if style == "classic":
            pattern = (
                (0.00, 0, 0.44, True), (0.50, 0, 0.38, False),
                (1.00, 0, 0.40, False), (1.50, 1, 0.38, False),
                (2.00, 2, 0.44, True), (2.50, 2, 0.38, False),
                (3.00, 3, 0.38, False), (3.50, 4, 0.34, False),
            )
        elif style == "ballad":
            pattern = (
                (0.00, 0, 0.46, True), (0.50, 2, 0.44, False),
                (1.00, 4, 0.44, False), (1.50, 2, 0.44, False),
                (2.00, 1, 0.90, True), (3.00, 3, 0.44, False),
                (3.50, 2, 0.44, False),
            )
        elif style == "sweet":
            pattern = (
                (0.00, 0, 0.20, True), (0.25, 2, 0.18, False),
                (0.50, 4, 0.18, False), (0.75, 2, 0.18, False),
                (1.00, 1, 0.20, False), (1.25, 3, 0.18, False),
                (1.50, 5, 0.18, False), (1.75, 3, 0.18, False),
                (2.00, 2, 0.42, True), (2.50, 4, 0.18, False),
                (2.75, 5, 0.18, False), (3.00, 3, 0.18, False),
                (3.25, 2, 0.18, False), (3.50, 1, 0.18, False),
                (3.75, 0, 0.18, False),
            )
        elif style == "tapping":
            pattern = (
                (0.00, 5, 0.20, True), (0.25, 4, 0.16, False),
                (0.50, 5, 0.16, False), (0.75, 6, 0.16, False),
                (1.00, 4, 0.34, True), (1.50, 5, 0.16, False),
                (1.75, 4, 0.16, False), (2.00, 3, 0.20, False),
                (2.25, 4, 0.16, False), (2.50, 5, 0.16, False),
                (2.75, 4, 0.16, False), (3.00, 2, 0.44, True),
                (3.50, 3, 0.16, False), (3.75, 4, 0.16, False),
            )
        elif style == "metal":
            pattern = (
                (0.00, 0, 0.16, True), (0.25, 0, 0.12, False),
                (0.50, 0, 0.12, False), (0.75, 1, 0.12, False),
                (1.00, 0, 0.16, True), (1.25, 0, 0.12, False),
                (1.50, 2, 0.12, False), (1.75, 0, 0.12, False),
                (2.00, 0, 0.16, True), (2.25, 1, 0.12, False),
                (2.50, 0, 0.12, False), (2.75, 2, 0.12, False),
                (3.00, 3, 0.16, False), (3.25, 2, 0.12, False),
                (3.50, 1, 0.12, False), (3.75, 0, 0.12, False),
            )
        elif style == "arena":
            pattern = (
                (0.00, 0, 0.90, True), (1.00, 2, 0.44, False),
                (1.50, 1, 0.40, False), (2.00, 3, 0.90, True),
                (3.00, 4, 0.44, False), (3.50, 5, 0.40, False),
            )
        elif style == "sweet80":
            pattern = (
                (0.00, 0, 0.20, True), (0.25, 2, 0.18, False),
                (0.50, 4, 0.18, False), (0.75, 2, 0.18, False),
                (1.00, 1, 0.20, False), (1.25, 3, 0.18, False),
                (1.50, 5, 0.18, False), (1.75, 3, 0.18, False),
                (2.00, 2, 0.42, True), (2.50, 4, 0.18, False),
                (2.75, 5, 0.18, False), (3.00, 3, 0.18, False),
                (3.25, 2, 0.18, False), (3.50, 1, 0.18, False),
                (3.75, 0, 0.18, False),
            )
        elif style == "power":
            pattern = []
            indexes = (0, 0, 1, 2, 0, 0, 1, 2, 3, 3, 2, 1, 0, 2, 4, 5)
            for step, scale_index in enumerate(indexes):
                accent = step % 4 == 0
                pattern.append((step * 0.25, scale_index, 0.20 if accent else 0.12, accent))
        elif style == "latin":
            pattern = (
                (0.00, 0, 0.46, True), (0.75, 2, 0.22, False),
                (1.50, 3, 0.22, False), (2.00, 4, 0.46, True),
                (2.75, 5, 0.22, False), (3.25, 4, 0.22, False),
                (3.75, 2, 0.18, False),
            )
        elif style == "neon":
            pattern = (
                (0.00, 0, 0.22, True), (0.50, 3, 0.20, False),
                (1.00, 5, 0.20, False), (1.50, 3, 0.20, False),
                (2.00, 1, 0.42, True), (2.75, 4, 0.20, False),
                (3.25, 6, 0.20, False), (3.75, 4, 0.18, False),
            )
        elif style == "punk":
            pattern = tuple(
                (step * 0.5, (0, 2, 4, 2, 5, 4, 2, 0)[step],
                 0.22 if step % 4 == 0 else 0.18, step % 4 == 0)
                for step in range(8)
            )
        elif style == "grunge":
            pattern = (
                (0.00, 0, 0.88, True), (1.50, 2, 0.24, False),
                (2.00, 3, 0.88, True), (3.50, 1, 0.24, False),
            )
        elif style == "pop":
            pattern = (
                (0.00, 0, 0.44, True), (0.50, 2, 0.20, False),
                (1.00, 4, 0.44, False), (1.75, 3, 0.20, False),
                (2.00, 2, 0.44, True), (2.50, 5, 0.20, False),
                (3.00, 4, 0.44, False), (3.50, 6, 0.20, False),
            )
        else:  # neoclassical
            pattern = []
            indexes = (0, 2, 4, 6, 7, 6, 4, 2, 0, 2, 4, 6, 8, 6, 4, 2)
            for step, scale_index in enumerate(indexes):
                accent = step % 4 == 0
                pattern.append((step * 0.25, scale_index, 0.20 if accent else 0.16, accent))

        for offset, scale_index, dur, accent in pattern:
            note = scale[scale_index % len(scale)]
            lane = (note + index) % 4
            add_event(events, bpm, b + offset, dur, note,
                      0.92 if accent else 0.74, lane, "lead", accent)
            index += 1

    events.sort(key=lambda event: (event["time"], event["lane"]))
    return events


def build_drums(song: dict) -> list[dict]:
    bpm = float(song["bpm"])
    style = str(song["style"])
    events: list[dict] = []
    for bar in range(int(song["bars"])):
        b = bar * 4.0
        if bar % 4 == 0:
            add_event(events, bpm, b, 1.4, 49, 0.62, 3, "crash")
        if style == "ballad":
            add_event(events, bpm, b, 0.12, 36, 0.86, 0, "kick")
            add_event(events, bpm, b + 2.5, 0.12, 36, 0.72, 0, "kick")
            add_event(events, bpm, b + 2.0, 0.16, 38, 0.82, 1, "snare")
            for beat in range(4):
                add_event(events, bpm, b + beat, 0.08, 42, 0.40, 2, "hat")
            for offset in (0.0, 0.667, 1.333, 2.0, 2.667, 3.333):
                add_event(events, bpm, b + offset, 0.20, 51, 0.34, 3, "ride")
        elif style == "arena":
            for beat in (0.0, 2.0):
                add_event(events, bpm, b + beat, 0.12, 36, 0.96, 0, "kick")
            add_event(events, bpm, b + 3.5, 0.10, 36, 0.70, 0, "kick")
            for beat in (1.0, 3.0):
                add_event(events, bpm, b + beat, 0.16, 38, 0.94, 1, "snare")
            for step in range(8):
                add_event(events, bpm, b + step * 0.5, 0.05, 42,
                          0.56 if step % 2 == 0 else 0.42, 2, "hat")
            if bar % 2 == 1:
                for index, tom in enumerate((45, 47, 50)):
                    add_event(events, bpm, b + 3.0 + index * 0.25, 0.10,
                              tom, 0.72 - index * 0.06, 3, "tom")
        elif style == "power":
            for step in range(8):
                add_event(events, bpm, b + step * 0.5, 0.09, 36,
                          0.96 if step % 2 == 0 else 0.82, 0, "kick")
            add_event(events, bpm, b + 1.0, 0.14, 38, 0.94, 1, "snare")
            add_event(events, bpm, b + 3.0, 0.14, 38, 0.98, 1, "snare")
            for step in range(8):
                add_event(events, bpm, b + step * 0.5, 0.05, 42,
                          0.54 if step % 2 == 0 else 0.40, 2, "hat")
        elif style == "punk":
            for beat in (0.0, 1.0, 2.0, 3.0):
                add_event(events, bpm, b + beat, 0.10, 36, 0.96, 0, "kick")
            for beat in (1.0, 3.0):
                add_event(events, bpm, b + beat, 0.14, 38, 0.98, 1, "snare")
            for step in range(8):
                add_event(events, bpm, b + step * 0.5, 0.05, 42,
                          0.58 if step % 2 == 0 else 0.44, 2, "hat")
        elif style == "grunge":
            add_event(events, bpm, b, 0.12, 36, 0.98, 0, "kick")
            add_event(events, bpm, b + 2.5, 0.12, 36, 0.80, 0, "kick")
            add_event(events, bpm, b + 2.0, 0.18, 38, 0.98, 1, "snare")
            for beat in range(4):
                add_event(events, bpm, b + beat, 0.06, 42, 0.38, 2, "hat")
        elif style == "latin":
            add_event(events, bpm, b, 0.12, 36, 0.92, 0, "kick")
            add_event(events, bpm, b + 2.5, 0.12, 36, 0.76, 0, "kick")
            for beat in (1.0, 3.0):
                add_event(events, bpm, b + beat, 0.15, 38, 0.86, 1, "snare")
            for step in range(16):
                add_event(events, bpm, b + step * 0.25, 0.04, 42,
                          0.50 if step % 4 == 0 else 0.28, 2, "hat")
            for offset in (0.5, 1.5, 2.5, 3.5):
                add_event(events, bpm, b + offset, 0.16, 51, 0.30, 3, "ride")
        elif style == "neon":
            add_event(events, bpm, b, 0.12, 36, 0.94, 0, "kick")
            add_event(events, bpm, b + 2.25, 0.10, 36, 0.74, 0, "kick")
            for beat in (1.0, 3.0):
                add_event(events, bpm, b + beat, 0.15, 38, 0.90, 1, "snare")
            for step in range(8):
                add_event(events, bpm, b + step * 0.5, 0.05, 42,
                          0.52 if step % 2 == 0 else 0.38, 2, "hat")
        elif style == "pop":
            for beat in (0.0, 1.0, 2.0, 3.0):
                add_event(events, bpm, b + beat, 0.10, 36, 0.90, 0, "kick")
            for beat in (1.0, 3.0):
                add_event(events, bpm, b + beat, 0.15, 38, 0.92, 1, "snare")
            for step in range(8):
                add_event(events, bpm, b + step * 0.5, 0.05, 42,
                          0.52 if step % 2 == 0 else 0.38, 2, "hat")
        elif style == "metal":
            for beat in (0.0, 0.5, 1.0, 2.0, 2.5, 3.0, 3.5):
                add_event(events, bpm, b + beat, 0.10, 36, 0.96, 0, "kick")
            add_event(events, bpm, b + 1.0, 0.14, 38, 0.92, 1, "snare")
            add_event(events, bpm, b + 3.0, 0.14, 38, 0.95, 1, "snare")
            for step in range(8):
                add_event(events, bpm, b + step * 0.5, 0.05, 42,
                          0.52 if step % 2 == 0 else 0.38, 2, "hat")
        elif style == "tapping":
            for beat in (0.0, 0.5, 1.0, 2.0, 2.5, 3.0):
                add_event(events, bpm, b + beat, 0.10, 36, 0.94, 0, "kick")
            add_event(events, bpm, b + 1.0, 0.14, 38, 0.90, 1, "snare")
            add_event(events, bpm, b + 3.0, 0.14, 38, 0.94, 1, "snare")
            for step in range(8):
                add_event(events, bpm, b + step * 0.5, 0.05, 42,
                          0.50 if step % 2 == 0 else 0.36, 2, "hat")
        else:  # classic / sweet / neoclassical rock
            add_event(events, bpm, b, 0.12, 36, 0.94, 0, "kick")
            add_event(events, bpm, b + 2.0, 0.12, 36, 0.88, 0, "kick")
            if bar % 2 == 1:
                add_event(events, bpm, b + 2.75, 0.10, 36, 0.66, 0, "kick")
            add_event(events, bpm, b + 1.0, 0.16, 38, 0.86, 1, "snare")
            add_event(events, bpm, b + 3.0, 0.16, 38, 0.92, 1, "snare")
            for step in range(8):
                add_event(events, bpm, b + step * 0.5, 0.05, 42,
                          0.54 if step % 2 == 0 else 0.40, 2, "hat")
    return events


def build_bass(song: dict) -> list[dict]:
    bpm = float(song["bpm"])
    style = str(song["style"])
    events: list[dict] = []
    for bar in range(int(song["bars"])):
        b = bar * 4.0
        root = int(song["chords"][bar % len(song["chords"])]["root"])
        fifth = root + 7
        if style == "ballad":
            pattern = ((0.0, root, 0.90, 0.90), (1.0, root, 0.90, 0.72),
                       (2.0, fifth, 0.90, 0.78), (3.0, root, 0.90, 0.86))
        elif style == "metal":
            pattern = tuple(
                (step * 0.5, root if step % 2 == 0 else fifth, 0.32,
                 0.92 if step % 2 == 0 else 0.78)
                for step in range(8)
            )
        elif style == "power":
            pattern = tuple(
                (step * 0.25, root if step < 4 else fifth, 0.18,
                 0.94 if step % 4 == 0 else 0.74)
                for step in range(8)
            )
        elif style == "punk":
            pattern = tuple(
                (step * 0.5, root if step % 2 == 0 else fifth, 0.26,
                 0.92 if step % 2 == 0 else 0.78)
                for step in range(8)
            )
        elif style == "grunge":
            pattern = ((0.0, root, 1.85, 0.94), (2.0, fifth, 1.85, 0.84))
        elif style == "latin":
            pattern = ((0.0, root, 0.44, 0.94), (0.75, root, 0.30, 0.72),
                       (1.5, fifth, 0.44, 0.86), (2.0, root, 0.44, 0.92),
                       (2.75, fifth, 0.30, 0.74), (3.25, root, 0.44, 0.86))
        elif style == "neon":
            pattern = tuple(
                (step * 0.5, root if step % 2 == 0 else fifth, 0.30,
                 0.92 if step % 2 == 0 else 0.76)
                for step in range(8)
            )
        elif style == "pop":
            pattern = ((0.0, root, 0.90, 0.92), (1.0, root, 0.90, 0.80),
                       (2.0, fifth, 0.90, 0.86), (3.0, root, 0.90, 0.82))
        elif style == "arena":
            pattern = ((0.0, root, 0.44, 0.94), (0.5, root, 0.38, 0.78),
                       (1.0, fifth, 0.44, 0.86), (1.5, root, 0.38, 0.76),
                       (2.0, root, 0.44, 0.92), (2.5, fifth, 0.38, 0.82),
                       (3.0, root, 0.44, 0.88), (3.5, fifth, 0.38, 0.76))
        elif style == "neoclassical":
            pattern = tuple(
                (step * 0.25, root if step < 4 else fifth, 0.20,
                 0.88 if step % 4 == 0 else 0.70)
                for step in range(16)
            )
        else:
            pattern = ((0.0, root, 0.44, 0.94), (0.5, root, 0.38, 0.74),
                       (1.0, fifth, 0.44, 0.84), (1.5, root, 0.38, 0.72),
                       (2.0, root, 0.44, 0.92), (2.5, fifth, 0.38, 0.80),
                       (3.0, root, 0.86, 0.90), (3.5, fifth, 0.36, 0.72))
        for offset, note, dur, vel in pattern:
            add_event(events, bpm, b + offset, dur, note, vel, 0, "bass")
    return events


def build_rhythm_guitar(song: dict) -> list[dict]:
    bpm = float(song["bpm"])
    style = str(song["style"])
    events: list[dict] = []
    for bar in range(int(song["bars"])):
        b = bar * 4.0
        data = song["chords"][bar % len(song["chords"])]
        root = int(data["root"]) + 12
        if style == "metal":
            offsets = [step * 0.25 for step in range(16)]
        elif style == "power":
            offsets = [0.0, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5]
        elif style == "punk":
            offsets = [step * 0.5 for step in range(8)]
        elif style == "neoclassical":
            offsets = [0.0, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5]
        elif style == "ballad" or style == "grunge":
            offsets = [0.0, 2.0]
        elif style == "latin":
            offsets = [0.0, 0.75, 1.5, 2.0, 2.75, 3.25]
        elif style == "arena" or style == "pop" or style == "neon" or style == "sweet80":
            offsets = [step * 0.5 for step in range(8)]
        else:
            offsets = [0.0, 1.5, 2.0, 3.25]
        for step, offset in enumerate(offsets):
            if style in ("ballad", "grunge"):
                dur = 1.55
            elif style in ("metal", "power"):
                dur = 0.20
            elif style == "punk" or style == "arena" or style == "pop":
                dur = 0.34
            else:
                dur = 0.46
            vel = 0.88 if step % 2 == 0 else 0.72
            # A real power chord: root + fifth + octave.
            add_event(events, bpm, b + offset, dur, root, vel, 0, "rhythm")
            add_event(events, bpm, b + offset + 0.012, dur * 0.98,
                      root + 7, vel * 0.82, 1, "rhythm")
            add_event(events, bpm, b + offset + 0.024, dur * 0.96,
                      root + 12, vel * 0.70, 2, "rhythm")
    return events


# ---------------------------------------------------------------------------
# DSP building blocks
# ---------------------------------------------------------------------------

def _fade_edges(buf: array.array, seconds: float = FADE_SECONDS) -> None:
    count = max(1, int(seconds * SR))
    if count * 2 >= len(buf):
        return
    for i in range(count):
        gain = i / float(count)
        buf[i] *= gain
        buf[-1 - i] *= gain


def _prepare(raw: array.array, peak: float = STEM_PEAK) -> array.array:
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
        "-map_metadata", "-1", "-ac", "1", "-c:a", "libvorbis",
        "-q:a", "2", str(ogg_path),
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

def _render_drums(events: list[dict], total_samples: int, style: str) -> array.array:
    out = zeros(total_samples)
    rng = random.Random(0xD00D + len(style))
    # Rock drums are loud and punchy; the ballad is softer.
    if style == "ballad":
        taper = 0.86
    elif style in ("metal", "power", "punk", "grunge", "tapping"):
        taper = 1.08
    else:
        taper = 1.0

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
            for i in range(length):
                t = i / SR
                freq = 44.0 + 98.0 * math.exp(-t / 0.042)
                phase += TWO_PI * freq / SR
                amp = math.exp(-t / 0.108)
                click = math.exp(-t / 0.004) * NOISE[noise_offset + i] * 0.36
                value = math.sin(phase) * amp + click
                out[start + i] += math.tanh(value * 1.8) * velocity * 0.64
            continue

        if kind == "snare":
            length = min(total_samples - start, int(0.30 * SR))
            phase = 0.0
            prev_x = 0.0
            prev_y = 0.0
            for i in range(length):
                t = i / SR
                phase += TWO_PI * 192.0 / SR
                body = math.sin(phase + 0.45 * math.sin(TWO_PI * 287.0 * t))
                body *= math.exp(-t / 0.09)
                x = NOISE[noise_offset + i]
                high = 0.965 * (prev_y + x - prev_x)
                prev_x, prev_y = x, high
                noise = high * math.exp(-t / 0.082)
                out[start + i] += (0.55 * body + 0.90 * noise) * velocity * 0.55
            continue

        if kind == "tom":
            length = min(total_samples - start, int(0.24 * SR))
            tom_freq = 92.0 + float(event["note"])
            phase = 0.0
            for i in range(length):
                t = i / SR
                freq = tom_freq * (1.0 + 0.55 * math.exp(-t / 0.03))
                phase += TWO_PI * freq / SR
                value = math.sin(phase) * math.exp(-t / 0.11)
                value += NOISE[noise_offset + i] * math.exp(-t / 0.008) * 0.20
                out[start + i] += value * velocity * 0.50
            continue

        if kind == "crash":
            length = min(total_samples - start, int(1.10 * SR))
            decay = 0.55
            cutoff = 0.55
        elif kind == "ride":
            length = min(total_samples - start, int(0.32 * SR))
            decay = 0.20
            cutoff = 0.60
        else:  # hi-hat
            length = min(total_samples - start, int(0.09 * SR))
            decay = 0.028
            cutoff = 0.80

        prev_x1 = prev_y1 = 0.0
        prev_x2 = prev_y2 = 0.0
        phases = [rng.uniform(0.0, TWO_PI) for _ in range(3)]
        for i in range(length):
            t = i / SR
            x = NOISE[noise_offset + i]
            high1 = cutoff * (prev_y1 + x - prev_x1)
            prev_x1, prev_y1 = x, high1
            high2 = 0.90 * (prev_y2 + high1 - prev_x2)
            prev_x2, prev_y2 = high1, high2
            metal = (
                math.sin(TWO_PI * 5231.0 * t + phases[0])
                + math.sin(TWO_PI * 6847.0 * t + phases[1])
                + math.sin(TWO_PI * 8123.0 * t + phases[2])
            ) / 3.0
            envelope = math.exp(-t / decay)
            out[start + i] += (0.72 * high2 + 0.32 * metal) * envelope * velocity * 0.42
    return out


# ---------------------------------------------------------------------------
# Bass
# ---------------------------------------------------------------------------

def _render_bass(events: list[dict], total_samples: int) -> array.array:
    out = zeros(total_samples)
    lp_coef = 1.0 - math.exp(-TWO_PI * 1250.0 / SR)
    for event in events:
        start = int(round(event["time"] * SR))
        if start >= total_samples:
            continue
        freq = midi_to_freq(int(event["note"]))
        duration = float(event["duration"])
        length = min(total_samples - start, int((duration + 0.12) * SR), int(1.25 * SR))
        velocity = float(event["vel"])
        phase = 0.0
        lp = 0.0
        for i in range(length):
            t = i / SR
            phase += TWO_PI * freq / SR
            fm_index = 2.6 * math.exp(-t / 0.05) + 0.40
            fm_value = math.sin(phase + fm_index * math.sin(2.0 * phase))
            saw = 0.0
            for harmonic in range(1, 6):
                saw += math.sin(harmonic * phase) / harmonic
            attack = min(1.0, t / 0.005)
            body = 0.58 + 0.42 * math.exp(-t / 0.15)
            if t < duration:
                release = 1.0
            else:
                release = max(0.0, 1.0 - (t - duration) / 0.06)
            value = math.tanh(2.2 * (fm_value * 0.75 + saw * 0.36)) * 0.44
            lp += lp_coef * (value - lp)
            out[start + i] += lp * attack * body * release * velocity
    return out


# ---------------------------------------------------------------------------
# Guitars
# ---------------------------------------------------------------------------

def _render_power_chords(events: list[dict], total_samples: int) -> array.array:
    """Distorted rhythm guitar: a saw/square hybrid through a cab low-pass."""
    out = zeros(total_samples)
    for event in events:
        start = int(round(event["time"] * SR))
        if start >= total_samples:
            continue
        freq = midi_to_freq(int(event["note"]))
        duration = float(event["duration"])
        length = min(total_samples - start, int((duration + 0.10) * SR), int(1.7 * SR))
        velocity = float(event["vel"])
        phase = 0.0
        for i in range(length):
            t = i / SR
            phase += TWO_PI * freq / SR
            # Bright, slightly detuned stack for the wall-of-amps feel.
            value = (
                0.52 * math.sin(phase)
                + 0.26 * math.sin(phase * 2.0 + 0.20)
                + 0.16 * math.sin(phase * 3.0 + 0.45)
                + 0.10 * math.sin(phase * 5.0)
            )
            attack = min(1.0, t / 0.004)
            if t < duration:
                envelope = 0.72 + 0.28 * math.exp(-t / 0.10)
            else:
                envelope = max(0.0, 1.0 - (t - duration) / 0.07)
            out[start + i] += math.tanh(value * 2.8) * attack * envelope * velocity
    # Speaker/cabinet roll-off.
    cutoff = 4200.0
    coef = 1.0 - math.exp(-TWO_PI * cutoff / SR)
    lp = 0.0
    for i in range(total_samples):
        lp += coef * (out[i] - lp)
        out[i] = lp * 0.72
    return out


def _render_lead(events: list[dict], total_samples: int, style: str) -> array.array:
    """Thick overdriven lead with vibrato, harmonics and slapback delay."""
    out = zeros(total_samples)
    if style in ("metal", "power"):
        drive = 4.8
    elif style == "grunge":
        drive = 5.2
    elif style in ("punk", "arena", "sweet80"):
        drive = 4.2
    elif style == "pop":
        drive = 3.2
    else:
        drive = 3.8
    for event in events:
        start = int(round(event["time"] * SR))
        if start >= total_samples:
            continue
        freq = midi_to_freq(int(event["note"]))
        duration = float(event["duration"])
        length = min(total_samples - start, int((duration + 0.16) * SR), int(1.9 * SR))
        velocity = float(event["vel"])
        accent = bool(event.get("accent", False))
        phase = 0.0
        pinch = 7.0 if accent else 3.0
        for i in range(length):
            t = i / SR
            # Long notes get a musical vibrato after the attack.
            vibrato = 1.0
            if duration >= 0.45 and t > 0.16:
                depth = min(0.008, (t - 0.16) * 0.020)
                vibrato = 1.0 + depth * math.sin(TWO_PI * 5.6 * t)
            phase += TWO_PI * freq * vibrato / SR
            bright = math.exp(-t / 0.05)
            # Pinch harmonic-like upper partial that decays faster than the body.
            harmonic = math.sin(phase * pinch + 0.4) * bright * 0.20
            value = (
                0.50 * math.sin(phase)
                + 0.24 * math.sin(phase * 2.0 + 0.15)
                + 0.14 * math.sin(phase * 3.0)
                + 0.08 * math.sin(phase * 4.0 + 0.6)
                + harmonic
            )
            attack = min(1.0, t / 0.0035)
            if t < duration:
                envelope = 0.62 + 0.38 * math.exp(-t / 0.16)
            else:
                envelope = max(0.0, 1.0 - (t - duration) / 0.09)
            out[start + i] += math.tanh(value * drive) * attack * envelope * velocity

    # Cab roll-off: darker for grunge, bright for pop-metal.
    if style == "grunge":
        cutoff = 3600.0
    elif style in ("pop", "neon"):
        cutoff = 6200.0
    else:
        cutoff = 5200.0
    coef = 1.0 - math.exp(-TWO_PI * cutoff / SR)
    lp = 0.0
    for i in range(total_samples):
        lp += coef * (out[i] - lp)
        out[i] = lp * 0.78

    # Short slapback delay widens the solo without blurring the beat.
    delay_seconds = {
        "ballad": 0.19, "arena": 0.14, "pop": 0.12, "neoclassical": 0.10,
    }.get(style, 0.115)
    delay = int(delay_seconds * SR)
    feedback = {
        "ballad": 0.34, "arena": 0.30, "pop": 0.24, "grunge": 0.20,
    }.get(style, 0.26)
    delayed = zeros(total_samples)
    for i in range(total_samples):
        delayed[i] = out[i] + (delayed[i - delay] * feedback if i >= delay else 0.0)
    for i in range(total_samples):
        out[i] = out[i] * 0.84 + delayed[i] * 0.24
    return out


# ---------------------------------------------------------------------------
# Mixes, beatmaps and output
# ---------------------------------------------------------------------------

def _mix_backing(drums: array.array, bass: array.array,
                 rhythm: array.array, total_samples: int) -> array.array:
    out = zeros(total_samples)
    for i in range(total_samples):
        value = drums[i] * 0.92 + bass[i] * 0.78 + rhythm[i] * 0.52
        out[i] = math.tanh(value * 0.90)
    return out


def _note_count_by_lane(notes: list[dict]) -> dict[int, int]:
    counts = {0: 0, 1: 0, 2: 0, 3: 0}
    for note in notes:
        counts[int(note["lane"])] = counts.get(int(note["lane"]), 0) + 1
    return counts


def build_beatmap(lead_events: list[dict], song: dict, difficulty: str) -> list[dict]:
    bpm = float(song["bpm"])
    beat = beat_duration(bpm)
    loop = loop_duration(song)
    notes: list[dict] = []

    for index, event in enumerate(lead_events):
        beat_pos = float(event["time"]) / beat
        duration = float(event["duration"])
        if difficulty == "easy":
            # Half-time skeleton: even on-beat accents only, no sustains.
            if abs(beat_pos - round(beat_pos)) > 0.12:
                continue
            if int(round(beat_pos)) % 2 != 0:
                continue
            duration = 0.0
        elif difficulty == "normal":
            duration = duration if duration >= 0.45 else 0.0
        elif difficulty == "hard":
            duration = duration
        else:  # expert
            duration = min(duration, 0.80)

        notes.append({
            "time": round(float(event["time"]), 6),
            "lane": int(event["lane"]),
            "duration": round(max(0.0, duration), 6),
            "accent": bool(event.get("accent", False)),
        })

    # Hard and expert add real two-lane chords on accented notes.
    if difficulty in ("hard", "expert"):
        extras: list[dict] = []
        for note in notes:
            if not note["accent"]:
                continue
            partner = (int(note["lane"]) + 1) % 4
            if any(
                existing["lane"] == partner
                and abs(float(existing["time"]) - float(note["time"])) < 0.05
                for existing in notes
            ):
                continue
            extras.append({
                "time": float(note["time"]),
                "lane": partner,
                "duration": 0.0,
                "accent": False,
            })
        notes.extend(extras)

    # Expert ghost notes fill the larger gaps with off-beat taps.
    if difficulty == "expert":
        extras = []
        ordered = sorted(notes, key=lambda item: item["time"])
        for first, second in zip(ordered, ordered[1:]):
            gap = float(second["time"]) - float(first["time"])
            if gap > 0.42:
                midpoint = float(first["time"]) + gap * 0.5
                lane = (int(first["lane"]) + 2) % 4
                if not any(
                    existing["lane"] == lane
                    and abs(float(existing["time"]) - midpoint) < 0.06
                    for existing in notes
                ):
                    extras.append({
                        "time": round(midpoint, 6),
                        "lane": lane,
                        "duration": 0.0,
                        "accent": False,
                    })
        notes.extend(extras)

    # Guarantee at least one hold note per bar on every non-easy chart.
    if difficulty != "easy":
        bar_seconds = BEATS_PER_BAR * beat
        for bar in range(int(song["bars"])):
            start = bar * bar_seconds
            end = start + bar_seconds
            candidates = [
                note for note in notes
                if start <= float(note["time"]) < end
            ]
            if not candidates:
                continue
            target = min(candidates, key=lambda item: float(item["time"]))
            target["duration"] = max(float(target["duration"]),
                                     min(0.62, max(0.0, loop - float(target["time"]))))
            # A second hold in the bar makes sustains visible on 4/4 charts.
            if len(candidates) > 1:
                second = sorted(candidates, key=lambda item: float(item["time"]))[1]
                second["duration"] = max(float(second["duration"]),
                                         min(0.50, max(0.0, loop - float(second["time"]))))

    # Sanitise: inside the loop, sorted, unique per lane/time.
    by_key: dict[tuple[int, int], dict] = {}
    for note in notes:
        time_value = float(note["time"])
        if time_value < 0.0 or time_value >= loop:
            continue
        lane = int(note["lane"]) % 4
        key = (int(round(time_value * 1000.0)), lane)
        if key not in by_key:
            by_key[key] = {
                "time": round(time_value, 6),
                "lane": lane,
                "duration": round(max(0.0, float(note.get("duration", 0.0))), 6),
            }
    result = sorted(by_key.values(), key=lambda item: (item["time"], item["lane"]))
    return result


def write_beatmap(song: dict, difficulty: str, notes: list[dict]) -> Path:
    payload = {
        "songId": str(song["id"]),
        "difficulty": difficulty,
        "bpm": int(song["bpm"]),
        "loopDuration": round(loop_duration(song), 6),
        "noteCount": len(notes),
        "laneCounts": _note_count_by_lane(notes),
        "notes": notes,
    }
    path = BEATMAP_DIR / f"{song['id']}_{difficulty}.json"
    path.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n",
                    encoding="utf-8")
    return path


def clean_old_audio() -> None:
    for directory in (LEGACY_BACKING_DIR, LEGACY_STEMS_DIR):
        if directory.exists():
            shutil.rmtree(directory)
    # Old song loops (renamed songs) would otherwise be exported as orphans.
    if SONGS_DIR.exists():
        for path in SONGS_DIR.glob("*.ogg"):
            path.unlink(missing_ok=True)
        for path in SONGS_DIR.glob("*.ogg.import"):
            path.unlink(missing_ok=True)
    if BEATMAP_DIR.exists():
        for path in BEATMAP_DIR.glob("*.json"):
            path.unlink(missing_ok=True)
    # Old flat web stems/backing from Fase 3B.
    if WEB_AUDIO_ROOT.exists():
        for old_dir in (WEB_AUDIO_ROOT / "stems", WEB_AUDIO_ROOT / "backing"):
            if old_dir.exists():
                shutil.rmtree(old_dir)
        for path in WEB_AUDIO_ROOT.glob("*.ogg"):
            path.unlink(missing_ok=True)


def main() -> int:
    if shutil.which("ffmpeg") is None:
        raise SystemExit("ffmpeg is required to encode OGG/Vorbis")

    SONGS_DIR.mkdir(parents=True, exist_ok=True)
    BEATMAP_DIR.mkdir(parents=True, exist_ok=True)
    WEB_SONGS_DIR.mkdir(parents=True, exist_ok=True)

    print("== Studio Run: Guitar Flash Edition audio generator ==")
    print(f"SR={SR} · {len(SONGS)} songs · backing + lead · q:a 2")
    print("")

    clean_old_audio()

    web_copies: list[tuple[Path, str]] = []
    audio_bytes = 0
    beatmap_count = 0

    with tempfile.TemporaryDirectory(prefix="studio_run_guitar_flash_") as tmp:
        temp_dir = Path(tmp)

        for song in SONGS:
            bpm = float(song["bpm"])
            duration = loop_duration(song)
            if not 18.0 <= duration <= 24.0:
                print(f"ERROR: {song['id']} loops in {duration:.3f} s "
                      f"(must be 18-24 s).", file=sys.stderr)
                return 1
            total_samples = int(round(duration * SR))
            print(f"[{song['id']}] {bpm:.0f} BPM · {song['bars']} bars · "
                  f"{duration:.6f} s · {total_samples} samples")

            lead_events = build_lead_events(song)
            drums = _render_drums(build_drums(song), total_samples, song["style"])
            bass = _render_bass(build_bass(song), total_samples)
            rhythm = _render_power_chords(build_rhythm_guitar(song), total_samples)
            lead = _render_lead(lead_events, total_samples, song["style"])
            backing = _mix_backing(drums, bass, rhythm, total_samples)

            backing_path = SONGS_DIR / f"backing_{song['id']}.ogg"
            lead_path = SONGS_DIR / f"lead_{song['id']}.ogg"
            backing_size = render_ogg(_prepare(backing, 0.90), backing_path, temp_dir)
            lead_size = render_ogg(_prepare(lead, 0.92), lead_path, temp_dir)
            audio_bytes += backing_size + lead_size
            web_copies.extend([
                (backing_path, backing_path.name),
                (lead_path, lead_path.name),
            ])
            print(f"  backing {backing_size / 1024.0:7.1f} KB · "
                  f"lead {lead_size / 1024.0:7.1f} KB · "
                  f"{len(lead_events)} lead events")

            for difficulty in song.get("difficulties", DIFFICULTIES):
                notes = build_beatmap(lead_events, song, difficulty)
                if not notes:
                    notes = [{
                        "time": 0.0,
                        "lane": 0,
                        "duration": 0.0,
                    }]
                path = write_beatmap(song, difficulty, notes)
                beatmap_count += 1
                doubles = 0
                for first_index, first in enumerate(notes):
                    for second in notes[first_index + 1:]:
                        if abs(float(first["time"]) - float(second["time"])) < 0.001:
                            doubles += 1
                print(f"    {difficulty:<7} {len(notes):3d} notes · "
                      f"{doubles:2d} chord pairs · {path.name}")
            print("")

    for source, flat_name in web_copies:
        shutil.copy2(source, WEB_SONGS_DIR / flat_name)
    # Make sure no stale stem files remain next to the new songs.
    for stale in WEB_SONGS_DIR.glob("*.ogg"):
        if stale.name not in {name for _source, name in web_copies}:
            stale.unlink(missing_ok=True)

    print(f"Copied {len(web_copies)} OGG files to {WEB_SONGS_DIR}")
    print(f"Wrote {beatmap_count} beatmaps to {BEATMAP_DIR}")

    image_bytes = 0
    images_dir = ROOT / "assets" / "images"
    if images_dir.is_dir():
        for path in images_dir.rglob("*"):
            if path.is_file():
                image_bytes += path.stat().st_size

    combined = audio_bytes + image_bytes
    print("")
    print(f"Audio ({len(web_copies)} OGG):  {audio_bytes / (1024 * 1024):.2f} MB")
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
