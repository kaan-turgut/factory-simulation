"""Builds the machine sound loops in assets/audio/ from CC0 Freesound recordings.

Run with Blender's Python, which ships the `aud` audio library (decode/encode) and numpy:

    SOURCES=<folder with <freesound id>.ogg files> \
    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup \
        --python tools/audio/build_sounds.py

The source files are Freesound's high-quality previews, named by sound id (see CREDITS.md and
SOURCES below). Every recipe mixes one or more layers into a loop of exactly LENGTH seconds whose
end crossfades into its start, so Godot can loop it without a click. Positional loops are mono;
the hall ambience stays stereo. Loudness is normalised per loop (TARGET_DB RMS); the game sets the
relative level of each machine type.
"""

import os
import sys

import aud
import numpy as np

RATE = 44100
TARGET_DB = -18.0
XFADE = 0.6
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, "assets", "audio")
SOURCES_DIR = os.environ.get("SOURCES", "")

# Freesound id -> (author, title). All CC0 1.0.
SOURCES = {
    "569332": ("PegasusCZ", "Gas burner 01"),
    "696180": ("alexdarek", "Industrial fan"),
    "503572": ("nickmaysoundmusic", "Oven_opening_closing_door_operating_fan_tray_metal"),
    "519027": ("Kinoton", "Industrial Conveyor Belt"),
    "712269": ("JohnyTud", "IndustrialMachine"),
    "645117": ("pedrgloria", "Paint mixer machine"),
    "478247": ("TiesWijnen", "Conveyor belt"),
    "405011": ("kyles", "paper cutter machine newspaper hydraulic or air pressure mechanical 4 cuts"),
    "434699": ("f-r-a-g-i-l-e", "Bag Sealing Machine"),
    "444574": ("+katzen+", "vacuumpak-machine"),
    "34181": ("Dalibor", "machine for a bottles"),
    "861613": ("kkenny101", "Compressed Air Pressure Release Valve Loop (Synthetic)"),
    "751348": ("lastraindrop", "Drum washing machine drying clothes"),
    "716692": ("todorrobot", "Rock tumbler filled with Obsidian"),
    "783837": ("chungus43A", "Large cooling fan sound"),
    "460770": ("be_a_hero_not_a_patriot", "forklift, lifting fork arm, electric"),
    "221927": ("peridactyloptrix", "Forklift reverse beeping"),
    "455816": ("kyles", "noisy industrial factory ambience2 with releases"),
}

ONE_SHOTS = {"oven_door"}

_cache = {}


def load(sid, stereo=False):
    key = (sid, stereo)
    if key not in _cache:
        path = os.path.join(SOURCES_DIR, sid + ".ogg")
        sound = aud.Sound(path).resample(RATE, True)
        data = sound.data().astype(np.float64)
        if data.shape[1] == 1:
            data = np.repeat(data, 2, axis=1)
        _cache[key] = data if stereo else data.mean(axis=1, keepdims=True)
    return _cache[key]


def cut(sid, start, end, pitch=1.0, stereo=False):
    """Seconds [start, end) of a source; pitch > 1 plays it faster and higher."""
    data = load(sid, stereo)[int(start * RATE):int(end * RATE)]
    if pitch != 1.0:
        old = np.arange(len(data))
        new = np.arange(0, len(data) - 1, pitch)
        data = np.stack([np.interp(new, old, data[:, c]) for c in range(data.shape[1])], axis=1)
    return data


def rms_db(data):
    return 20 * np.log10(np.sqrt(np.mean(data ** 2)) + 1e-12)


def gain(data, db):
    return data * 10 ** (db / 20)


def level(data, db):
    """Scales a layer to an RMS level in dBFS."""
    return gain(data, db - rms_db(data))


def ramp(n):
    return np.sin(np.linspace(0, np.pi / 2, n)) ** 2


