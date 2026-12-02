#!/usr/bin/env python3
"""Steam Deck motion sensor probe (docs/ROADMAP.md: motion sensors in a
moving vehicle). A throwaway test run on a Deck, not part of the app.

Reads the Deck controller's raw HID reports (hidraw) next to Steam and logs
its accelerometer and gyroscope. It only reads: it never writes to the
controller or changes any setting. What it answers:
  - can a program read the controller's reports while Steam has it?
    (from inside the app's Flatpak too, and in game mode)
  - are the motion values live, or does Steam keep the sensors off?
  - at what rate, and how evenly, do the reports arrive?

Keep the Deck still, screen up on a table, for the first 5 seconds; then
pick it up and tilt and turn it until the end. Standard library only.

  python3 deck-sensors.py
  python3 deck-sensors.py --seconds 30 --log ~/Downloads/sensors.txt --csv ~/Downloads/sensors.csv
  (as a non-Steam game in game mode, add --wait 5 to have time to put it down)

Exit status: 0 motion values live, 2 reports read but the motion values
stayed zero, 1 no controller reports could be read.
"""
import argparse
import glob
import math
import os
import select
import struct
import sys
import time

VALVE = 0x28DE
DECK = 0x1205
DECK_STATE = 0x09                  # report type of the Deck's controller state
ACCEL_PER_G = 16384.0              # +-2 g in 16 bits (SDL's Deck driver, hid-steam)
GYRO_PER_DPS = 32768.0 / 2000.0    # +-2000 deg/s in 16 bits
QUAT_ONE = 32767.0

# 64-byte reports, little-endian (hid-steam.c, SDL's controller_structs.h):
# 0-1 version (01 00), 2 type, 3 length, 4-7 sequence number, 8-15 buttons,
# 16-23 trackpads, 24-29 accelerometer x y z, 30-35 gyroscope x y z,
# 36-43 orientation quaternion w x y z (the rest: triggers, sticks).
STATE = struct.Struct("<BBBBIQ4h3h3h4h")


def parse_report(data):
    """A Deck state report -> {seq, accel, gyro, quat} (raw values), else None."""
    for skip in (0, 1):  # 1: a report-ID byte in front, should one ever be there
        d = data[skip:]
        if len(d) >= STATE.size and d[0] == 1 and d[1] == 0 and d[2] == DECK_STATE:
            v = STATE.unpack_from(d)
            return {"seq": v[4], "accel": v[10:13], "gyro": v[13:16], "quat": v[16:20]}
    return None


def _mean(xs):
    return sum(xs) / len(xs) if xs else 0.0


def _std(xs):
    if len(xs) < 2:
        return 0.0
    m = _mean(xs)
    return math.sqrt(sum((x - m) ** 2 for x in xs) / (len(xs) - 1))


def _pct(sorted_xs, p):
    if not sorted_xs:
        return 0.0
    return sorted_xs[min(len(sorted_xs) - 1, int(round(p * (len(sorted_xs) - 1))))]


