"""Compile and exercise the Android MethodChannel bridge (MainActivity.kt)
on a desktop JVM - no Android SDK needed.

Compiles MainActivity.kt with the real Kotlin compiler against the real OpenCV
Java classes plus minimal stand-ins for the Android/Flutter classes it uses
(mobile/omr_jvm_test/bridge/stubs), then invokes status, identifyPaper,
readPaper, and closePaper exactly as Flutter does.

    python scripts/check_android_bridge.py
Needs: javac, the OpenCV jar (SMARTGRADE_OPENCV_JAR), and the Kotlin compiler
jars in KOTLIN_JARS_DIR (default /opt/kt).
"""
import glob
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, "mobile", "android", "app", "src", "main")
BRIDGE = os.path.join(ROOT, "mobile", "omr_jvm_test", "bridge")


def _jar():
    env = os.environ.get("SMARTGRADE_OPENCV_JAR", "").strip()
    if env and os.path.isfile(env):
        return env
    return None


def main():
    cv = _jar()
    kt_dir = os.environ.get("KOTLIN_JARS_DIR", "/opt/kt")
    kjars = glob.glob(os.path.join(kt_dir, "*.jar"))
    stdlib = next((j for j in kjars if os.path.basename(j).startswith("kotlin-stdlib-")), None)
    if not cv or not stdlib:
        sys.exit("OpenCV jar or Kotlin compiler jars not found")
    with tempfile.TemporaryDirectory() as out:
        java = glob.glob(os.path.join(BRIDGE, "stubs", "**", "*.java"), recursive=True) + \
            glob.glob(os.path.join(APP, "java", "com", "smartgrade", "smartgrade", "omr", "*.java"))
        subprocess.run(["javac", "-cp", cv, "-d", out] + java, check=True)
        subprocess.run(["java", "-cp", os.pathsep.join(kjars), "org.jetbrains.kotlin.cli.jvm.K2JVMCompiler",
                        "-no-stdlib", "-cp", os.pathsep.join([cv, out, stdlib]), "-d", out,
                        os.path.join(APP, "kotlin", "com", "smartgrade", "smartgrade", "MainActivity.kt")], check=True)
        subprocess.run(["javac", "-cp", out, "-d", out, os.path.join(BRIDGE, "BridgeCheck.java")], check=True)
        p = subprocess.run(["java", "-cp", os.pathsep.join([cv, out, stdlib]), "BridgeCheck"],
                           capture_output=True, text=True, check=True)
        print(p.stdout)
        ok = ("ctor=ok" in p.stdout
              and "opencv=true" in p.stdout
              and "paper_reader_v2" in p.stdout
              and "identify no path -> ERROR BAD_ARGS" in p.stdout
              and "identify bad image -> ERROR PAPER" in p.stdout
              and "read no args -> ERROR BAD_ARGS" in p.stdout
              and "closePaper -> null" in p.stdout
              and "NOT_IMPLEMENTED" in p.stdout)
        print("BRIDGE CHECK:", "PASSED" if ok else "FAILED")
        sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
