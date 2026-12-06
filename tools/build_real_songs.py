#!/usr/bin/env python3
"""Studio Run: Overdrive 3D — real-song pipeline (full + short modes).

Reads the six MP3 masters in ``raw_songs/`` and produces, for every song:

* ``<songId>_full.ogg``  — the complete song from its real beginning (leading
  silence is trimmed only when it exceeds 7 s, leaving 2.5 s of breathing room
  before the first riff), capped at 300 s with a 2 s fade-out.
* ``<songId>_short.ogg`` — the most energetic 65 s window, with fades.

It also generates four onset-based beatmaps per mode
(``<songId>_<mode>_<difficulty>.json``) with:

* a progressive warm-up: 35 % -> 100 % note density over the first 18 s and no
  double chords before 12 s, so every difficulty eases the player in;
* real sustains (``duration >= 0.45 s``) on 20-30 % of the notes.

The analysis only needs ffmpeg (decoding) + numpy (STFT). Run from the project
root:

    python tools/build_real_songs.py

Environment:
    FFMPEG  optional path to the ffmpeg binary.  If unset the script also
            probes PATH and a few common Windows install locations.
"""

from __future__ import annotations

import hashlib
import json
import math
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

try:
    import numpy as np
except ImportError:  # pragma: no cover - actionable message
    sys.exit("numpy is required: python -m pip install numpy")

ROOT = Path(__file__).resolve().parent.parent
RAW_DIR = ROOT / "raw_songs"
SONGS_DIR = ROOT / "assets" / "audio" / "songs"
BEATMAP_DIR = ROOT / "data" / "beatmaps"
DATA_DIR = ROOT / "data"
WEB_AUDIO_DIR = (
    ROOT.parent / "mansion_instrumental" / "public" / "studio-run" / "audio" / "songs"
)

SAMPLE_RATE = 44100
FPS = SAMPLE_RATE / 512.0
FULL_MAX_SECONDS = 300.0
SHORT_SECONDS = 65.0
FULL_FADE_IN = 0.5
FULL_FADE_OUT = 2.0
SHORT_FADE_IN = 0.5
SHORT_FADE_OUT = 1.5
SILENCE_LIMIT_SECONDS = 7.0
SILENCE_LEAD_SECONDS = 2.5
OGG_QUALITY = 3
MODES = ["full", "short"]
DEFAULT_MODE = "full"
DIFFICULTIES = ["easy", "normal", "hard", "expert"]

# Progressive intro shared by every difficulty.
WARMUP_SECONDS = 18.0
WARMUP_MIN_DENSITY = 0.35
WARMUP_NO_CHORDS_SECONDS = 12.0
SUSTAIN_MIN_SECONDS = 0.45
SUSTAIN_MIN_RATIO = 0.20

# Real-song catalog.  ``reward`` points at one of the 12 electric guitars in
# data/pieces.json; every guitar is collectible through normal play.
SONGS = [
    {
        "file": "song_01_smoke.mp3",
        "songId": "smoke_on_the_water",
        "title": "Smoke on the Water",
        "artist": "Deep Purple",
        "subtitle": "Hard Rock · el riff más famoso del planeta",
        "genreTag": "Hard Rock",
        "color": "#FF1E56",
        "bpmHint": 112,
        "unlockLevel": 1,
        "unlockCost": 0,
        "reward": "squier_tele_olympic_white",
    },
    {
        "file": "song_02_back_in_black.mp3",
        "songId": "back_in_black",
        "title": "Back in Black",
        "artist": "AC/DC",
        "subtitle": "Classic Rock · himno de estadio con groove perfecto",
        "genreTag": "Classic Rock",
        "color": "#00D4FF",
        "bpmHint": 94,
        "unlockLevel": 1,
        "unlockCost": 0,
        "reward": "fender_strat_black",
    },
    {
        "file": "song_03_sweet_child.mp3",
        "songId": "sweet_child",
        "title": "Sweet Child O' Mine",
        "artist": "Guns N' Roses",
        "subtitle": "Glam Rock · arpegio brillante y solo eterno",
        "genreTag": "Glam Rock",
        "color": "#FF8A00",
        "bpmHint": 125,
        "unlockLevel": 2,
        "unlockCost": 300,
        "reward": "fender_strat_sunburst",
    },
    {
        "file": "song_04_hotel_california.mp3",
        "songId": "hotel_california",
        "title": "Hotel California",
        "artist": "Eagles",
        "subtitle": "Rock Solo · arpegios, twin guitars y sustain",
        "genreTag": "Rock Solo",
        "color": "#FFE600",
        "bpmHint": 74,
        "unlockLevel": 3,
        "unlockCost": 600,
        "reward": "fender_strat_left_black",
    },
    {
        "file": "song_05_master_puppets.mp3",
        "songId": "master_of_puppets",
        "title": "Master of Puppets",
        "artist": "Metallica",
        "subtitle": "Thrash Metal · palm-mute demoledor a toda velocidad",
        "genreTag": "Thrash Metal",
        "color": "#B026FF",
        "bpmHint": 212,
        "unlockLevel": 4,
        "unlockCost": 900,
        "reward": "gibson_lp_goldtop",
    },
    {
        "file": "song_06_through_fire.mp3",
        "songId": "through_the_fire",
        "title": "Through the Fire and Flames",
        "artist": "DragonForce",
        "subtitle": "Speed Metal · la prueba definitiva de velocidad",
        "genreTag": "Speed Metal",
        "color": "#FF3D00",
        "bpmHint": 200,
        "unlockLevel": 5,
        "unlockCost": 1200,
        "reward": "fender_strat_stage",
    },
]

