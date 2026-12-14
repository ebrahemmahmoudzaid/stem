"""Compile Java for Android and replay public evaluation samples on the desktop JVM."""
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile

from train_portable import OUT, glyphs, science

root = OUT.parent
sdk = Path(os.environ["ANDROID_HOME"])
metrics = json.loads((OUT/"metrics.json").read_text())
with tempfile.TemporaryDirectory() as work:
    subprocess.run(["javac", "--release", "8", "-d", work, root/"PortableModels.java",
                    root/"CheckPortable.java"], check=True)
    suffix = ".bat" if os.name == "nt" else ""
    d8 = sdk/"build-tools"/os.getenv("BUILD_TOOLS", "36.0.0")/("d8"+suffix)
    subprocess.run([d8, "--min-api", "24", "--output", work,
                    *Path(work).rglob("PortableModels*.class")], check=True)
    print("Android DEX bytes", (Path(work)/"classes.dex").stat().st_size)
    x, y = glyphs("test", 18800)
    train, validation = science("train"), science("validation")
    expected = {"glyph": metrics["emnist"]["correct"]}
    with subprocess.Popen(["java", "-cp", work, "CheckPortable", OUT],
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as runner:
        send = runner.stdin.write
        send(struct.pack(">I", len(y)))
        for pixels, label in zip(x,y):
            send(pixels.tobytes()+bytes([label]))
        for key in sorted(train):
            seen = {" ".join(t.lower().split()) for t,_ in train[key]}
            held = [(t.encode(),s) for t,s in validation[key] if " ".join(t.lower().split()) not in seen]
            expected[f"marks-{key}"] = metrics["asap"][str(key)]["correct"]
            send(struct.pack(">I", len(held)))
            for text, mark in held:
                send(struct.pack(">I", len(text))+text+bytes([mark]))
        runner.stdin.close()
        output = runner.stdout.read().decode()
        if runner.wait():
            raise RuntimeError("JVM inference failed")
    print(output)
    actual = {line.split()[0]:int(line.split()[1].split("/")[0]) for line in output.splitlines()}
    if expected != actual:
        raise ValueError(f"Check score parity: {expected} vs {actual}")
