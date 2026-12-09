#!/usr/bin/env python3
"""Generate VIDEO.srt next to VIDEO.mkv, using a local Whisper model."""
import argparse, os, subprocess, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
VENV = HERE / ".venv"
if Path(sys.prefix).resolve() != VENV.resolve():
    py = VENV / "bin/python"
    if not py.exists():
        sys.exit(f"Not set up yet. Run: {HERE}/setup.sh")
    os.execv(py, [str(py), str(Path(__file__).resolve()), *sys.argv[1:]])

RATE = 16000
MAX_CHARS, MAX_SECONDS = 84, 7
# Words that should not end a subtitle
WEAK = set("the a an of to and in is on with if that this or will i we for be our my".split())


def load_audio(video, track):
    # Decode with the ffmpeg program: faster-whisper 1.2.1's own decoder fails with PyAV 19.
    import numpy as np
    p = subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-i", str(video), "-map", f"0:a:{track}",
                        "-ac", "1", "-ar", str(RATE), "-f", "s16le", "-"], stdout=subprocess.PIPE)
    if p.returncode or not p.stdout:
        sys.exit("ffmpeg could not read the audio track")
    return np.frombuffer(p.stdout, np.int16).astype(np.float32) / 32768


def split_cues(W):
    """Choose the cue breaks with the lowest total cost (dynamic programming)."""
    N = len(W)
    best, prev = [0.0] + [float("inf")] * N, [0] * (N + 1)
    for j in range(1, N + 1):
        last = W[j - 1][2].strip() or " "
        gap = W[j][0] - W[j - 1][1] if j < N else 9
        end = 0 if last[-1] in ".?!" else 1 if last[-1] == "," else 7 if last.lower() in WEAK else 4
        for i in range(max(0, j - 25), j):
            n = len("".join(w[2] for w in W[i:j]).strip())
            d = W[j - 1][1] - W[i][0]
            c = ((n - 55) / 25) ** 2 + 1 + end - min(gap, 1)
            c += 100 * (n > MAX_CHARS) + 4 * max(0, d - MAX_SECONDS) + 4 * (d < 1.2)
            for k in range(i, j - 1):
                c += 1.5 * W[k][2].strip().endswith((".", "?", "!"))
                c += 4 * (W[k + 1][0] - W[k][1] > 1.5)
            if best[i] + c < best[j]:
                best[j], prev[j] = best[i] + c, i
    cues, j = [], N
    while j:
        cues.append((prev[j], j))
        j = prev[j]
    return cues[::-1]


def stamp(t):
    n = round(t * 1000)
    return f"{n//3600000:02}:{n//60000%60:02}:{n//1000%60:02},{n%1000:03}"


def wrap(t):
    spaces = [i for i, c in enumerate(t) if c == " "]
    if len(t) <= 42 or not spaces:
        return t
    i = min(spaces, key=lambda i: abs(i - len(t) / 2) - (6 if t[i - 1] in ",.?!" else 0))
    return t[:i] + "\n" + t[i + 1:]


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("video", type=Path)
    ap.add_argument("-o", "--output", type=Path, help="default: same name and folder, .srt")
    ap.add_argument("-l", "--language", help="spoken language, e.g. en or lv (default: detect)")
    ap.add_argument("-w", "--hotwords", help="names and terms to spell correctly; full sentences also encourage punctuation")
    ap.add_argument("-t", "--track", type=int, default=0, help="audio track number, from 0")
    ap.add_argument("-f", "--force", action="store_true", help="overwrite an existing .srt")
    a = ap.parse_args()
    out = a.output or a.video.with_suffix(".srt")
    if not a.video.is_file():
        sys.exit(f"No such file: {a.video}")
    if out.resolve() == a.video.resolve():
        sys.exit("Output would overwrite the video")
    if out.exists() and not a.force:
        sys.exit(f"{out} already exists (use --force to overwrite)")
    model_dir = HERE / "models/large-v3-turbo"
    if not (model_dir / "model.bin").exists():
        sys.exit(f"Model missing. Run: {HERE}/setup.sh")

    audio = load_audio(a.video, a.track)
    from faster_whisper import WhisperModel
    from faster_whisper.vad import get_speech_timestamps
    model = WhisperModel(str(model_dir), device="cpu", compute_type="int8", cpu_threads=os.cpu_count() or 4)
    segs, info = model.transcribe(audio, language=a.language, hotwords=a.hotwords, vad_filter=True,
                                  word_timestamps=True, beam_size=5, condition_on_previous_text=False)
    print(f"Language: {info.language}, length: {len(audio)/RATE:.0f} s", flush=True)
    W = []
    for s in segs:
        print(f"[{stamp(s.start)}]{s.text}", flush=True)
        W += [(w.start, w.end, w.word) for w in s.words]
    if not W:
        sys.exit("No speech found; nothing written")

    cues = split_cues(W)
    with open(out, "w", encoding="utf-8") as f:
        for n, (i, j) in enumerate(cues, 1):
            end = min(W[j - 1][1] + 0.4, W[j][0] if j < len(W) else len(audio) / RATE)
            end = max(end, W[i][0] + 0.05)
            f.write(f"{n}\n{stamp(W[i][0])} --> {stamp(end)}\n{wrap(''.join(w[2] for w in W[i:j]).strip())}\n\n")
    print(f"Wrote {len(cues)} subtitles to {out}")

    # Whisper sometimes drops a phrase: list detected speech that has no words on it.
    edges = [(0, 0)] + [(w[0], w[1]) for w in W] + [(len(audio) / RATE,) * 2]
    speech = [(s["start"] / RATE, s["end"] / RATE) for s in get_speech_timestamps(audio)]
    for (_, g0), (g1, _) in zip(edges, edges[1:]):
        if sum(max(0, min(g1, e) - max(g0, s)) for s, e in speech) > 1:
            print(f"CHECK: possible missing words {stamp(g0)} - {stamp(g1)}")


if __name__ == "__main__":
    main()
