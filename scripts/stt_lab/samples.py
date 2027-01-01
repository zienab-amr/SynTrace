"""Rebuild the two public test inputs. No keys, private meeting files or uploads."""

import hashlib
import io
import subprocess
import sys
import tarfile
import tempfile
import wave
from pathlib import Path

WAV_HASHES = {
    "original": "caf690e84c2a71acd8a49fbf14796328b5267adb9e5c34834204dbfb93de7acd",
    "plus7": "196ada7e5bfaeb54534334e1a137a7e9cdd35c9d9e5560964b7a06de23d793f3",
}
FRAMES = 544112
ROOT = "https://huggingface.co/datasets/"
MIX = "Perle-ai/ASR_Code_Switch/resolve/1cc5950241e02500c43e39e8f37cce93c2dca5fb/data/egyptian_arabic_english/audio/"
CLIPS = [
    (
        "04b51c6a-b4bf-4e98-bada-bb23be21bbc1",
        "736afbf448ae5946c4b200949d5c709dee4bbdfe7644a99dde59784b6e2fd5af",
    ),
    (
        "0b1e3c47-7367-4401-9cb3-ce0f37d70a69",
        "bf3ca6f85b3e9d2ea4b872b33b0d4abbbf52d1ab551abc465b91a5472dca1d35",
    ),
    (
        "0d64a9fc-6a96-48ab-ac07-ea36ab6c9027",
        "697424358ece9f15491eb126a5e9a961c3f1dd5fef18d297e1ed8f3476726c04",
    ),
]


def verify(data, digest):
    if hashlib.sha256(data).hexdigest() != digest:
        raise ValueError("Input checksum mismatch")
    return data


def download(path, digest, *, prefix=False):
    options = ["--range", "0-524287"] if prefix else []
    data = subprocess.check_output(
        [
            "curl",
            "-q",
            "--fail",
            "--silent",
            "--location",
            "--proto",
            "=https",
            "--max-time",
            "45",
            "--max-filesize",
            "12000000",
            *options,
            ROOT + path,
        ],
        timeout=50,
    )
    return verify(data, digest)


def sources():
    from pyarrow import parquet

    header = download(
        "MohamedGomaa30/EGYSpeak/resolve/59c40fc6833382a743c180f50addcda5edaa47c3/train/audio_shard_0000.tar",
        "7bee8f91aa8e8cd0d1e475c17904cd974029329dae0f4963a7fc0b447e5421ca",
        prefix=True,
    )
    with tarfile.open(fileobj=io.BytesIO(header), mode="r:") as archive:
        item = archive.next()
        if not item.isfile() or item.name != "wavs/001IWH_1218.wav":
            raise ValueError("Unexpected clip")
        yield ".wav", archive.extractfile(item).read()

    data = download(
        "hf-internal-testing/librispeech_asr_dummy/resolve/5be91486e11a2d616f4ec5db8d3fd248585ac07a/clean/validation-00000-of-00001.parquet",
        "4e69a06fa5edc90921e5e7e39a7084881f8b3ed9c805c574f4f39c6fde27c603",
    )
    row = parquet.read_table(io.BytesIO(data), columns=["audio", "id"]).slice(6, 1).to_pylist()[0]
    if row["id"] != "1272-128104-0006":
        raise ValueError("Unexpected English sample")
    yield ".flac", row["audio"]["bytes"]
    for name, digest in CLIPS:
        yield ".mp3", download(MIX + name + ".mp3", digest)


def decode(extension, data):
    from imageio_ffmpeg import get_ffmpeg_exe

    # A seekable file preserves the MP3 encoder padding metadata.
    with tempfile.NamedTemporaryFile(suffix=extension) as f:
        f.write(data)
        f.flush()
        return subprocess.check_output(
            [
                get_ffmpeg_exe(),
                "-nostdin",
                "-v",
                "error",
                "-i",
                f.name,
                "-ac",
                "1",
                "-ar",
                "16000",
                "-f",
                "s16le",
                "-",
            ],
            timeout=10,
        )


def generate(directory):
    import numpy as np

    clips = [decode(*source) for source in sources()]
    for variant, digest in WAV_HASHES.items():
        out = io.BytesIO()
        with wave.open(out, "wb") as wav:
            wav.setparams((1, 2, 16000, 0, "NONE", "not compressed"))
            for i, clip in enumerate(clips):
                if variant == "plus7" and i == 1:
                    scaled = np.rint(np.frombuffer(clip, dtype="<i2") * 10 ** (7 / 20))
                    if np.max(np.abs(scaled)) > 32767:
                        raise ValueError("Clipping")
                    clip = scaled.astype("<i2").tobytes()
                wav.writeframes(clip)
                wav.writeframes(bytes(16000))
        payload = verify(out.getvalue(), digest)
        with (directory / (variant + ".wav")).open("xb") as f:
            f.write(payload)
        print(variant, "verified", FRAMES / 16000, "seconds")


if __name__ == "__main__":
    generate(Path(sys.argv[1]))