def summarize(samples, still_seconds):
    """samples: [(t, report)] in arrival order -> a dict of figures."""
    s = {"n": len(samples)}
    if not samples:
        return s
    t0 = samples[0][0]
    s["duration"] = samples[-1][0] - t0
    s["rate"] = (len(samples) - 1) / s["duration"] if s["duration"] > 0 else 0.0
    missed = repeats = 0
    for (_, a), (_, b) in zip(samples, samples[1:]):
        step = (b["seq"] - a["seq"]) & 0xFFFFFFFF
        if step == 0:
            repeats += 1
        elif step < 0x80000000:
            missed += step - 1
    s["missed"], s["repeats"] = missed, repeats
    gaps = sorted((b[0] - a[0]) * 1000.0 for a, b in zip(samples, samples[1:]))
    s["gap_median_ms"], s["gap_p99_ms"] = _pct(gaps, 0.5), _pct(gaps, 0.99)
    s["gap_max_ms"] = gaps[-1] if gaps else 0.0
    zero = sum(1 for _, r in samples if not any(r["accel"]) and not any(r["gyro"]))
    s["zero_fraction"] = zero / len(samples)
    acc = [[r["accel"][i] / ACCEL_PER_G for _, r in samples] for i in range(3)]
    gyr = [[r["gyro"][i] / GYRO_PER_DPS for _, r in samples] for i in range(3)]
    s["accel"] = [(_mean(a), _std(a), min(a), max(a)) for a in acc]
    s["gyro"] = [(_mean(g), _std(g), min(g), max(g)) for g in gyr]
    s["gyro_max"] = max(math.sqrt(sum(gyr[i][k] ** 2 for i in range(3))) for k in range(len(samples)))
    # Still phase: from 0.5 s (time to let go of the Deck) to still_seconds.
    still = [k for k, (t, _) in enumerate(samples) if 0.5 <= t - t0 < still_seconds]
    if len(still) >= 10:
        mag = [math.sqrt(sum(acc[i][k] ** 2 for i in range(3))) for k in still]
        s["still_g"], s["still_g_std"] = _mean(mag), _std(mag)
        s["still_gyro"] = [(_mean([gyr[i][k] for k in still]), _std([gyr[i][k] for k in still])) for i in range(3)]
        means = [_mean([acc[i][k] for k in still]) for i in range(3)]
        axis = max(range(3), key=lambda i: abs(means[i]))
        s["gravity_axis"] = ("+" if means[axis] > 0 else "-") + "xyz"[axis]
    quats = [r["quat"] for _, r in samples if any(r["quat"])]
    if quats:
        s["quat_norm"] = _mean([math.sqrt(sum(c * c for c in q)) / QUAT_ONE for q in quats])
        s["quat_fraction"] = len(quats) / len(samples)
    return s


def verdict(s):
    """-> (exit status, sentences) from summarize()'s figures."""
    if not s.get("n"):
        return 1, ["No controller state reports arrived."]
    if s["zero_fraction"] > 0.99:
        return 2, ["The controller's reports can be read, but the motion values stayed zero:",
                   "the sensors are off in this mode (Steam may only turn them on for a",
                   "controller layout that uses the gyro)."]
    lines = ["Motion values are live: %.0f reports/s." % s["rate"]]
    if "still_g" in s and not 0.9 <= s["still_g"] <= 1.1:
        lines.append("While still, the accelerometer read %.2f g, not 1 g: either the Deck was moving"
                     " or the scale is not %d per g." % (s["still_g"], ACCEL_PER_G))
    if s["gyro_max"] < 5:
        lines.append("The gyroscope never passed 5 deg/s: if the Deck was turned, it isn't live.")
    return 0, lines


def valve_nodes():
    """-> [(/dev/hidrawN, product id, name)] for Valve's HID devices."""
    found = []
    for path in sorted(glob.glob("/sys/class/hidraw/hidraw*")):
        info = {}
        try:
            with open(os.path.join(path, "device", "uevent")) as f:
                for line in f:
                    key, _, value = line.strip().partition("=")
                    info[key] = value
        except OSError:
            continue
        ids = info.get("HID_ID", "").split(":")
        try:
            vendor, product = int(ids[1], 16), int(ids[2], 16)
        except (IndexError, ValueError):
            continue
        if vendor == VALVE:
            found.append(("/dev/" + os.path.basename(path), product, info.get("HID_NAME", "?")))
    return found


