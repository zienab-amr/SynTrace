#!/usr/bin/env bash
set -euo pipefail
cd "$1"
echo "We agreed that users must be able to download invoices as PDF files. Nora will test PDF downloads by Friday. CSV export is out of scope." |
  python -m piper -m lessac.onnx --noise-scale 0 --noise-w-scale 0 --sentence-silence 0.16 -f speech.wav
ffmpeg -loglevel error -nostdin -i speech.wav -ac 1 -ar 16000 -f s16le english.pcm
