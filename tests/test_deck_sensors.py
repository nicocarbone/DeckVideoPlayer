"""Tests for tools/deck-sensors.py (report parsing and the summary; no device)."""
import importlib.util
import math
import os
import struct
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("deck_sensors", os.path.join(HERE, "..", "tools", "deck-sensors.py"))
ds = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ds)


def report(seq, accel=(0, 0, 0), gyro=(0, 0, 0), quat=(0, 0, 0, 0), kind=ds.DECK_STATE):
    """A 64-byte Deck state report as the controller sends it."""
    head = struct.pack("<BBBBIQ4h", 1, 0, kind, 56, seq, 0xFFFF, 1, 2, 3, 4)
    body = struct.pack("<3h3h4h", *(tuple(accel) + tuple(gyro) + tuple(quat)))
    return (head + body).ljust(64, b"\x00")


def run(n, rate=250.0, seq0=0, accel=(0, 0, 16384), gyro=lambda k: (0, 0, 0), skip=()):
    """n samples at `rate` per second; sequence numbers in `skip` are left out."""
    out = []
    for k in range(n):
        seq = (seq0 + k) & 0xFFFFFFFF
        if seq in skip:
            continue
        rep = ds.parse_report(report(seq, accel, gyro(k)))
        out.append((k / rate, rep))
    return out


class ParseReport(unittest.TestCase):
    def test_fields(self):
        r = ds.parse_report(report(7, (100, -200, 16384), (16, -32, 2000), (32767, 0, -1, 1)))
        self.assertEqual(r["seq"], 7)
        self.assertEqual(r["accel"], (100, -200, 16384))
        self.assertEqual(r["gyro"], (16, -32, 2000))
        self.assertEqual(r["quat"], (32767, 0, -1, 1))

    def test_offsets_match_hid_steam(self):
        # hid-steam.c: accelerometer at bytes 24-29, gyroscope at 30-35.
        data = report(1, (11, 12, 13), (21, 22, 23))
        self.assertEqual(struct.unpack_from("<3h", data, 24), (11, 12, 13))
        self.assertEqual(struct.unpack_from("<3h", data, 30), (21, 22, 23))

    def test_other_reports_and_short_data(self):
        self.assertIsNone(ds.parse_report(report(1, kind=0x04)))  # status report
        self.assertIsNone(ds.parse_report(b"\x01\x00\x09"))
        self.assertIsNone(ds.parse_report(b""))
        self.assertIsNone(ds.parse_report(b"\x02" + report(1)[1:]))

    def test_report_id_in_front(self):
        self.assertEqual(ds.parse_report(b"\x00" + report(5))["seq"], 5)


class Summarize(unittest.TestCase):
    def test_rate_gaps_and_still_phase(self):
        s = ds.summarize(run(2500), still_seconds=5)  # 10 s at 250 per second
        self.assertEqual(s["n"], 2500)
        self.assertAlmostEqual(s["rate"], 250.0, places=6)
        self.assertEqual((s["missed"], s["repeats"]), (0, 0))
        self.assertAlmostEqual(s["gap_median_ms"], 4.0, places=6)
        self.assertAlmostEqual(s["still_g"], 1.0, places=6)
        self.assertEqual(s["gravity_axis"], "+z")
        self.assertEqual(s["zero_fraction"], 0.0)
        self.assertNotIn("quat_norm", s)

    def test_missed_repeated_and_wrapping_sequence(self):
        samples = run(10, seq0=0xFFFFFFFC, skip={0xFFFFFFFE, 3})
        samples.insert(2, samples[1])  # one report read twice
        s = ds.summarize(samples, 5)
        self.assertEqual(s["missed"], 2)
        self.assertEqual(s["repeats"], 1)

    def test_gyro_units_and_noise(self):
        # 100 deg/s on y is 1638.4 raw; noise of +-1 raw while still.
        s = ds.summarize(run(250 * 8, gyro=lambda k: (0, 1638 if k >= 250 * 5 else (1 if k % 2 else -1), 0)), 5)
        self.assertAlmostEqual(s["gyro_max"], 1638 / ds.GYRO_PER_DPS, places=6)
        self.assertAlmostEqual(s["still_gyro"][1][0], 0.0, places=2)
        self.assertGreater(s["still_gyro"][1][1], 0.0)

    def test_quaternion(self):
        q = (23170, 23170, 0, 0)  # a 90 degree turn about x, length 1
        samples = [(k / 250.0, ds.parse_report(report(k, (0, 0, 16384), (0, 0, 0), q))) for k in range(500)]
        s = ds.summarize(samples, 1)
        self.assertAlmostEqual(s["quat_norm"], math.sqrt(2) * 23170 / 32767, places=6)
        self.assertEqual(s["quat_fraction"], 1.0)

    def test_empty(self):
        self.assertEqual(ds.summarize([], 5), {"n": 0})


class Verdict(unittest.TestCase):
    def test_live(self):
        status, lines = ds.verdict(ds.summarize(run(2500, gyro=lambda k: (0, 0, 800 if k > 1500 else 0)), 5))
        self.assertEqual(status, 0)
        self.assertEqual(len(lines), 1)

    def test_motion_zero(self):
        status, _ = ds.verdict(ds.summarize(run(500, accel=(0, 0, 0)), 5))
        self.assertEqual(status, 2)

    def test_no_reports(self):
        self.assertEqual(ds.verdict({"n": 0})[0], 1)

    def test_wrong_scale_and_still_gyro_noted(self):
        status, lines = ds.verdict(ds.summarize(run(2500, accel=(0, 0, 8192)), 5))
        self.assertEqual(status, 0)
        self.assertTrue(any("0.50 g" in l for l in lines))
        self.assertTrue(any("never passed 5 deg/s" in l for l in lines))


if __name__ == "__main__":
    unittest.main()