def context():
    """Lines describing where the probe runs (no personal data)."""
    lines = ["kernel " + os.uname().release]
    for path in ("/run/host/os-release", "/etc/os-release"):
        try:
            with open(path) as f:
                rel = dict(l.strip().partition("=")[::2] for l in f if "=" in l)
            lines.append("system " + rel.get("PRETTY_NAME", "?").strip('"') + " " + rel.get("VERSION_ID", "").strip('"'))
            break
        except OSError:
            pass
    flatpak = os.path.exists("/.flatpak-info")
    lines.append("inside a Flatpak: " + ("yes" if flatpak else "no"))
    if flatpak:
        lines.append("Steam running: can't tell from inside the Flatpak")
    else:
        steam = False
        for comm in glob.glob("/proc/[0-9]*/comm"):
            try:
                with open(comm) as f:
                    if f.read().strip() == "steam":
                        steam = True
                        break
            except OSError:
                pass
        lines.append("Steam running: " + ("yes" if steam else "no"))
    lines.append("started by Steam: " + ("yes" if os.environ.get("SteamGameId") else "no")
                 + ", gamescope: " + ("yes" if os.environ.get("GAMESCOPE_WAYLAND_DISPLAY") else "no")
                 + ", desktop: " + (os.environ.get("XDG_CURRENT_DESKTOP") or "none"))
    try:
        with open("/proc/bus/input/devices") as f:
            motion = [l.split("=", 1)[1].strip().strip('"') for l in f
                      if l.startswith("N: Name=") and "motion" in l.lower()]
        lines.append("kernel motion-sensor devices: " + (", ".join(motion) if motion else "none"))
    except OSError:
        pass
    return lines


class Out:
    """Prints to the terminal and, with --log, to a file."""

    def __init__(self, log_path):
        self.log = open(log_path, "w") if log_path else None

    def __call__(self, text=""):
        for stream in (sys.stdout, self.log):
            if stream:
                try:
                    stream.write(text + "\n")
                    stream.flush()
                except (OSError, ValueError):
                    pass

    def close(self):
        if self.log:
            self.log.close()
            self.log = None


def open_controller(out, device):
    """-> (fd, path, first reports) of the node sending Deck state reports, or (None, ...)."""
    if device:
        candidates = [(device, DECK, "given with --device")]
    else:
        candidates = valve_nodes()
        out("Valve HID devices: " + (", ".join("%s %04x %s" % c for c in candidates) if candidates else "none"))
        candidates.sort(key=lambda c: c[1] != DECK)
    for path, _, _ in candidates:
        try:
            fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
        except OSError as e:
            out("  %s: can't open (%s)" % (path, e.strerror))
            continue
        first = []
        end = time.monotonic() + 1.5
        while time.monotonic() < end and not first:
            if select.select([fd], [], [], 0.25)[0]:
                try:
                    data = os.read(fd, 4096)
                except BlockingIOError:
                    continue
                if not data:
                    break
                for k in range(0, max(len(data), 1), 64):
                    rep = parse_report(data[k:k + 64])
                    if rep:
                        first.append((time.monotonic(), rep))
        if first:
            out("  %s: Deck controller state reports" % path)
            return fd, path, first
        out("  %s: no Deck state reports within 1.5 s" % path)
        os.close(fd)
    return None, None, []


def main(argv=None):
    ap = argparse.ArgumentParser(description="Log the Steam Deck's motion sensors (read-only).")
    ap.add_argument("--seconds", type=float, default=20.0, help="how long to record (default 20)")
    ap.add_argument("--still", type=float, default=5.0, help="first seconds with the Deck still (default 5)")
    ap.add_argument("--wait", type=float, default=0.0, help="wait this long before starting (to put the Deck down)")
    ap.add_argument("--log", help="also write this output to a file")
    ap.add_argument("--csv", help="write every report's raw values to a CSV file")
    ap.add_argument("--device", help="read this file instead of finding the controller (for testing)")
    args = ap.parse_args(argv)
    out = Out(args.log)
    try:
        return record(args, out)
    finally:
        out.close()