LANE_BANDS = [
    (30.0, 160.0),     # lane 0 · red · bass drum / low riff
    (160.0, 500.0),    # lane 1 · green · low-mid
    (500.0, 1800.0),   # lane 2 · blue · mid-high
    (1800.0, 9000.0),  # lane 3 · yellow · leads / cymbals
]
BAND_NAMES = ["graves", "medios-graves", "medios-agudos", "agudos"]

# ``floor``/``cap`` are calibrated for a 65 s segment and scaled by duration.
# ``sustain`` is the deterministic share of notes that try to ring.
DIFFICULTY_RULES = {
    "easy": {"keep": 0.34, "gap": 0.38, "floor": 90, "cap": 220,
             "chord": 0.0, "sustain": 0.22},
    "normal": {"keep": 0.56, "gap": 0.235, "floor": 190, "cap": 380,
               "chord": 0.03, "sustain": 0.24},
    "hard": {"keep": 0.78, "gap": 0.148, "floor": 330, "cap": 650,
             "chord": 0.10, "sustain": 0.26},
    "expert": {"keep": 0.97, "gap": 0.098, "floor": 480, "cap": 900,
               "chord": 0.16, "sustain": 0.25},
}


# ---------------------------------------------------------------------------
# ffmpeg helpers
# ---------------------------------------------------------------------------

def find_ffmpeg() -> str:
    env = os.environ.get("FFMPEG", "").strip()
    candidates = [
        env,
        shutil.which("ffmpeg") or "",
        r"C:\Users\USUARIO\AppData\Local\CapCut\Apps\6.7.0.2661\ffmpeg.exe",
        r"C:\Program Files\ffmpeg\bin\ffmpeg.exe",
        r"C:\ffmpeg\bin\ffmpeg.exe",
        "/usr/bin/ffmpeg",
        "/usr/local/bin/ffmpeg",
    ]
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return candidate
    sys.exit(
        "ffmpeg is required. Install it or set FFMPEG=/path/to/ffmpeg(.exe)."
    )


FFMPEG = find_ffmpeg()
_DURATION_RE = re.compile(r"Duration:\s*(\d+):(\d+):(\d+(?:\.\d+)?)")


def ffmpeg_decode(path: Path, start: float = 0.0, duration: float = 0.0,
                  channels: int = 1) -> np.ndarray:
    """Decode a slice to float32 mono PCM through ffmpeg."""
    cmd = [FFMPEG, "-v", "error"]
    if start > 0.0:
        cmd += ["-ss", f"{start:.3f}"]
    cmd += ["-i", str(path)]
    if duration > 0.0:
        cmd += ["-t", f"{duration:.3f}"]
    cmd += ["-ac", str(channels), "-ar", str(SAMPLE_RATE), "-f", "f32le", "-"]
    proc = subprocess.run(cmd, capture_output=True)
    if proc.returncode != 0:
        raise RuntimeError(
            f"ffmpeg failed decoding {path.name}: "
            f"{proc.stderr.decode('utf-8', 'replace')[-900:]}"
        )
    return np.frombuffer(proc.stdout, dtype="<f4").copy()


def probe_duration(path: Path) -> float:
    """Read the container duration from ffmpeg's banner (no full decode)."""
    proc = subprocess.run(
        [FFMPEG, "-hide_banner", "-i", str(path)],
        capture_output=True, text=True, errors="replace",
    )
    match = _DURATION_RE.search(proc.stderr or "")
    if match is None:
        raise RuntimeError(f"cannot probe duration of {path.name}")
    hours, minutes, seconds = match.groups()
    return int(hours) * 3600.0 + int(minutes) * 60.0 + float(seconds)


def fade_filter(duration: float, fade_in: float, fade_out: float) -> str:
    fade_in = max(0.0, min(fade_in, duration))
    fade_out = max(0.0, min(fade_out, max(0.0, duration - fade_in)))
    out_start = max(0.0, duration - fade_out)
    return (
        f"afade=t=in:st=0:d={fade_in:.3f},"
        f"afade=t=out:st={out_start:.3f}:d={fade_out:.3f}"
    )


