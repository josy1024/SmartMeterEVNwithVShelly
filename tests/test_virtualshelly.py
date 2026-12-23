import sys
import time
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

sys.path.insert(0, str(Path(__file__).parent.parent / "virtualshelly"))
import virtualshelly as vs  # noqa: E402


def receive(topic, payload, retain=False):
    vs.on_message(None, None, SimpleNamespace(topic=topic, payload=payload, retain=retain))


class VirtualShellyTest(unittest.TestCase):
    def setUp(self):
        vs.readings.clear()
        self.http = vs.app.test_client()

    def test_no_values_yet(self):
        for path in ("/status", "/emeter/0"):
            self.assertEqual(self.http.get(path).status_code, 503)

    def test_fresh_values(self):
        receive(vs.POWER, b"-3000")
        receive("Smartmeter/Leistungsfaktor", b"0.98")
        body = self.http.get("/status").get_json()
        self.assertEqual(body["total_power"], -3000)
        self.assertEqual([m["power"] for m in body["emeters"]], [-1000] * 3)
        self.assertEqual(body["emeters"][0]["pf"], 0.98)
        self.assertEqual(self.http.get("/emeter/3").status_code, 404)

    def test_stale_values(self):
        receive(vs.POWER, b"3000")
        later = time.monotonic() + vs.MAX_AGE_SECONDS + 1
        with mock.patch.object(vs.time, "monotonic", return_value=later):
            self.assertEqual(self.http.get("/status").status_code, 503)

    def test_retained_and_broken_values_do_not_count(self):
        receive(vs.POWER, b"3000", retain=True)
        receive(vs.POWER, b"kaputt")
        self.assertEqual(self.http.get("/status").status_code, 503)


if __name__ == "__main__":
    unittest.main()