def record(args, out):
    """Finds the controller, records and prints the summary. -> exit status."""
    if args.wait > 0:
        time.sleep(args.wait)
    out("Deck motion sensor probe (read-only)")
    for line in context():
        out("  " + line)
    fd, path, samples = open_controller(out, args.device)
    if fd is None:
        out("RESULT: no Deck controller reports could be read.")
        return 1
    out("Recording %g s: keep the Deck still, screen up, for the first %g s; then tilt and turn it."
        % (args.seconds, args.still))
    out("    t      seq   accel x     y     z  (g)  |a|    gyro x      y      z  (deg/s)")
    t0 = samples[0][0]
    next_line = 0.0
    end = t0 + args.seconds
    try:
        while time.monotonic() < end:
            if not select.select([fd], [], [], min(0.5, max(0.0, end - time.monotonic())))[0]:
                continue
            try:
                data = os.read(fd, 4096)
            except BlockingIOError:
                continue
            if not data:
                break
            now = time.monotonic()
            for k in range(0, len(data), 64):
                rep = parse_report(data[k:k + 64])
                if rep:
                    samples.append((now, rep))
            if samples and now - t0 >= next_line:
                # (From now: after a stall, one line, not a burst to catch up.)
                next_line = now - t0 + 0.2
                r = samples[-1][1]
                a = [v / ACCEL_PER_G for v in r["accel"]]
                g = [v / GYRO_PER_DPS for v in r["gyro"]]
                out("%6.2f %8d  %6.3f %6.3f %6.3f  %5.3f  %7.1f %7.1f %7.1f"
                    % (now - t0, r["seq"], a[0], a[1], a[2], math.sqrt(sum(x * x for x in a)), g[0], g[1], g[2]))
    except KeyboardInterrupt:
        out("(stopped)")
    os.close(fd)
    s = summarize(samples, args.still)
    out("")
    out("Summary (%s)" % path)
    out("  reports: %d in %.1f s, %.1f per second; missed (by sequence number) %d, repeated %d"
        % (s["n"], s["duration"], s["rate"], s["missed"], s["repeats"]))
    out("  time between reports: median %.2f ms, 99%% under %.2f ms, longest %.1f ms"
        % (s["gap_median_ms"], s["gap_p99_ms"], s["gap_max_ms"]))
    out("  reports with all motion values zero: %.0f%%" % (100 * s["zero_fraction"]))
    for name, key, unit in (("accelerometer", "accel", "g"), ("gyroscope", "gyro", "deg/s")):
        for axis, (m, sd, lo, hi) in zip("xyz", s[key]):
            out("  %s %s: mean %8.3f  std %7.3f  min %8.3f  max %8.3f %s" % (name, axis, m, sd, lo, hi, unit))
    if "still_g" in s:
        out("  still (0.5-%g s): |a| %.3f g (std %.4f), gravity along %s" % (args.still, s["still_g"], s["still_g_std"], s["gravity_axis"]))
        out("  still gyroscope (bias, noise): " + ", ".join(
            "%s %.2f/%.2f" % (axis, m, sd) for axis, (m, sd) in zip("xyz", s["still_gyro"])) + " deg/s")
    out("  fastest turn: %.0f deg/s" % s["gyro_max"])
    if "quat_norm" in s:
        out("  orientation quaternion in %.0f%% of reports, mean length %.3f" % (100 * s["quat_fraction"], s["quat_norm"]))
    else:
        out("  orientation quaternion: always zero")
    status, lines = verdict(s)
    out("RESULT: " + " ".join(lines))
    if args.csv:
        with open(args.csv, "w") as f:
            f.write("# raw values: accel %d per g, gyro %.3f per deg/s, quaternion %d = 1; t in s\n"
                    % (ACCEL_PER_G, GYRO_PER_DPS, QUAT_ONE))
            f.write("t,seq,ax,ay,az,gx,gy,gz,qw,qx,qy,qz\n")
            for t, r in samples:
                f.write("%.6f,%d,%s\n" % (t - t0, r["seq"], ",".join(str(v) for v in r["accel"] + r["gyro"] + r["quat"])))
        out("CSV: " + args.csv)
    return status


if __name__ == "__main__":
    sys.exit(main())