def export_ogg(source: Path, start: float, duration: float, out_path: Path,
               fade_in: float, fade_out: float) -> None:
    out_path.parent.mkdir(parents=True, exist_ok=True)
    cmd = [
        FFMPEG, "-v", "error", "-y",
        "-ss", f"{start:.3f}", "-i", str(source),
        "-t", f"{duration:.3f}",
        "-af", fade_filter(duration, fade_in, fade_out),
        "-c:a", "vorbis", "-strict", "-2", "-q:a", str(OGG_QUALITY),
        "-ar", str(SAMPLE_RATE), "-ac", "2",
        str(out_path),
    ]
    proc = subprocess.run(cmd, capture_output=True)
    if proc.returncode != 0:
        raise RuntimeError(
            f"ffmpeg failed exporting {out_path.name}: "
            f"{proc.stderr.decode('utf-8', 'replace')[-900:]}"
        )


# ---------------------------------------------------------------------------
# Intro / window detection
# ---------------------------------------------------------------------------

def first_audible_time(samples: np.ndarray) -> float:
    """Seconds until the first sustained audible frame (0.0 if none)."""
    if samples.size == 0:
        return 0.0
    hop = max(1, int(round(0.02 * SAMPLE_RATE)))
    usable = (samples.size // hop) * hop
    if usable == 0:
        return 0.0
    blocks = samples[:usable].reshape(-1, hop).astype(np.float64)
    rms = np.sqrt(np.mean(blocks * blocks, axis=1))
    if rms.size == 0 or float(rms.max()) <= 1e-6:
        return 0.0
    # Relative to the loud body (p95), not the absolute peak: a quiet guitar
    # intro is music, while a 0.0000 digital-silence lead-in is not.
    threshold = max(1e-4, float(np.percentile(rms, 95)) * 0.01)
    # Require five consecutive audible frames (~100 ms) to skip single clicks.
    run = 0
    for index, value in enumerate(rms):
        if value >= threshold:
            run += 1
            if run >= 5:
                return max(0.0, float(index - run + 1) * hop / SAMPLE_RATE)
        else:
            run = 0
    return 0.0


def best_window_start(samples: np.ndarray, seconds: float) -> float:
    """Return the start (seconds) of the most energetic ``seconds`` window."""
    total = samples.size / SAMPLE_RATE
    if total <= seconds + 1.0:
        return 0.0
    hop = 22050  # 0.5 s envelope
    usable = (samples.size // hop) * hop
    blocks = samples[:usable].reshape(-1, hop).astype(np.float64)
    energy = np.sqrt(np.mean(blocks * blocks, axis=1))
    win = max(1, int(round(seconds / (hop / SAMPLE_RATE))))
    kernel = np.ones(win, dtype=np.float64)
    rolling = np.convolve(energy, kernel, mode="valid")
    if rolling.size == 0:
        return 0.0
    best = float(np.argmax(rolling))
    start = best * (hop / SAMPLE_RATE)
    return max(0.0, min(start, total - seconds - 0.05))


# ---------------------------------------------------------------------------
# Spectral analysis
# ---------------------------------------------------------------------------

def moving_average(values: np.ndarray, width: int) -> np.ndarray:
    width = max(1, int(width))
    if width == 1 or values.size == 0:
        return values.copy()
    padded = np.pad(values, (width // 2, width - 1 - width // 2), mode="reflect")
    kernel = np.ones(width, dtype=np.float64) / float(width)
    return np.convolve(padded, kernel, mode="valid")


def stft_bands(samples: np.ndarray):
    """Chunked STFT so a 300 s master never allocates a giant frame matrix."""
    n_fft, hop = 2048, 512
    count = 1 + max(0, (samples.size - n_fft) // hop)
    if count < 4:
        raise RuntimeError("audio segment too short for analysis")
    freqs = np.fft.rfftfreq(n_fft, 1.0 / SAMPLE_RATE)
    masks = [(freqs >= low) & (freqs < high) for low, high in LANE_BANDS]
    band_power = np.zeros((len(LANE_BANDS), count), dtype=np.float64)
    window = np.hanning(n_fft).astype(np.float32)
    offsets = np.arange(n_fft, dtype=np.int64)
    chunk = 512
    start = 0
    while start < count:
        end = min(count, start + chunk)
        frame_starts = np.arange(start, end, dtype=np.int64)[:, None] * hop
        frames = samples[frame_starts + offsets[None, :]]
        spectrum = np.abs(np.fft.rfft(frames * window, axis=1))
        for band_index, mask in enumerate(masks):
            band_power[band_index, start:end] = spectrum[:, mask].sum(axis=1)
        start = end

    log_energy = np.log1p(band_power)
    # Positive spectral flux (onset strength) per band.
    flux = np.zeros_like(log_energy)
    flux[:, 1:] = np.maximum(0.0, np.diff(log_energy, axis=1))
    for band_index in range(flux.shape[0]):
        flux[band_index] = moving_average(flux[band_index], 3)
    # Normalise each band so quiet high frequencies are not ignored.
    scales = np.percentile(flux, 99, axis=1)
    scales[scales <= 1e-9] = 1.0
    normalised = flux / scales[:, None]
    global_flux = normalised.sum(axis=0)
    return log_energy, normalised, global_flux


def detect_peaks(envelope: np.ndarray, min_gap: float, keep_ratio: float):
    """Adaptive local maxima with a fast occupancy-grid non-max suppression.

    Returns candidates sorted by time: ``[(time, strength, frame), ...]``.
    """
    if envelope.size < 8:
        return []
    mean = moving_average(envelope, int(FPS * 1.1))
    mean_sq = moving_average(envelope * envelope, int(FPS * 1.1))
    std = np.sqrt(np.maximum(0.0, mean_sq - mean * mean))
    threshold = mean + 0.75 * std + 1e-7
    picks = []
    for index in range(2, envelope.size - 2):
        value = envelope[index]
        if value < threshold[index]:
            continue
        if value < envelope[index - 1] or value < envelope[index + 1]:
            continue
        # Must dominate a small local neighbourhood (removes spectral smear).
        neighbourhood = envelope[max(0, index - 3):index + 4]
        if value < float(neighbourhood.max()) - 1e-9:
            continue
        strength = float(value / (float(mean[index]) + 1e-6))
        picks.append((index / FPS, strength, index))
    if not picks:
        return []
    strengths = np.array([pick[1] for pick in picks])
    cut = float(np.percentile(strengths, max(0.0, (1.0 - keep_ratio) * 100.0)))
    picks = [pick for pick in picks if pick[1] >= cut]

    gap_frames = max(1, int(round(min_gap * FPS)))
    occupied = np.zeros(envelope.size, dtype=bool)
    chosen = []
    for candidate in sorted(picks, key=lambda item: item[1], reverse=True):
        index = candidate[2]
        if occupied[index]:
            continue
        chosen.append(candidate)
        low = max(0, index - gap_frames)
        high = min(envelope.size, index + gap_frames + 1)
        occupied[low:high] = True
    chosen.sort(key=lambda item: item[0])
    return chosen


def limit_candidates(candidates: list, cap: int) -> list:
    """Uniformly thin a chart instead of cutting off the end of the song."""
    if cap <= 0 or len(candidates) <= cap:
        return candidates
    step = len(candidates) / float(cap)
    return [candidates[int(index * step)] for index in range(cap)]


def detect_bpm(global_flux: np.ndarray, hint: float) -> float:
    signal = global_flux - float(global_flux.mean())
    if signal.size < 32:
        return hint
    # FFT autocorrelation: fast even for a 5-minute master.
    size = 1
    while size < signal.size * 2:
        size <<= 1
    spectrum = np.fft.rfft(signal, size)
    corr = np.fft.irfft(spectrum * np.conjugate(spectrum), size)[:signal.size]
    lo = max(2, int(round(60.0 * FPS / 200.0)))
    hi = min(corr.size - 2, int(round(60.0 * FPS / 65.0)))
    if hi <= lo:
        return hint
    lag = lo + int(np.argmax(corr[lo:hi]))
    bpm = 60.0 * FPS / float(lag)
    while bpm < 70.0:
        bpm *= 2.0
    while bpm > 200.0:
        bpm /= 2.0
    # Snap octave errors to the known tempo family without forcing the hint.
    for factor in (0.5, 1.0, 2.0):
        candidate = hint * factor
        if abs(bpm - candidate) / candidate < 0.035:
            return float(hint)
    return round(bpm, 1)


def sustain_length(log_energy: np.ndarray, band: int, frame: int,
                   limit: float) -> float:
    """Estimate how long a real sustain rings in this band."""
    start_energy = float(log_energy[band, frame])
    if start_energy <= 1e-6 or limit < SUSTAIN_MIN_SECONDS:
        return 0.0
    max_frames = int(min(2.5, limit) * FPS)
    last_strong = frame
    for step in range(1, max_frames):
        index = frame + step
        if index >= log_energy.shape[1]:
            break
        # A sustain keeps at least half of the attack energy for a while.
        if float(log_energy[band, index]) >= start_energy * 0.52:
            last_strong = index
        elif step / FPS > 0.35:
            break
    duration = (last_strong - frame) / FPS
    if duration < SUSTAIN_MIN_SECONDS:
        return 0.0
    return float(min(duration, 2.5, limit))


# ---------------------------------------------------------------------------
# Beatmap construction
# ---------------------------------------------------------------------------

def unit_hash(*parts) -> float:
    payload = "|".join(str(part) for part in parts).encode("utf-8")
    digest = hashlib.blake2b(payload, digest_size=8).digest()
    return int.from_bytes(digest, "little") / 18446744073709551616.0


def warmup_density(time_value: float) -> float:
    if time_value >= WARMUP_SECONDS:
        return 1.0
    ratio = max(0.0, time_value) / WARMUP_SECONDS
    return WARMUP_MIN_DENSITY + (1.0 - WARMUP_MIN_DENSITY) * ratio


def apply_warmup(notes: list, song: dict, mode: str, difficulty: str) -> list:
    """Thin the first 18 s with a 35 % -> 100 % density ramp."""
    kept = []
    for note in notes:
        time_value = float(note["time"])
        if time_value < WARMUP_SECONDS:
            chance = warmup_density(time_value)
            roll = unit_hash(
                song["songId"], mode, difficulty, "warmup",
                f"{time_value:.3f}", int(note["lane"]),
            )
            if roll >= chance:
                continue
        kept.append(note)
    return kept


def add_chords(notes: list, normalised_flux: np.ndarray,
               global_flux: np.ndarray, ratio: float, song: dict,
               mode: str, difficulty: str) -> list:
    """Add double chords only after the warm-up window (t >= 12 s)."""
    if ratio <= 0.0 or not notes:
        return notes
    eligible = [
        index for index, note in enumerate(notes)
        if float(note["time"]) >= WARMUP_NO_CHORDS_SECONDS
    ]
    if not eligible:
        return notes
    ranked = sorted(
        eligible,
        key=lambda index: float(global_flux[
            max(0, min(global_flux.size - 1,
                       int(round(float(notes[index]["time"]) * FPS))))
        ]),
        reverse=True,
    )
    wanted = max(1, int(round(len(notes) * ratio)))
    existing = {
        (round(float(note["time"]), 3), int(note["lane"])) for note in notes
    }
    added = 0
    for index in ranked:
        if added >= wanted:
            break
        note = notes[index]
        frame = max(0, min(normalised_flux.shape[1] - 1,
                           int(round(float(note["time"]) * FPS))))
        scores = normalised_flux[:, frame].copy()
        scores[int(note["lane"])] = -1.0
        second = int(np.argmax(scores))
        key = (round(float(note["time"]), 3), second)
        if key in existing:
            continue
        notes.append({
            "time": round(float(note["time"]), 3),
            "lane": second,
            "duration": 0.0,
        })
        existing.add(key)
        added += 1
    return notes


def assign_sustains(notes: list, log_energy: np.ndarray, rules: dict,
                    song: dict, mode: str, difficulty: str,
                    duration: float) -> list:
    """Give 20-30 % of the notes a real ``duration >= 0.45 s`` sustain."""
    notes.sort(key=lambda item: (float(item["time"]), int(item["lane"])))
    count = len(notes)
    if count == 0:
        return notes

    # Next note on the same lane, so a sustain never swallows the next hit.
    next_same = [float("inf")] * count
    next_by_lane = [float("inf")] * 4
    for index in range(count - 1, -1, -1):
        lane = int(notes[index]["lane"])
        next_same[index] = next_by_lane[lane]
        next_by_lane[lane] = float(notes[index]["time"])

    target_ratio = float(rules["sustain"])
    target_share = max(SUSTAIN_MIN_RATIO, min(target_ratio, 0.28))
    target_count = int(math.ceil(count * target_share))

    def room(index: int) -> float:
        time_value = float(notes[index]["time"])
        limit = next_same[index] - time_value - 0.10
        limit = min(limit, duration - time_value - 0.10, 2.5)
        return max(0.0, limit)

    # 1) Real spectral sustains, chosen deterministically. Most of the quota
    #    comes from the isolated band actually ringing after the attack.
    current = 0
    for index, note in enumerate(notes):
        if current >= target_count:
            break
        time_value = float(note["time"])
        limit = room(index)
        if limit < SUSTAIN_MIN_SECONDS:
            continue
        roll = unit_hash(
            song["songId"], mode, difficulty, "sustain",
            f"{time_value:.3f}", int(note["lane"]),
        )
        if roll >= 0.92:
            continue
        frame = max(0, min(log_energy.shape[1] - 1,
                           int(round(time_value * FPS))))
        detected = sustain_length(log_energy, int(note["lane"]), frame, limit)
        if detected >= SUSTAIN_MIN_SECONDS:
            note["duration"] = round(detected, 3)
            current += 1

    # 2) Top-up only when the musical detection fell below the 20 % floor.
    current = sum(
        1 for note in notes if float(note.get("duration", 0.0)) >= SUSTAIN_MIN_SECONDS
    )
    needed = int(math.ceil(count * SUSTAIN_MIN_RATIO)) - current
    if needed > 0:
        candidates = [
            index for index, note in enumerate(notes)
            if float(note.get("duration", 0.0)) < SUSTAIN_MIN_SECONDS
            and float(note["time"]) >= WARMUP_NO_CHORDS_SECONDS
            and room(index) >= SUSTAIN_MIN_SECONDS
        ]
        if candidates:
            step = max(1.0, len(candidates) / float(needed))
            selected = [candidates[int(index * step)]
                        for index in range(min(needed, len(candidates)))]
            for index in selected:
                notes[index]["duration"] = round(
                    min(0.6, room(index)), 3
                )
    return notes


def ensure_chords(notes: list, difficulty: str) -> list:
    """Hard/expert always expose at least one double chord after the intro."""
    if difficulty not in ("hard", "expert") or not notes:
        return notes
    lanes_at_time: dict[float, set[int]] = {}
    for note in notes:
        time_value = round(float(note["time"]), 3)
        if time_value >= WARMUP_NO_CHORDS_SECONDS:
            lanes_at_time.setdefault(time_value, set()).add(int(note["lane"]))
    if any(len(lanes) >= 2 for lanes in lanes_at_time.values()):
        return notes
    middle = notes[len(notes) // 2]
    if float(middle["time"]) < WARMUP_NO_CHORDS_SECONDS:
        return notes
    notes.append({
        "time": float(middle["time"]),
        "lane": (int(middle["lane"]) + 1) % 4,
        "duration": 0.0,
    })
    notes.sort(key=lambda item: (float(item["time"]), int(item["lane"])))
    return notes


def build_beatmap(log_energy, normalised_flux, global_flux, candidates,
                  difficulty: str, song: dict, mode: str,
                  duration: float) -> list:
    rules = DIFFICULTY_RULES[difficulty]
    notes = []
    previous_lane = -1
    lane_streak = 0
    for time_value, strength, frame in candidates:
        if time_value < 0.25 or time_value > duration - 0.35:
            continue
        band_scores = normalised_flux[:, frame]
        lane = int(np.argmax(band_scores))
        if lane == previous_lane:
            lane_streak += 1
        else:
            lane_streak = 0
        if lane_streak >= 3:
            order = np.argsort(band_scores)[::-1]
            for alternative in order:
                if int(alternative) != previous_lane:
                    lane = int(alternative)
                    break
            lane_streak = 0
        previous_lane = lane
        notes.append({
            "time": round(float(time_value), 3),
            "lane": lane,
            "duration": 0.0,
            "strength": float(strength),
        })

    notes = add_chords(
        notes, normalised_flux, global_flux,
        float(rules["chord"]), song, mode, difficulty,
    )
    notes = apply_warmup(notes, song, mode, difficulty)
    notes = assign_sustains(
        notes, log_energy, rules, song, mode, difficulty, duration
    )
    notes = ensure_chords(notes, difficulty)
    notes.sort(key=lambda item: (float(item["time"]), int(item["lane"])))
    for note in notes:
        note.pop("strength", None)
    return notes


def star_thresholds(normal_note_count: int) -> list[int]:
    normal_max = float(normal_note_count) * 120.0 * 4.0
    return [
        int(round(normal_max * 0.14)),
        int(round(normal_max * 0.32)),
        int(round(normal_max * 0.52)),
    ]


def analyze_segment(source: Path, start: float, duration: float):
    segment = ffmpeg_decode(source, start=start, duration=duration, channels=1)
    expected = int(round(duration * SAMPLE_RATE))
    if segment.size < expected:
        segment = np.pad(segment, (0, expected - segment.size))
    else:
        segment = segment[:expected]
    log_energy, normalised_flux, global_flux = stft_bands(segment)
    return log_energy, normalised_flux, global_flux


def process_mode(source: Path, song: dict, mode: str, start: float,
                 duration: float) -> dict:
    out_path = SONGS_DIR / f"{song['songId']}_{mode}.ogg"
    fade_out = FULL_FADE_OUT if mode == "full" else SHORT_FADE_OUT
    fade_in = FULL_FADE_IN if mode == "full" else SHORT_FADE_IN
    export_ogg(source, start, duration, out_path, fade_in, fade_out)
    real_duration = probe_duration(out_path)

    log_energy, normalised_flux, global_flux = analyze_segment(
        source, start, duration
    )
    bpm = detect_bpm(global_flux, float(song["bpmHint"]))
    all_candidates = detect_peaks(global_flux, 0.075, 0.99)
    print(f"   [{mode}] {start:.2f}s -> {start + duration:.2f}s · "
          f"ogg {real_duration:.2f}s · {len(all_candidates)} onsets · "
          f"bpm {bpm:.1f}")

    scale = duration / SHORT_SECONDS
    charts = {}
    counts = {}
    sustain_shares = {}
    for difficulty in DIFFICULTIES:
        rules = DIFFICULTY_RULES[difficulty]
        candidates = detect_peaks(
            global_flux, float(rules["gap"]), float(rules["keep"])
        )
        floor = int(round(float(rules["floor"]) * scale))
        cap = int(round(float(rules["cap"]) * scale))
        # Apply density floors/caps by relaxing or tightening slightly.
        if len(candidates) < floor:
            relaxed = float(rules["gap"]) * 0.72
            candidates = detect_peaks(
                global_flux, relaxed, min(0.999, float(rules["keep"]) + 0.15)
            )
        if len(candidates) > cap:
            candidates = limit_candidates(candidates, cap)
        notes = build_beatmap(
            log_energy, normalised_flux, global_flux,
            candidates, difficulty, song, mode, real_duration,
        )
        sustains = sum(
            1 for note in notes
            if float(note.get("duration", 0.0)) >= SUSTAIN_MIN_SECONDS
        )
        counts[difficulty] = len(notes)
        sustain_shares[difficulty] = (
            sustains / float(len(notes)) if notes else 0.0
        )
        charts[difficulty] = {
            "format": "studio-run-beatmap-v3",
            "songId": song["songId"],
            "title": song["title"],
            "artist": song["artist"],
            "mode": mode,
            "difficulty": difficulty,
            "bpm": bpm,
            "duration": round(real_duration, 3),
            "loopDuration": round(real_duration, 3),
            "fullSong": True,
            "warmupSeconds": WARMUP_SECONDS,
            "warmupMinDensity": WARMUP_MIN_DENSITY,
            "noChordsBefore": WARMUP_NO_CHORDS_SECONDS,
            "laneBands": BAND_NAMES,
            "noteCount": len(notes),
            "notes": notes,
        }
    print(f"   [{mode}] notes e/n/h/x = {counts['easy']}/{counts['normal']}/"
          f"{counts['hard']}/{counts['expert']} · sustains "
          f"{sustain_shares['easy']:.0%}/{sustain_shares['normal']:.0%}/"
          f"{sustain_shares['hard']:.0%}/{sustain_shares['expert']:.0%}")

    return {
        "mode": mode,
        "path": out_path,
        "start": start,
        "requestedDuration": duration,
        "duration": real_duration,
        "bpm": bpm,
        "charts": charts,
        "counts": counts,
        "sustainShares": sustain_shares,
        "bytes": out_path.stat().st_size,
    }


def process_song(song: dict) -> dict:
    source = RAW_DIR / song["file"]
    if not source.is_file():
        raise FileNotFoundError(
            f"Missing master '{song['file']}' in {RAW_DIR}. "
            "Place the six MP3 files in raw_songs/ and retry."
        )

    print(f"\n== {song['title']} · {song['artist']} ==")
    print(f"   master: {source.name} ({source.stat().st_size / 1048576:.2f} MB)")
    master = ffmpeg_decode(source, channels=1)
    total = master.size / SAMPLE_RATE
    first_sound = first_audible_time(master)

    # Full mode: start at the real beginning unless the intro is dead air.
    full_start = (
        max(0.0, first_sound - SILENCE_LEAD_SECONDS)
        if first_sound > SILENCE_LIMIT_SECONDS else 0.0
    )
    full_duration = min(FULL_MAX_SECONDS, max(1.0, total - full_start))

    # Short mode: the most energetic 65 s window (climax / solo).
    short_start = best_window_start(master, SHORT_SECONDS)
    short_duration = min(SHORT_SECONDS, max(1.0, total - short_start))

    print(f"   duration {total:.1f}s · first sound {first_sound:.2f}s · "
          f"full start {full_start:.2f}s ({full_duration:.1f}s) · "
          f"short window {short_start:.2f}s ({short_duration:.1f}s)")
    del master

    full = process_mode(source, song, "full", full_start, full_duration)
    short = process_mode(source, song, "short", short_start, short_duration)
    modes = {"full": full, "short": short}

    # Publish both masters next to the Web export.
    for item in modes.values():
        web_path = WEB_AUDIO_DIR / item["path"].name
        web_path.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(item["path"], web_path)

    full_thresholds = star_thresholds(full["counts"]["normal"])
    short_thresholds = star_thresholds(short["counts"]["normal"])

    song_entry = {
        "songId": song["songId"],
        "title": song["title"],
        "artist": song["artist"],
        "subtitle": song["subtitle"],
        "bpm": full["bpm"],
        "shortBpm": short["bpm"],
        "bars": 0,
        # ``duration`` mirrors the default (full) mode for legacy readers.
        "duration": round(full["duration"], 3),
        "loopDuration": round(full["duration"], 3),
        "fullDuration": round(full["duration"], 3),
        "shortDuration": round(short["duration"], 3),
        "fullSong": True,
        "modes": list(MODES),
        "defaultMode": DEFAULT_MODE,
        "firstSound": round(first_sound, 3),
        "fullStart": round(full_start, 3),
        "genreTag": song["genreTag"],
        "unlockLevel": int(song["unlockLevel"]),
        "unlockCost": int(song["unlockCost"]),
        "difficulties": list(DIFFICULTIES),
        "defaultDifficulty": "normal",
        "starThresholds": full_thresholds,
        "shortStarThresholds": short_thresholds,
        "rewardPieceId": song["reward"],
        "color": song["color"],
        "audioPath": f"res://assets/audio/songs/{song['songId']}_full.ogg",
        "backingPath": f"res://assets/audio/songs/{song['songId']}_full.ogg",
        "fullAudioPath": f"res://assets/audio/songs/{song['songId']}_full.ogg",
        "shortAudioPath": f"res://assets/audio/songs/{song['songId']}_short.ogg",
        "leadPath": "",
        "sourceFile": song["file"],
        "oggBytes": int(full["bytes"]),
        "shortOggBytes": int(short["bytes"]),
    }
    return {
        "entry": song_entry,
        "modes": modes,
        "source": source,
    }


def remove_stale_assets(song_ids: list[str]) -> None:
    """Drop the previous single-master files and their Godot import stubs."""
    for song_id in song_ids:
        for folder in (SONGS_DIR, WEB_AUDIO_DIR):
            for suffix in (".ogg", ".ogg.import"):
                stale = folder / f"{song_id}{suffix}"
                if stale.is_file():
                    stale.unlink()


def update_pieces(song_ids: list[str]) -> None:
    path = DATA_DIR / "pieces.json"
    pieces = json.loads(path.read_text(encoding="utf-8"))
    for index, piece in enumerate(pieces):
        # Shop/gallery previews use the 65 s master so they load instantly.
        piece["stemPath"] = (
            f"res://assets/audio/songs/"
            f"{song_ids[index % len(song_ids)]}_short.ogg"
        )
        piece["instrumentCategory"] = "guitar"
    path.write_text(
        json.dumps(pieces, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )


def main() -> int:
    missing = [song["file"] for song in SONGS if not (RAW_DIR / song["file"]).is_file()]
    if missing:
        sys.exit(
            "Missing required masters in raw_songs/: " + ", ".join(missing)
        )

    SONGS_DIR.mkdir(parents=True, exist_ok=True)
    BEATMAP_DIR.mkdir(parents=True, exist_ok=True)
    WEB_AUDIO_DIR.mkdir(parents=True, exist_ok=True)
    remove_stale_assets([song["songId"] for song in SONGS])

    # The directory always mirrors the 6 songs x 2 modes x 4 difficulties.
    wanted = {
        f"{song['songId']}_{mode}_{difficulty}.json"
        for song in SONGS for mode in MODES for difficulty in DIFFICULTIES
    }
    for old in BEATMAP_DIR.glob("*.json"):
        if old.name not in wanted:
            old.unlink()

    results = [process_song(song) for song in SONGS]

    song_entries = []
    for item in results:
        song_entries.append(item["entry"])
        for mode, mode_data in item["modes"].items():
            for difficulty, beatmap in mode_data["charts"].items():
                path = BEATMAP_DIR / (
                    f"{item['entry']['songId']}_{mode}_{difficulty}.json"
                )
                path.write_text(
                    json.dumps(beatmap, ensure_ascii=False, indent=1) + "\n",
                    encoding="utf-8",
                )

    songs_path = DATA_DIR / "songs.json"
    songs_path.write_text(
        json.dumps(song_entries, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    update_pieces([entry["songId"] for entry in song_entries])

    full_bytes = sum(
        int(item["entry"]["oggBytes"]) for item in results
    )
    short_bytes = sum(
        int(item["entry"]["shortOggBytes"]) for item in results
    )
    total_bytes = full_bytes + short_bytes
    print("\n" + "=" * 72)
    print(f"6 canciones reales · full {full_bytes / 1048576:.2f} MB + "
          f"short {short_bytes / 1048576:.2f} MB = "
          f"{total_bytes / 1048576:.2f} MB de OGG")
    for item in results:
        entry = item["entry"]
        print(
            f"  {entry['songId']:<22} "
            f"full {entry['fullDuration']:6.2f}s "
            f"{entry['oggBytes'] / 1024.0:6.0f} KB  "
            f"short {entry['shortDuration']:5.2f}s "
            f"{entry['shortOggBytes'] / 1024.0:5.0f} KB  "
            f"normal full/short notes={item['modes']['full']['counts']['normal']}/"
            f"{item['modes']['short']['counts']['normal']}"
        )
    print(f"  48 beatmaps en {BEATMAP_DIR}")
    print(f"  audio web en {WEB_AUDIO_DIR}")
    print("=" * 72)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
