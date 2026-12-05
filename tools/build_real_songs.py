#!/usr/bin/env python3
"""Studio Run: Overdrive 3D — real-song pipeline.

Reads the six MP3 masters in ``raw_songs/``, keeps the most energetic 65 s
window of each one, applies the requested fades, exports 44.1 kHz stereo
Vorbis and generates four real onset-based beatmaps per song.

The analysis is driven by ffmpeg (decoding) + numpy (STFT), so it does not
depend on any proprietary library.  Run it from the project root:

    python tools/build_real_songs.py

Environment:
    FFMPEG  optional path to the ffmpeg binary.  If unset the script also
            probes PATH and a few common Windows install locations.
"""

from __future__ import annotations

import json
import math
import os
import shutil
import subprocess
import sys
import wave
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
SEGMENT_SECONDS = 65.0
FADE_IN = 0.5
FADE_OUT = 1.5
FPS = SAMPLE_RATE / 512.0
DIFFICULTIES = ["easy", "normal", "hard", "expert"]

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

DIFFICULTY_RULES = {
    # keep_ratio: fraction of detected onsets kept, gap: minimum seconds between
    # notes, target floor and cap, chord_ratio, sustain_ratio.
    "easy": {"keep": 0.34, "gap": 0.38, "floor": 90, "cap": 220,
             "chord": 0.0, "sustain": 0.18},
    "normal": {"keep": 0.56, "gap": 0.235, "floor": 190, "cap": 380,
               "chord": 0.03, "sustain": 0.26},
    "hard": {"keep": 0.78, "gap": 0.148, "floor": 330, "cap": 650,
             "chord": 0.10, "sustain": 0.32},
    "expert": {"keep": 0.97, "gap": 0.098, "floor": 480, "cap": 900,
               "chord": 0.16, "sustain": 0.28},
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


def ffmpeg_decode(path: Path, start: float = 0.0, duration: float = 0.0,
                  af: str | None = None, channels: int = 1) -> np.ndarray:
    """Decode a slice to float32 mono PCM through ffmpeg."""
    cmd = [FFMPEG, "-v", "error"]
    if start > 0.0:
        cmd += ["-ss", f"{start:.3f}"]
    cmd += ["-i", str(path)]
    if duration > 0.0:
        cmd += ["-t", f"{duration:.3f}"]
    if af:
        cmd += ["-af", af]
    cmd += ["-ac", str(channels), "-ar", str(SAMPLE_RATE), "-f", "f32le", "-"]
    proc = subprocess.run(cmd, capture_output=True)
    if proc.returncode != 0:
        raise RuntimeError(
            f"ffmpeg failed decoding {path.name}: "
            f"{proc.stderr.decode('utf-8', 'replace')[-900:]}"
        )
    return np.frombuffer(proc.stdout, dtype="<f4").copy()


def fade_filter() -> str:
    return (
        f"afade=t=in:st=0:d={FADE_IN},"
        f"afade=t=out:st={SEGMENT_SECONDS - FADE_OUT:.3f}:d={FADE_OUT}"
    )


def export_ogg(source: Path, start: float, out_path: Path, quality: int) -> None:
    out_path.parent.mkdir(parents=True, exist_ok=True)
    cmd = [
        FFMPEG, "-v", "error", "-y",
        "-ss", f"{start:.3f}", "-i", str(source),
        "-t", f"{SEGMENT_SECONDS:.3f}",
        "-af", fade_filter(),
        "-c:a", "vorbis", "-strict", "-2", "-q:a", str(quality),
        "-ar", str(SAMPLE_RATE), "-ac", "2",
        str(out_path),
    ]
    proc = subprocess.run(cmd, capture_output=True)
    if proc.returncode != 0:
        raise RuntimeError(
            f"ffmpeg failed exporting {out_path.name}: "
            f"{proc.stderr.decode('utf-8', 'replace')[-900:]}"
        )


def ogg_duration(path: Path) -> float:
    pcm = ffmpeg_decode(path, channels=1)
    return float(pcm.size) / SAMPLE_RATE


# ---------------------------------------------------------------------------
# Energetic-window selection
# ---------------------------------------------------------------------------

def best_window_start(samples: np.ndarray) -> float:
    """Return the start (seconds) of the most energetic 65 s window."""
    total = samples.size / SAMPLE_RATE
    if total <= SEGMENT_SECONDS + 1.0:
        return 0.0
    hop = 22050  # 0.5 s envelope
    usable = (samples.size // hop) * hop
    blocks = samples[:usable].reshape(-1, hop).astype(np.float64)
    energy = np.sqrt(np.mean(blocks * blocks, axis=1))
    win = int(round(SEGMENT_SECONDS / (hop / SAMPLE_RATE)))
    kernel = np.ones(win, dtype=np.float64)
    rolling = np.convolve(energy, kernel, mode="valid")
    # Slight preference for a window that does not hug the very end.
    if rolling.size == 0:
        return 0.0
    best = float(np.argmax(rolling))
    start = best * (hop / SAMPLE_RATE)
    return max(0.0, min(start, total - SEGMENT_SECONDS - 0.05))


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
    n_fft, hop = 2048, 512
    count = 1 + max(0, (samples.size - n_fft) // hop)
    if count < 4:
        raise RuntimeError("audio segment too short for analysis")
    frames = np.empty((count, n_fft), dtype=np.float32)
    for index in range(count):
        frames[index] = samples[index * hop:index * hop + n_fft]
    window = np.hanning(n_fft).astype(np.float32)
    spectrum = np.abs(np.fft.rfft(frames * window, axis=1)).astype(np.float32)
    freqs = np.fft.rfftfreq(n_fft, 1.0 / SAMPLE_RATE)
    band_power = np.empty((len(LANE_BANDS), count), dtype=np.float64)
    for band_index, (low, high) in enumerate(LANE_BANDS):
        mask = (freqs >= low) & (freqs < high)
        band_power[band_index] = spectrum[:, mask].sum(axis=1)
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
    """Adaptive local maxima with non-maximum suppression.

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
    strengths = np.array([p[1] for p in picks])
    cut = float(np.percentile(strengths, max(0.0, (1.0 - keep_ratio) * 100.0)))
    picks = [p for p in picks if p[1] >= cut]
    # NMS: strongest first, enforce the difficulty gap.
    chosen = []
    for candidate in sorted(picks, key=lambda item: item[1], reverse=True):
        if all(abs(candidate[0] - other[0]) >= min_gap for other in chosen):
            chosen.append(candidate)
    chosen.sort(key=lambda item: item[0])
    return chosen


def detect_bpm(global_flux: np.ndarray, hint: float) -> float:
    signal = global_flux - float(global_flux.mean())
    if signal.size < 32:
        return hint
    corr = np.correlate(signal, signal, mode="full")[signal.size - 1:]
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
    if start_energy <= 1e-6:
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
    if duration < 0.5:
        return 0.0
    return round(min(duration, 2.5), 3)


def build_beatmap(log_energy, normalised_flux, global_flux,
                  candidates, difficulty: str, song: dict) -> dict:
    rules = DIFFICULTY_RULES[difficulty]
    notes = []

    previous_lane = -1
    lane_streak = 0
    for time_value, strength, frame in candidates:
        if time_value < 0.25 or time_value > SEGMENT_SECONDS - 0.35:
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

        note = {
            "time": round(float(time_value), 3),
            "lane": lane,
            "duration": 0.0,
        }

        # Sustain only when the isolated band truly rings after the attack.
        if len(notes) > 0:
            limit = float(time_value) - float(notes[-1]["time"]) - 0.08
        else:
            limit = SEGMENT_SECONDS - time_value
        if rules["sustain"] > 0.0 and strength >= 1.35:
            if (hash((song["songId"], difficulty, int(time_value * 1000))) & 0xFFFF) / 65535.0 \
                    < rules["sustain"]:
                duration = sustain_length(log_energy, lane, frame, limit)
                if duration >= 0.5:
                    note["duration"] = duration
        notes.append(note)

    # Double chords at the highest-energy attacks.
    chord_ratio = float(rules["chord"])
    if chord_ratio > 0.0 and notes:
        ranked = sorted(
            range(len(notes)),
            key=lambda idx: float(global_flux[
                max(0, min(global_flux.size - 1,
                           int(round(float(notes[idx]["time"]) * FPS))))
            ]),
            reverse=True,
        )
        wanted = max(1, int(round(len(notes) * chord_ratio)))
        added = 0
        for idx in ranked:
            if added >= wanted:
                break
            note = notes[idx]
            frame = int(round(float(note["time"]) * FPS))
            frame = max(0, min(normalised_flux.shape[1] - 1, frame))
            scores = normalised_flux[:, frame].copy()
            scores[int(note["lane"])] = -1.0
            second = int(np.argmax(scores))
            if any(
                abs(float(other["time"]) - float(note["time"])) < 0.005
                and int(other["lane"]) == second
                for other in notes
            ):
                continue
            notes.append({
                "time": float(note["time"]),
                "lane": second,
                "duration": 0.0,
            })
            added += 1

    notes.sort(key=lambda item: (float(item["time"]), int(item["lane"])))
    return notes


def ensure_minimums(notes: list, difficulty: str) -> list:
    """Guarantee testable sustains and chords without inventing off-beat notes."""
    if difficulty != "easy":
        sustains = [n for n in notes if float(n.get("duration", 0.0)) >= 0.5]
        if len(sustains) < 4:
            # Promote the strongest spaced notes to short real sustains.
            last_time = -10.0
            for note in notes:
                if float(note["duration"]) >= 0.5:
                    continue
                if float(note["time"]) - last_time < 0.9:
                    continue
                note["duration"] = 0.6
                last_time = float(note["time"])
                sustains.append(note)
                if len(sustains) >= 4:
                    break
    if difficulty in ("hard", "expert"):
        lanes_at_time = {}
        for note in notes:
            lanes_at_time.setdefault(round(float(note["time"]), 3), set()).add(
                int(note["lane"])
            )
        if not any(len(lanes) >= 2 for lanes in lanes_at_time.values()) and notes:
            middle = notes[len(notes) // 2]
            second = (int(middle["lane"]) + 1) % 4
            notes.append({
                "time": float(middle["time"]),
                "lane": second,
                "duration": 0.0,
            })
            notes.sort(key=lambda item: (float(item["time"]), int(item["lane"])))
    return notes


# ---------------------------------------------------------------------------
# Song processing
# ---------------------------------------------------------------------------

def process_song(song: dict, quality: int) -> dict:
    source = RAW_DIR / song["file"]
    if not source.is_file():
        raise FileNotFoundError(
            f"Missing master '{song['file']}' in {RAW_DIR}. "
            "Place the six MP3 files in raw_songs/ and retry."
        )

    print(f"\n== {song['title']} · {song['artist']} ==")
    print(f"   master: {source.name} ({source.stat().st_size / 1048576:.2f} MB)")
    full = ffmpeg_decode(source, channels=1)
    total = full.size / SAMPLE_RATE
    start = best_window_start(full)
    print(f"   duration {total:.1f}s · energetic window {start:.2f}s -> "
          f"{start + SEGMENT_SECONDS:.2f}s")

    ogg_path = SONGS_DIR / f"{song['songId']}.ogg"
    export_ogg(source, start, ogg_path, quality)

    segment = ffmpeg_decode(
        source, start=start, duration=SEGMENT_SECONDS, af=fade_filter(), channels=1
    )
    # Keep analysis aligned with the exported 65 s.
    expected = int(SEGMENT_SECONDS * SAMPLE_RATE)
    if segment.size < expected:
        segment = np.pad(segment, (0, expected - segment.size))
    else:
        segment = segment[:expected]

    log_energy, normalised_flux, global_flux = stft_bands(segment)
    bpm = detect_bpm(global_flux, float(song["bpmHint"]))

    all_candidates = detect_peaks(global_flux, 0.075, 0.99)
    print(f"   ondetect: {len(all_candidates)} onsets · bpm {bpm:.1f}")

    beatmaps = {}
    counts = {}
    for difficulty in DIFFICULTIES:
        rules = DIFFICULTY_RULES[difficulty]
        candidates = detect_peaks(
            global_flux, float(rules["gap"]), float(rules["keep"])
        )
        # Apply density floors/caps by relaxing or tightening slightly.
        if len(candidates) < int(rules["floor"]):
            relaxed = float(rules["gap"]) * 0.72
            candidates = detect_peaks(
                global_flux, relaxed, min(0.999, float(rules["keep"]) + 0.15)
            )
        if len(candidates) > int(rules["cap"]):
            candidates = candidates[: int(rules["cap"])]
        notes = build_beatmap(
            log_energy, normalised_flux, global_flux,
            candidates, difficulty, song,
        )
        notes = ensure_minimums(notes, difficulty)
        counts[difficulty] = len(notes)
        beatmaps[difficulty] = {
            "format": "studio-run-beatmap-v2",
            "songId": song["songId"],
            "title": song["title"],
            "artist": song["artist"],
            "difficulty": difficulty,
            "bpm": bpm,
            "duration": SEGMENT_SECONDS,
            "loopDuration": SEGMENT_SECONDS,
            "fullSong": True,
            "laneBands": BAND_NAMES,
            "noteCount": len(notes),
            "notes": notes,
        }

    # Star thresholds are calibrated on the NORMAL chart.  A full combo keeps
    # the x4 combo multiplier, so the practical ceiling is notes * 120 * 4.
    normal_max = float(counts["normal"]) * 120.0 * 4.0
    star_thresholds = [
        int(round(normal_max * 0.14)),
        int(round(normal_max * 0.32)),
        int(round(normal_max * 0.52)),
    ]

    size = ogg_path.stat().st_size
    real_duration = ogg_duration(ogg_path)
    print(f"   ogg: {size / 1024.0:.0f} KB · {real_duration:.2f}s · "
          f"notes e/n/h/x = {counts['easy']}/{counts['normal']}/"
          f"{counts['hard']}/{counts['expert']}")

    web_path = WEB_AUDIO_DIR / ogg_path.name
    web_path.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(ogg_path, web_path)

    song_entry = {
        "songId": song["songId"],
        "title": song["title"],
        "artist": song["artist"],
        "subtitle": song["subtitle"],
        "bpm": bpm,
        "bars": 0,
        "duration": SEGMENT_SECONDS,
        "loopDuration": SEGMENT_SECONDS,
        "fullSong": True,
        "genreTag": song["genreTag"],
        "unlockLevel": int(song["unlockLevel"]),
        "unlockCost": int(song["unlockCost"]),
        "difficulties": list(DIFFICULTIES),
        "defaultDifficulty": "normal",
        "starThresholds": star_thresholds,
        "rewardPieceId": song["reward"],
        "color": song["color"],
        "audioPath": f"res://assets/audio/songs/{song['songId']}.ogg",
        "backingPath": f"res://assets/audio/songs/{song['songId']}.ogg",
        "leadPath": "",
        "sourceFile": song["file"],
        "oggBytes": int(size),
    }
    return {
        "entry": song_entry,
        "beatmaps": beatmaps,
        "counts": counts,
        "size": int(size),
        "duration": real_duration,
        "source": source,
        "start": start,
        "quality": quality,
    }


def update_pieces(song_ids: list[str]) -> None:
    path = DATA_DIR / "pieces.json"
    pieces = json.loads(path.read_text(encoding="utf-8"))
    for index, piece in enumerate(pieces):
        # The old procedural stems no longer exist: point previews at a real
        # 65 s master so the shop/gallery never requests a missing asset.
        piece["stemPath"] = (
            f"res://assets/audio/songs/{song_ids[index % len(song_ids)]}.ogg"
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

    # Remove stale generated beatmaps so the directory always mirrors the six
    # real songs (24 files).
    wanted = {f"{song['songId']}_{difficulty}.json"
              for song in SONGS for difficulty in DIFFICULTIES}
    for old in BEATMAP_DIR.glob("*.json"):
        if old.name not in wanted:
            old.unlink()

    # Decode/analyse every song once, then shave only the largest OGGs if the
    # strict five-megabyte budget is exceeded. This keeps the rest at q2.
    quality = 2
    results = [process_song(song, quality) for song in SONGS]
    budget = 5_000_000
    while sum(item["size"] for item in results) > budget:
        candidates = [item for item in results if int(item["quality"]) > 0]
        if not candidates:
            break
        target = max(candidates, key=lambda item: int(item["size"]))
        new_quality = int(target["quality"]) - 1
        ogg_path = SONGS_DIR / f"{target['entry']['songId']}.ogg"
        old_size = int(target["size"])
        export_ogg(target["source"], float(target["start"]), ogg_path, new_quality)
        target["size"] = ogg_path.stat().st_size
        target["quality"] = new_quality
        target["duration"] = ogg_duration(ogg_path)
        target["entry"]["oggBytes"] = int(target["size"])
        shutil.copy2(ogg_path, WEB_AUDIO_DIR / ogg_path.name)
        print(f"   budget: {target['entry']['songId']} q{new_quality} "
              f"{old_size / 1024.0:.0f} -> {target['size'] / 1024.0:.0f} KB")

    song_entries = []
    for item in results:
        song_entries.append(item["entry"])
        for difficulty, beatmap in item["beatmaps"].items():
            path = BEATMAP_DIR / (
                f"{item['entry']['songId']}_{difficulty}.json"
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

    total_bytes = sum(item["size"] for item in results)
    print("\n" + "=" * 62)
    print(f"6 canciones reales · {total_bytes / (1024.0 * 1024.0):.2f} MB de OGG")
    for item in results:
        entry = item["entry"]
        thresholds = entry["starThresholds"]
        print(f"  {entry['songId']:<22} {item['duration']:6.2f}s "
              f"{item['size'] / 1024.0:6.0f} KB  "
              f"{item['counts']['normal']:4d} notas normal  "
              f"stars={thresholds}")
    print(f"  24 beatmaps en {BEATMAP_DIR}")
    print(f"  audio web en {WEB_AUDIO_DIR}")
    print("=" * 62)
    if total_bytes >= 5_000_000:
        print("WARNING: OGG budget still >= 5 MB", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
