"""Generate two temporary projects using silent media and hand-timed words.

Run after swift build. Only this example requires ffmpeg and Python 3.
"""
import json
from pathlib import Path
import subprocess
import tempfile

bin_dir = Path(__file__).resolve().parents[1] / ".build/debug"
root = Path(tempfile.mkdtemp(prefix="clip-captions-"))


def example(preset):
    project = root / preset
    print(project, flush=True)

    def run(name, *args):
        output = subprocess.check_output([bin_dir / name, *args])
        return json.loads(output)

    def captions(command, *options):
        return run("clip-captions-tool", command, "--project", project, *options)

    def clip(command, *options):
        return run("clip-tool", "clips", command, "--project", project, *options)

    run("clip-tool", "project", "create", project, "--preset", preset)
    media = "media/example.mov"
    subprocess.run([
        "ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i",
        "color=c=0x215253:s=480x270:r=30", "-f", "lavfi", "-i",
        "anullsrc=r=44100:cl=mono", "-t", "3", "-c:v", "libx264",
        "-c:a", "aac", project / media,
    ], check=True)
    clip("add", "--track", "video", "--media", media)
    for i, word in enumerate("Follow the highlighted word".split()):
        captions("words", "--media", media, "--action", "insert", "--text", word,
                 "--start", str(i * 0.6), "--end", str((i + 1) * 0.6))
    settings = captions("configure", "--max-words", "4")
    assert settings["status"] == "missing"
    timeline = project / "timelines" / (preset + ".json")
    original = timeline.read_bytes()
    captions("preview", "--at", "0.67")
    captions("preview", "--from", "0.3", "--to", "1.4", "--transparent")
    rendered = captions("render")
    assert original == timeline.read_bytes()
    clip("add", "--track", "overlay", "--media", rendered["media"])
    assert captions("status")["placed"]
    with open(settings["style"], "a") as css:
        css.write("\n.active { color: #9dffce; }\n")
    assert captions("status")["status"] == "stale"
    # A second render must replace the old overlay, not extend the shorter cut.
    clip("trim", "c1", "--duration", "2.5")
    replacement = captions("render")
    assert replacement["frames"] == 75
    clip("remove", replacement["replace"])
    clip("add", "--track", "overlay", "--media", replacement["media"])
    status = captions("status")
    assert status["status"] == "current" and status["placed"]
    run("clip-tool", "export", "--project", project)


if __name__ == "__main__":
    for orientation in ["youtube", "shorts"]:
        example(orientation)
