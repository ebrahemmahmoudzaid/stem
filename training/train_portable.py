"""CPU pilot. Train compact models without uploading or retaining student records."""
import csv
import gzip
import io
import json
from pathlib import Path
import re
import struct
import urllib.request

import numpy as np

OUT = Path(__file__).parent / "portable"
EMNIST = "Heliosoph/EMNIST/resolve/e1ce0ec731a6482d8a708c641c2030d6a6cc1f31/"
ASAP = "nlpatunt/D_ASAP-SAS/resolve/f97ad6415c94c763b901423b72f78f1fbf46d630/"
ALPHABET = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabdefghnqrt"
rng = np.random.default_rng(42)


def fetch(path):
    with urllib.request.urlopen("https://huggingface.co/datasets/" + path, timeout=90) as f:
        return f.read()


def glyphs(split, n):
    def idx(part):
        return gzip.decompress(fetch(EMNIST + f"emnist-balanced-{split}-{part}.gz"))
    x = idx("images-idx3-ubyte")
    y = idx("labels-idx1-ubyte")
    assert struct.unpack(">4I", x[:16]) == (2051, n, 28, 28)
    assert struct.unpack(">2I", y[:8]) == (2049, n)
    pixels = np.frombuffer(x, np.uint8, offset=16).reshape(n, 28, 28)
    return pixels.transpose(0, 2, 1).reshape(n, 784), np.frombuffer(y, np.uint8, offset=8)


def quantize(file, w):
    scale = np.float32(abs(w).max() / 127)
    integers = np.rint(w / scale).clip(-127, 127).astype(np.int8)
    file.write(struct.pack(">f", scale))
    file.write(integers.tobytes())
    return integers.astype(np.float32) * scale


def train_glyphs():
    x, y = glyphs("train", 112800)
    def weight(i, j):
        return rng.normal(0, (2/i)**0.5, (i, j)).astype(np.float32)
    w, b = weight(784, 128), np.zeros(128, np.float32)
    v, c = weight(128, 47), np.zeros(47, np.float32)
    params = [w, b, v, c]
    momentum = [np.zeros_like(p) for p in params]
    for epoch in range(14):
        order = rng.permutation(len(y))
        lr = 0.045 if epoch < 9 else 0.012
        for start in range(0, len(y), 256):
            batch = order[start:start+256]
            a = x[batch].astype(np.float32) / 255
            h = np.maximum(0, a @ w + b)
            logits = h @ v + c
            e = np.exp(logits - logits.max(axis=1, keepdims=True))
            e /= e.sum(axis=1, keepdims=True)
            e[np.arange(len(batch)), y[batch]] -= 1
            e /= len(batch)
            d = (e @ v.T) * (h > 0)
            grads = [a.T @ d, d.sum(axis=0), h.T @ e, e.sum(axis=0)]
            for p, m, g in zip(params, momentum, grads):
                m *= .9
                m += g
                p -= lr*m
        print("Epoch", epoch+1, flush=True)
    with (OUT/"glyph.bin").open("wb") as file:
        file.write(b"SGG1")
        w = quantize(file, w)
        file.write(b.astype(">f4").tobytes())
        v = quantize(file, v)
        file.write(c.astype(">f4").tobytes())
    x, y = glyphs("test", 18800)
    pred = (np.maximum(0, x.astype(np.float32)/255 @ w + b) @ v + c).argmax(axis=1)
    return dict(training=112800, test=len(y), correct=int((pred==y).sum()),
                accuracy=float((pred==y).mean()), alphabet=ALPHABET)


def science(split):
    rows = csv.DictReader(io.StringIO(fetch(ASAP + split + ".csv").decode("utf-8-sig")))
    data = {k: [] for k in (1, 2, 5, 6, 10)}
    for row in rows:
        key = int(row["essay_set"])
        if key in data:
            data[key].append((row["essay_text"], int(float(row["Score1"]))))
    return data


def features(text):
    tokens = re.findall("[a-z0-9]+", text.lower())
    words = tokens + [a+" "+b for a,b in zip(tokens, tokens[1:])]
    x = np.zeros(4096, np.float32)
    for word in words:
        h = 0
        for char in word:
            h = (31*h + ord(char)) & 4095
        x[h] = 1
    return x / max(1, np.linalg.norm(x))


def train_marks():
    train, test = science("train"), science("validation")
    results = {}
    for key, rows in train.items():
        seen = {" ".join(t.lower().split()) for t,_ in rows}
        held = [(t,s) for t,s in test[key] if " ".join(t.lower().split()) not in seen]
        x = np.stack([features(t) for t,_ in rows])
        y = np.array([s for _,s in rows], dtype=np.float32)
        z = np.stack([features(t) for t,_ in held])
        target = np.array([s for _,s in held])
        # Regularized regression in the smaller sample space, with unpenalized intercept.
        center = x.mean(axis=0)
        x -= center
        beta = x.T @ np.linalg.solve(x@x.T + .3*np.eye(len(x),dtype=np.float32), y-y.mean())
        bias = y.mean() - center@beta
        with (OUT/f"marks-{key}.bin").open("wb") as file:
            file.write(struct.pack(">4sif", b"SGM1", int(y.max()), bias))
            beta = quantize(file, beta)
        pred = np.floor(np.clip(z@beta + bias, 0, y.max()) + .5)
        results[key] = dict(training=len(rows), validation=len(held), maximum=int(y.max()),
                            correct=int((target==pred).sum()), accuracy=float((target==pred).mean()),
                            mae=float(abs(target-pred).mean()),
                            median_baseline_mae=float(abs(target-np.median(y)).mean()))
        print(key, results[key], flush=True)
    return results


if __name__ == "__main__":
    OUT.mkdir(exist_ok=True)
    metrics = dict(asap=train_marks(), emnist=train_glyphs())
    (OUT/"metrics.json").write_text(json.dumps(metrics,indent=2)+"\n")
    print(metrics["emnist"])
