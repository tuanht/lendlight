#!/usr/bin/env python3
"""Measures the GPU use, the CPU use and the power of this Mac for gate 2 of the build plan.

Usage: scripts/gpu-test.py displaybridge | lendlight | lendlight-whole-frames
       scripts/gpu-test.py read FILE    shows a recorded powermetrics file again (needs FILE.phases)

For displaybridge, connect it first at 5120 x 2880. For the others, the script starts Lendlight,
which has to be built (Release), and Lendlight Display has to run on the iMac.
Asks for the password, because powermetrics needs it. Takes three and a half minutes.
Leave the Mac alone while it runs. The results are kept in build/gpu-test/.
"""
import glob, os, re, subprocess, sys, time
from datetime import datetime

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "build", "gpu-test")
APP = os.path.join(ROOT, "build/Build/Products/Release/Lendlight.app")
SKIP = 5  # Seconds at the start of each phase that don't count.


def cpu_seconds():
    """CPU time so far of the compared app and of WindowServer."""
    total = {"app": 0.0, "WindowServer": 0.0}
    for line in subprocess.run(["ps", "-axo", "time=,comm="], capture_output=True, text=True).stdout.splitlines():
        used, _, command = line.strip().partition(" ")
        name = "WindowServer" if command.endswith("/WindowServer") else \
            "app" if re.search(r"/(DisplayBridge|Lendlight)\.app/", command) else None
        if name:
            seconds = 0.0
            for part in used.split(":"):
                seconds = seconds * 60 + float(part)
            total[name] += seconds
    return total


def samples(path):
    """(time, GPU milliwatts, percent active, milliwatts of CPU, GPU and Neural Engine) of each second.

    The last one is None in recordings without the CPU. No number contains the video encoder."""
    result, when, watts, active, both = [], None, None, None, None
    def finish():
        if when and watts is not None and active is not None:
            result.append((when, watts, active, both))
    for line in open(path, errors="replace"):
        if m := re.search(r"Sampled system activity \(\w+ (\w+ +\d+ [\d:]+ \d+)", line):
            finish()
            when, watts, active, both = datetime.strptime(m[1], "%b %d %H:%M:%S %Y").timestamp(), None, None, None
        elif m := re.search(r"GPU HW active residency: +([\d.]+)%", line):
            active = float(m[1])
        elif m := re.search(r"GPU Power: +([\d.]+) mW", line):
            watts = float(m[1])
        elif m := re.search(r"Combined Power .*: +([\d.]+) mW", line):
            both = float(m[1])
    finish()
    return result


def report(path):
    marks = [line.split() for line in open(path + ".phases")]
    marks = [(name, float(at), float(app), float(server)) for name, at, app, server in marks]
    found = samples(path)
    print(f"{'phase':8}{'GPU power':>12}{'GPU active':>12}{'CPU+GPU':>12}{'app CPU':>10}{'WindowServer':>14}{'seconds':>9}")
    for (name, start, app, server), (_, end, app2, server2) in zip(marks, marks[1:]):
        inside = [s for s in found if start + SKIP < s[0] <= end]
        if not inside:
            print(f"{name:8}  no samples")
            continue
        n, length = len(inside), end - start
        both = [s[3] for s in inside if s[3] is not None]
        both = f"{sum(both) / len(both):9.0f} mW" if both else f"{'-':>12}"
        print(f"{name:8}{sum(s[1] for s in inside) / n:9.0f} mW{sum(s[2] for s in inside) / n:11.1f}%{both}"
              f"{100 * (app2 - app) / length:9.1f}%{100 * (server2 - server) / length:13.1f}%{n:9}")


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "read":
        return report(sys.argv[2])
    if len(sys.argv) != 2 or sys.argv[1] not in ("displaybridge", "lendlight", "lendlight-whole-frames"):
        sys.exit(__doc__)
    label = sys.argv[1]
    if "AC Power" not in subprocess.run(["pmset", "-g", "batt"], capture_output=True, text=True).stdout:
        sys.exit("Connect the charger first.")
    running = {name: subprocess.run(["pgrep", "-f", f"/{name}.app/Contents/MacOS"], capture_output=True).returncode == 0
               for name in ("DisplayBridge", "Lendlight")}
    if running["Lendlight"] or running["DisplayBridge"] != (label == "displaybridge"):
        sys.exit("Only the app that is measured may run. Quit Lendlight" +
                 (" and start DisplayBridge." if label == "displaybridge" else " and DisplayBridge."))
    videos = sorted(glob.glob(os.path.expanduser(
        "~/Library/Application Support/com.apple.wallpaper/aerials/videos/*.mov")))
    if not videos:
        sys.exit("Found no aerial video of macOS to play.")

    os.makedirs(OUT, exist_ok=True)
    content = os.path.join(OUT, "gpu-test")
    subprocess.run(["swiftc", "-O", os.path.join(ROOT, "scripts/gpu-test.swift"), "-o", content], check=True)
    subprocess.run(["sudo", "-v"], check=True)
    path = os.path.join(OUT, f"{label}-{datetime.now():%H%M%S}.txt")
    if label != "displaybridge":
        arguments = ["--seconds", "205"] + (["--whole-frames"] if label.endswith("whole-frames") else [])
        subprocess.run(["open", "-n", "--stdout", path + ".log", APP, "--args"] + arguments, check=True)
        time.sleep(10)  # Until the picture shows and has settled.
    # Without a prompt: the password was just given.
    with open(path, "w") as output:
        meter = subprocess.Popen(["sudo", "-n", "powermetrics", "--samplers", "cpu_power,gpu_power", "-i", "1000", "-n", "185"],
                                 stdout=output, env={**os.environ, "LC_ALL": "C"})
        show = subprocess.Popen([content, videos[0]], stdout=subprocess.PIPE, text=True)
        with open(path + ".phases", "w") as phases:
            for line in show.stdout:
                print(line, end="", flush=True)
                if line.startswith("phase "):
                    _, name, at = line.split()
                    used = cpu_seconds()
                    phases.write(f"{name} {at} {used['app']} {used['WindowServer']}\n")
        failed = show.wait() != 0
        if not failed:
            meter.wait()
            # So that the next run can start right after this one.
            while label != "displaybridge" and subprocess.run(
                    ["pgrep", "-f", "/Lendlight.app/Contents/MacOS"], capture_output=True).returncode == 0:
                time.sleep(0.5)
    if failed:
        sys.exit("Stopped: the content could not be shown. powermetrics ends by itself within three minutes.")
    print(f"\n{label}")
    report(path)
    print(f"\nKept in {path}")


main()