def lengthen(data, seconds):
    """Repeats a segment with equal-power crossfades until it is at least `seconds` long."""
    need = int(seconds * RATE)
    fade = min(int(XFADE * RATE), len(data) // 3)
    out = data.copy()
    while len(out) < need:
        up = np.sqrt(ramp(fade))[:, None]
        down = np.sqrt(1 - ramp(fade))[:, None]
        joined = out[-fade:] * down + data[:fade] * up
        out = np.concatenate([out[:-fade], joined, data[fade:]])
    return out


def loop(data, seconds):
    """Exactly `seconds` long; the tail beyond the loop point is crossfaded into the start."""
    length = int(seconds * RATE)
    fade = int(XFADE * RATE)
    data = lengthen(data, seconds + XFADE + 0.05)
    out = data[:length].copy()
    up = np.sqrt(ramp(fade))[:, None]
    down = np.sqrt(1 - ramp(fade))[:, None]
    out[:fade] = data[:fade] * up + data[length:length + fade] * down
    return out


def onsets(sid, start, end, count, spacing=1.0):
    """The `count` sharpest attacks in [start, end), in seconds, at least `spacing` apart."""
    data = load(sid)[:, 0]
    hop = int(0.01 * RATE)
    frames = np.array([np.sqrt(np.mean(data[i:i + hop] ** 2)) + 1e-9
        for i in range(int(start * RATE), int(end * RATE) - hop, hop)])
    db = 20 * np.log10(frames)
    rise = np.array([db[i] - db[max(0, i - 10):i].mean() if i > 0 else 0 for i in range(len(db))])
    picked = []
    for index in np.argsort(-rise):
        at = start + index * 0.01
        if all(abs(at - other) >= spacing for other in picked):
            picked.append(at)
        if len(picked) == count:
            break
    return sorted(picked)


def hit(sid, at, length, fade_out=0.25, pitch=1.0):
    data = cut(sid, max(0.0, at - 0.03), at + length, pitch)
    fade = int(fade_out * RATE)
    data[-fade:] *= (1 - ramp(fade))[:, None]
    data[:int(0.01 * RATE)] *= ramp(int(0.01 * RATE))[:, None]
    return data


def place(bed, piece, at):
    """Adds a one-shot into a loop at `at` seconds, wrapping around the loop point."""
    start = int(at * RATE)
    for index in range(len(piece)):
        bed[(start + index) % len(bed)] += piece[index]
    return bed


def lowpass(data, cutoff):
    """One-pole low-pass, run twice; enough to push a bed into the background."""
    a = np.exp(-2 * np.pi * cutoff / RATE)
    for _ in range(2):
        out = np.empty_like(data)
        state = np.zeros(data.shape[1])
        for i in range(len(data)):
            state = (1 - a) * data[i] + a * state
            out[i] = state
        data = out
    return data


def period(sid, start, end):
    """Repeat period of a pulsed sound (the reverse beeper), from its envelope autocorrelation."""
    data = load(sid)[int(start * RATE):int(end * RATE), 0]
    hop = int(0.005 * RATE)
    env = np.array([np.abs(data[i:i + hop]).mean() for i in range(0, len(data) - hop, hop)])
    env -= env.mean()
    corr = np.correlate(env, env, "full")[len(env) - 1:]
    lo, hi = int(0.3 / 0.005), int(2.0 / 0.005)
    return (lo + int(np.argmax(corr[lo:hi]))) * 0.005


def mix(*layers):
    length = min(len(layer) for layer in layers)
    return sum(layer[:length] for layer in layers)


def recipes():
    sounds = {}
    sounds["oven"] = mix(
        level(loop(cut("569332", 3.5, 17.0), 12.0), -20),
        level(loop(cut("696180", 2.0, 26.0, 0.9), 12.0), -25))
    door = onsets("503572", 3.0, 7.5, 1)[0]
    sounds["oven_door"] = hit("503572", door, 1.6, 0.5)
    sounds["enrober"] = mix(
        level(loop(cut("519027", 8.0, 40.0), 14.0), -20),
        level(loop(cut("696180", 2.0, 26.0, 0.75), 14.0), -28))
    sounds["extruder"] = mix(
        level(loop(cut("712269", 0.0, 3.1), 12.0), -20),
        level(loop(cut("645117", 4.0, 40.0, 0.62), 12.0), -25))
    sounds["mixer"] = level(loop(cut("645117", 4.0, 60.0), 14.0), -20)
    sounds["gum_mixer"] = mix(
        level(loop(cut("645117", 4.0, 60.0, 0.66), 14.0), -20),
        level(loop(cut("712269", 0.0, 3.1, 0.85), 14.0), -26))
    sounds["spreader"] = mix(
        level(loop(cut("478247", 0.5, 16.0), 12.0), -21),
        level(loop(cut("645117", 4.0, 40.0, 1.35), 12.0), -28))
    belt = level(loop(cut("478247", 0.5, 16.0, 0.9), 10.0), -24)
    for index, at in enumerate(onsets("405011", 0.0, 70.0, 4, 2.0)):
        chop = level(hit("405011", at, 0.7, 0.3), -14)
        place(belt, chop, index * 2.5 + 0.2)
    sounds["cutter"] = belt
    sounds["wrapper"] = mix(
        level(loop(cut("434699", 4.0, 90.0), 16.0), -20),
        level(loop(cut("519027", 40.0, 90.0, 1.1), 16.0), -28))
    sounds["wallet_packer"] = mix(
        level(loop(cut("444574", 0.9, 8.8), 7.9), -21),
        level(loop(cut("478247", 0.5, 16.0, 1.15), 7.9), -27))
    sounds["bottle_filler"] = mix(
        level(loop(cut("34181", 0.1, 4.4), 8.0), -20),
        level(loop(cut("861613", 0.5, 15.0), 8.0), -34))
    sounds["coating_pan"] = mix(
        level(loop(cut("751348", 5.0, 140.0), 16.0), -21),
        level(loop(cut("716692", 1.5, 15.0), 16.0), -25))
    sounds["cooling_tunnel"] = mix(
        level(loop(cut("783837", 0.0, 4.8), 9.6), -22),
        level(loop(cut("478247", 0.5, 16.0, 0.8), 9.6), -25))
    sounds["conditioner"] = mix(
        level(loop(cut("696180", 2.0, 26.0), 12.0), -20),
        level(loop(cut("478247", 0.5, 16.0, 0.7), 12.0), -27))
    sounds["forming"] = mix(
        level(loop(cut("519027", 40.0, 90.0, 0.85), 12.0), -21),
        level(loop(cut("645117", 4.0, 40.0, 1.1), 12.0), -27))
    sounds["forklift"] = level(loop(cut("460770", 10.8, 15.6), 9.6), -20)
    beat = period("221927", 2.0, 19.0)
    beats = max(1, round(6.0 / beat))
    sounds["forklift_beep"] = level(loop(cut("221927", 2.0, 20.0), beat * beats), -20)
    sounds["hall"] = level(loop(lowpass(cut("455816", 3.0, 72.0, stereo=True), 2600.0), 30.0), -22)
    return sounds


def soft_limit(data, knee=0.6):
    """Leaves everything under the knee alone and bends peaks smoothly below 1.0."""
    size = np.abs(data)
    over = size > knee
    bent = knee + (1 - knee) * np.tanh((size - knee) / (1 - knee))
    return np.where(over, np.sign(data) * bent, data)


def write(name, data):
    if name in ONE_SHOTS:
        data = gain(data, -3 - 20 * np.log10(np.abs(data).max()))
    else:
        data = soft_limit(level(data, TARGET_DB))
    channels = aud.CHANNELS_STEREO if data.shape[1] == 2 else aud.CHANNELS_MONO
    sound = aud.Sound.buffer(np.ascontiguousarray(data, dtype=np.float32), RATE)
    path = os.path.join(OUT, name + ".ogg")
    sound.write(path, RATE, channels, aud.FORMAT_FLOAT32, aud.CONTAINER_OGG, aud.CODEC_VORBIS, 96000)
    print("%-15s %5.1f s  %s  %4.1f dB  %d kB" % (name, len(data) / RATE,
        "stereo" if data.shape[1] == 2 else "mono  ", rms_db(data), os.path.getsize(path) // 1024))


def main():
    if not SOURCES_DIR or not os.path.isdir(SOURCES_DIR):
        sys.exit("Set SOURCES to the folder holding the Freesound previews (<id>.ogg).")
    missing = [sid for sid in SOURCES if not os.path.exists(os.path.join(SOURCES_DIR, sid + ".ogg"))]
    if missing:
        sys.exit("Missing sources: " + ", ".join(missing))
    os.makedirs(OUT, exist_ok=True)
    for name, data in recipes().items():
        write(name, data)


main()
