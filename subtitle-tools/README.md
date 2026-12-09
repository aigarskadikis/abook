# Subtitles from MKV recordings

Creates an `.srt` subtitle file next to a video. Speech recognition runs on this
computer's CPU; audio is never uploaded. Internet is only needed for setup.

## Use

```bash
cd ~/Videos
./subtitle-tools/mkv2srt.py "VIDEO.mkv"
```

With the language and some vocabulary, which gives better spelling and punctuation:

```bash
./subtitle-tools/mkv2srt.py "VIDEO.mkv" -l en \
  -w "Hello. This is a Zabbix 8.0 tutorial, with full punctuation. Zabbix, ICMP ping, Nginx."
```

| Option | Meaning |
|---|---|
| `-l`, `--language` | Spoken language (`en`, `lv`, ...). Default: detect |
| `-w`, `--hotwords` | Product names and terms that are said in the video |
| `-t`, `--track` | Audio track number, starting from 0 |
| `-o`, `--output` | Different output file |
| `-f`, `--force` | Overwrite an existing `.srt` (loses manual corrections) |

Or ask Claude Code:

> Generate subtitles for "VIDEO.mkv" using subtitle-tools, and review the text.

## Review the result

- `CHECK: possible missing words ...` lines mark detected speech with no text.
  Listen to those moments. Some are only breaths or noise.
- Look for misheard words. In the first video "older releases" became "all their releases".
- Filler words and false starts are often left out.

## Setup

Already done on this computer. On another one, copy this folder without `.venv`, then:

```bash
sudo apt install ffmpeg python3-venv
./setup.sh
```

It installs `requirements.txt` into `.venv` and downloads the model if it is missing.
If this folder is moved or renamed, delete `.venv` and run `./setup.sh` again.

## Software stack

| Component | Version | Role |
|---|---|---|
| Debian | 13 | Operating system |
| FFmpeg | 7.1.6 | Extracts the audio as 16 kHz mono |
| Python | 3.13.5 | Runs the script |
| faster-whisper | 1.2.1 | Speech recognition library |
| CTranslate2 | 4.9.2 | Runs the model on the CPU (int8) |
| Whisper large-v3-turbo | `mobiuslabsgmbh/faster-whisper-large-v3-turbo` | Speech model |
| Silero VAD, with ONNX Runtime | 1.32.0 (ONNX Runtime) | Finds where there is speech |
| NumPy | 2.5.5 | Holds the audio samples |

All Python packages are pinned in `requirements.txt`.

### How it works

1. FFmpeg decodes the audio track.
2. Silero VAD skips the silence.
3. Whisper produces words with timestamps.
4. The script groups words into subtitles of up to about 84 characters and 7 seconds,
   preferring breaks at punctuation and pauses.
5. It writes the `.srt` and lists places where words may be missing.

## Files

| Path | Content | Size |
|---|---|---|
| `mkv2srt.py` | The script | small |
| `setup.sh` | One-time setup | small |
| `requirements.txt` | Pinned Python dependencies | small |
| `.venv/` | Installed packages; `setup.sh` recreates it | 418 MB |
| `models/` | Speech model; `setup.sh` downloads it again | 1.6 GB |

## Speed

A 7:17 video took 2 min 19 s on an Intel i7-1165G7 (8 threads, no GPU).

## Known limits

- **No translation.** Subtitles are in the spoken language; the turbo model is not trained
  to translate. Ask Claude Code to translate the finished `.srt` instead.
- **PyAV 19 does not work with faster-whisper 1.2.1's audio decoder**
  (`unexpected keyword argument 'metadata_errors'`). The script avoids it by decoding with FFmpeg.
