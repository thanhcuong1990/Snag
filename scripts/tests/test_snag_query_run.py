"""Tests `snag-query run` as a script would use it, against a stand-in for Snag's query socket."""

import json
import os
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "snag-query")
APP = "com.example.app"
NO_REQUESTS = {"ok": False, "error": {"code": "not_found", "message": "The query has no requests."}}


def device(name, requests=1):
    return {"id": f"id-{name}", "name": name, "requests": requests, "logs": 0,
            "apps": [{"bundleId": APP, "name": "Example", "requests": requests}]}


def checked(passed, requests=3, message="None failed"):
    step = {"kind": "expected", "status": "passed" if passed else "failed", "message": message, "omitted": 0,
            "lines": [] if passed else [{"message": "No event named “Add to Cart”"}]}
    return {"ok": True, "result": {
        "source": {"app": "Example", "bundleId": APP, "device": "Phone", "deviceId": "id-Phone", "requests": requests,
                   "from": "2026-01-01T00:00:00.000Z", "to": "2026-01-01T00:00:01.000Z"},
        "passed": passed, "steps": [{"title": "Expected", "step": step}]}}


class Snag:
    """Answers `devices`, then each flow check with the next reply. The last one repeats."""

    def __init__(self, folder, replies, devices=(device("Phone"),)):
        self.path = os.path.join(folder, "s")
        self.replies, self.devices, self.checks = list(replies), list(devices), []
        self.server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.server.bind(self.path)
        self.server.listen()
        threading.Thread(target=self.serve, daemon=True).start()

    def serve(self):
        while True:
            try:
                client, _ = self.server.accept()
            except OSError:
                return
            with client:
                query = json.loads(client.makefile().readline())
                if query["command"] == "devices":
                    reply = {"ok": True, "result": self.devices}
                else:
                    self.checks.append(query)
                    reply = self.replies.pop(0) if len(self.replies) > 1 else self.replies[0]
                client.sendall(json.dumps(reply).encode())


class RunTests(unittest.TestCase):

    def setUp(self):
        # A socket path can hold about 100 characters, and the default folder on a Mac is long.
        folder = tempfile.TemporaryDirectory(dir="/tmp")
        self.addCleanup(folder.cleanup)
        self.folder = folder.name
        self.started = os.path.join(self.folder, "started")
        self.report = os.path.join(self.folder, "report.md")

    def snag(self, *replies, **options):
        snag = Snag(self.folder, replies, **options)
        self.addCleanup(snag.server.close)
        return snag

    def arguments(self, code, *flags, settle=1, rest=()):
        code = f"open({self.started!r}, 'w').close()\n{code}"
        return [sys.executable, "-I", SCRIPT, "run", "--bundle", APP, "--settle", str(settle), *flags,
                "--", sys.executable, "-I", "-c", code, *rest]

    def environment(self):
        return {**os.environ, "SNAG_QUERY_SOCKET": os.path.join(self.folder, "s")}

    def run_script(self, code="", *flags, **options):
        return subprocess.run(self.arguments(code, *flags, **options), env=self.environment(),
                              capture_output=True, text=True, timeout=30)

    def test_a_failed_check_fails_a_command_that_passed(self):
        self.snag(checked(False))
        done = self.run_script()
        self.assertEqual(done.returncode, 4, done.stderr)
        self.assertIn("No event named “Add to Cart”", done.stdout)

    def test_a_failed_command_keeps_its_exit_code_and_is_still_checked(self):
        self.snag(checked(True))
        done = self.run_script("raise SystemExit(7)", "--report", self.report)
        self.assertEqual(done.returncode, 7)
        self.assertIn("passed", done.stdout)
        with open(self.report, encoding="utf-8") as file:
            self.assertRegex(file.readline(), "^## Flow check: passed, but `.+` failed$")

    def test_an_event_sent_after_the_command_still_counts(self):
        snag = self.snag(NO_REQUESTS, checked(False), checked(True))
        started = time.monotonic()
        done = self.run_script(settle=20)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertLess(time.monotonic() - started, 15, "It waited although the check had passed.")
        self.assertEqual(len({check["since"] for check in snag.checks}), 1)

    def test_an_app_that_sent_nothing_does_not_pass(self):
        self.snag(NO_REQUESTS)
        done = self.run_script("", "--report", self.report)
        self.assertEqual(done.returncode, 1)
        with open(self.report, encoding="utf-8") as file:
            self.assertIn("not checked", file.read())

    def test_the_command_does_not_start_without_snag(self):
        done = self.run_script()
        self.assertEqual(done.returncode, 3)
        self.assertFalse(os.path.exists(self.started))

    def test_the_command_does_not_start_when_the_device_is_unclear(self):
        self.snag(checked(True), devices=[device("Phone"), device("Tablet"), device("Unused", requests=0)])
        done = self.run_script()
        self.assertEqual(done.returncode, 1)
        self.assertIn("Phone [id-Phone]; Tablet [id-Tablet]", done.stderr)
        self.assertNotIn("Unused", done.stderr)
        self.assertFalse(os.path.exists(self.started))

    def test_the_report_cannot_replace_the_baseline(self):
        self.snag(checked(True))
        with open(self.report, "w", encoding="utf-8") as file:
            file.write("{}")
        done = self.run_script("", "--baseline", self.report, "--report", self.report)
        self.assertEqual(done.returncode, 1)
        with open(self.report, encoding="utf-8") as file:
            self.assertEqual(file.read(), "{}")

    def test_snag_quitting_during_the_command_is_not_a_pass(self):
        self.snag(checked(True))
        done = self.run_script(f"import os; os.remove({os.path.join(self.folder, 's')!r})", "--report", self.report)
        self.assertEqual(done.returncode, 3)
        with open(self.report, encoding="utf-8") as file:
            self.assertIn("not checked", file.read())

    def test_json_output_holds_only_the_result_and_the_command_gets_its_own_flags(self):
        self.snag(checked(True))
        done = self.run_script("import sys; print(sys.argv[1:])", "--json", rest=["--json", "--", "--limit"])
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(json.loads(done.stdout)["run"]["exitCode"], 0)
        self.assertIn("['--json', '--', '--limit']", done.stderr)

    def test_the_report_leaves_out_the_arguments_of_the_command(self):
        self.snag(checked(True))
        self.run_script("", "--report", self.report, rest=["--password", "fake-secret"])
        with open(self.report, encoding="utf-8") as file:
            text = file.read()
        self.assertIn("## Flow check: passed", text)
        self.assertNotIn("fake-secret", text)

    def test_ctrl_c_lets_the_command_clean_up_and_checks_nothing(self):
        snag = self.snag(checked(True))
        cleaned = os.path.join(self.folder, "cleaned")
        code = ("import signal, time\ntry: time.sleep(20)\nexcept KeyboardInterrupt:\n"
                f"    time.sleep(1); open({cleaned!r}, 'w').close(); raise")
        # A shell starts its background jobs with Ctrl-C ignored, and the tests may run in one.
        process = subprocess.Popen(self.arguments(code), env=self.environment(), start_new_session=True,
                                   preexec_fn=lambda: signal.signal(signal.SIGINT, signal.SIG_DFL),
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.addCleanup(process.kill)
        while not os.path.exists(self.started):
            time.sleep(0.05)
        time.sleep(0.5)
        os.killpg(process.pid, signal.SIGINT)
        self.assertEqual(process.wait(timeout=10), 130)
        self.assertTrue(os.path.exists(cleaned))
        self.assertEqual(snag.checks, [])


if __name__ == "__main__":
    unittest.main()
