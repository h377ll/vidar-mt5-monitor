"""Synthetic file protocol tests. No terminal and no broker connection."""
import io
import runpy
import sys
import tempfile
import time
import unittest
from contextlib import redirect_stdout, redirect_stderr
from pathlib import Path
from unittest.mock import patch

cli = runpy.run_path(str(Path(__file__).resolve().parents[1] / "tools" / "vrm_demo.py"))
prefix = "VRM_Demo102_123_TEST_"


class MailboxTest(unittest.TestCase):
    def setUp(self):
        root = tempfile.TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.files = Path(root.name).resolve() / "MQL5" / "Files"
        self.files.mkdir(parents=True)
        self.state = self.files / (prefix + "state.txt")
        self.request = self.files / (prefix + "request.txt")
        self.writes = []
        self.ready()

    def ready(self, allowed=1, age=0):
        self.state.write_text(
            f"VRM1|1-2-3|{int(time.time())-age}|123|TEST|READY|1|1|1|1|1|{allowed}",
            encoding="ascii")

    def emulate(self, delay):
        fields = self.request.read_text(encoding="ascii").split("|")
        self.assertEqual(fields[:2], ["VRM1", "1-2-3"])
        self.assertEqual(fields[3:5], ["123", "TEST"])
        self.assertRegex(fields[2], "^[a-f0-9]{24}$")
        self.writes.append(fields)
        self.request.rename(self.files / (prefix + fields[2] + ".used"))
        results = {
            "PING": "PONG|1|1|1|1|1|1",
            "BE_REVIEW": "BE_PREVIEW|123|TEST|BID_GE|105|101.00|95.00|112.00|fake",
            "BE_PROPOSE": "AWAITING_OPERATOR|95.00|112.00|101.00|112.00",
            "REVIEW": "PREVIEW|95.00|112.00|96.00|112.00",
            "PROPOSE": "AWAITING_OPERATOR|95.00|112.00|96.00|112.00"
        }
        code, rest = results[fields[5]].split("|", 1)
        result = self.files / (prefix + fields[2] + ".reply")
        result.write_text(f"VRM1|{fields[2]}|{code}|1234567890|{rest}", encoding="ascii")

    def command(self, *args):
        buf = io.StringIO()
        with (patch.object(sys, "argv", ["vrm_demo.py", "--files", str(self.files), *args]),
              patch.object(time, "sleep", self.emulate), redirect_stdout(buf), redirect_stderr(buf)):
            cli["main"]()
        return buf.getvalue()

    def test_ping(self):
        self.assertIn("PONG", self.command("ping"))
        self.assertEqual(self.writes[0][5:], ["PING","P","-","-","-","-","NOW","-"])

    def test_read_only_default(self):
        self.ready(allowed=0)
        self.assertIn("TP unchanged", self.command("be", "TEST", "105"))
        self.assertEqual([x[5] for x in self.writes], ["BE_REVIEW"])
        with self.assertRaises(SystemExit):
            self.command("levels", "P", "123", "TEST", "--sl", "96", "--propose")
        self.assertEqual(len(self.writes), 1)

    def test_propose_never_authorizes(self):
        self.assertIn("AWAITING_OPERATOR", self.command("be", "TEST", "105", "--propose"))
        preview, request = self.writes
        self.assertEqual(preview[5:], ["BE_REVIEW", "P", "-", "TEST", "-", "-", "AUTO", "105"])
        self.assertNotEqual(preview[2], request[2])
        self.assertEqual(request[5:], ["BE_PROPOSE", "P", "123", "TEST", "101.00", "-",
                                      "BID_GE", "105", preview[2]])

    def test_preserve_tp(self):
        self.command("levels", "O", "123", "TEST", "--sl", "96")
        self.assertEqual(self.writes[0][5:], ["REVIEW", "O", "123", "TEST", "96", "-", "NOW", "-"])
        self.command("levels", "P", "123", "TEST", "--sl", "96", "--when", "BID_GE",
                     "--threshold", "105", "--propose")
        self.assertEqual(self.writes[1][5:], ["PROPOSE", "P", "123", "TEST", "96", "-", "BID_GE", "105"])

    def test_bad_levels_and_injection(self):
        for args in [("be", "TEST|x", "105"), ("be", "TEST", "NaN"),
                     ("levels", "P", "123", "TEST", "--tp", "0"),
                     ("levels", "P", "123", "TEST", "--sl", "1e2"),
                     ("levels", "P", "123", "TEST", "--sl", "96", "--when", "BID_GE"),
                     ("levels", "P", "123", "TEST")]:
            with self.assertRaises(SystemExit):
                self.command(*args)
        self.assertFalse(self.writes)
        self.assertFalse(self.request.exists())

    def test_occupied(self):
        self.request.write_text("pending", encoding="ascii")
        with self.assertRaises(SystemExit):
            self.command("ping")
        self.assertEqual(self.request.read_text(), "pending")

    def test_stale_and_ambiguous(self):
        self.ready(age=60)
        with self.assertRaises(SystemExit):
            self.command("ping")
        self.ready()
        other = self.files / "VRM_Demo102_124_TEST_state.txt"
        other.write_text(self.state.read_text().replace("|123|", "|124|"), encoding="ascii")
        with self.assertRaises(SystemExit):
            self.command("ping")
        self.assertFalse(self.writes)

    def test_identity_change(self):
        identity = cli["session"](self.files)
        self.state.write_text(self.state.read_text().replace("1-2-3", "4-5-6"))
        with self.assertRaises(ValueError):
            cli["exchange"](self.files, identity, ["PING", "P", "-", "-", "-", "-", "NOW", "-"])
        self.assertFalse(self.request.exists())


if __name__ == "__main__":
    unittest.main()
