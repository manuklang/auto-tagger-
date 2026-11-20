#!/bin/bash
# Generates 1-second silent audio fixtures. OGG has no available encoder -> not covered.
set -euo pipefail
cd "$(dirname "$0")/../Tests/TaggerCoreTests/Fixtures"
rm -f silence.*

# 1 second of 16-bit mono 44.1kHz silence as WAV (header + zeros).
python3 - <<'PY'
import struct, wave
w = wave.open("silence.wav", "wb")
w.setnchannels(1); w.setsampwidth(2); w.setframerate(44100)
w.writeframes(b"\x00\x00" * 44100)
w.close()
PY

afconvert -f AIFF -d BEI16 silence.wav silence.aiff
afconvert -f flac -d flac silence.wav silence.flac
afconvert -f m4af -d aac silence.wav silence.m4a

# MP3: 40 silent MPEG-1 Layer III frames (FF FB 90 64 + 413 zero bytes each).
python3 - <<'PY'
frame = bytes([0xFF, 0xFB, 0x90, 0x64]) + bytes(413)
open("silence.mp3", "wb").write(frame * 40)
PY
ls -l
