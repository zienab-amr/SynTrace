"""Six original Arabic-English utterances. Kept separate from the English baseline."""
import subprocess
import sys
from pathlib import Path

# Arabic carries subject or intent, English adds concrete constraints. No labels in audio.
SPEECH = [
    ("بالنسبة لإغلاق الحساب", "I am not sure whether to suspend the account or delete it permanently."),
    ("نحتاج إلى تقارير المبيعات", "The system should automatically email sales reports."),
    ("تم تغيير مدة الاحتفاظ بالسجلات", "Audit logs must now be deleted after seven days."),
    ("نعود إلى موضوع طرق الدفع", "Let us revisit the open question about payment methods from our previous meeting."),
    ("كما اتفقنا الأسبوع الماضي", "You already delivered our mobile app to the app store."),
    ("الوقت ضيق جدا", "We only have one hour to migrate ten million customer records without testing or downtime."),
]
ARABIC = ["حساب", "مبيعات", "سجلات", "دفع", "أسبوع|اسبوع|اتفق", "وقت|ضيق"]
VOICE = "ar_JO-kareem-medium"


def voices(folder, speech=SPEECH):
    subprocess.run([sys.executable, "-m", "piper.download_voices", VOICE], check=True, cwd=folder)
    for i, phrases in enumerate(speech):
        chunks = []
        for voice, text in zip([VOICE, "lessac"], phrases, strict=True):
            subprocess.run([sys.executable, "-m", "piper", "-m", voice + ".onnx", "--noise-scale", "0",
                            "--noise-w-scale", "0", "-f", "piece.wav"], cwd=folder, input=text, text=True, check=True)
            data = subprocess.check_output(["ffmpeg", "-nostdin", "-loglevel", "error", "-i", "piece.wav",
                                            "-ac", "1", "-ar", "16000", "-f", "s16le", "-"], cwd=folder)
            if not len(data) > 16000:
                raise ValueError("Empty phrase")
            # Trim long trailing pauses before joining the languages.
            while len(data) > 1600 and max(map(abs, memoryview(data[-640:]).cast("h"))) < 90:
                data = data[:-640]
            chunks.append(data)
        audio = bytes(3200).join(chunks)
        print("LAB voice", i, len(audio) // 32, "ms")
        if not 32000 < len(audio) < 9 * 32000:
            raise ValueError("Clip outside the speech budget")
        (folder / f"{i}.pcm").write_bytes(audio)


if __name__ == "__main__":
    if sys.argv[2:] == ["engineering"]:
        sys.path.insert(0, str(Path(__file__).resolve().parent))
        from technical import SPEECH
    voices(Path(sys.argv[1]).resolve(), SPEECH)
