"""What desk.py makes of a log. Run by test.sh, with a throwaway HOME."""
import hashlib, pathlib, sys, unittest

sys.path.insert(0, str(pathlib.Path(sys.argv.pop(1))))
import desk

GIVEN, CHANGED = (hashlib.sha256(text).hexdigest() for text in (b"given", b"changed"))
A, B = "boot-a", "boot-b"


def opened(up, boot=A, at="T"):
    return f"{at}{up} {boot} {up} open {GIVEN}"


def run(up, sha=CHANGED, boot=A, at="T", name="main.rs"):
    return f"{at}{up} {boot} {up} run {sha} {name}"


def ran(up, started, status=0, sha=CHANGED, boot=A, name="main.rs"):
    return f"T{up} {boot} {up} ran {started} {status} {sha} {name}"


def made(*lines):
    return [(each.at, each.last - each.began, each.runs, each.done) for each in desk.stretches(lines)]


class Stretches(unittest.TestCase):
    def test_time_runs_from_opening_to_the_last_run(self):
        self.assertEqual(made(opened(100), run(200), ran(201, 200, 1), run(700), ran(701, 700, 1)), [("T100", 600, 2, False)])

    def test_a_pause_past_the_limit_ends_one_and_is_not_counted(self):
        self.assertEqual(made(opened(0), run(600)), [("T0", 600, 1, False)])
        self.assertEqual(made(opened(0), run(601), run(700)), [("T0", 0, 0, False), ("T601", 99, 2, False)])

    def test_none_spans_a_boot(self):
        self.assertEqual(made(run(100), run(110, boot=B), run(120, boot=B)), [("T100", 0, 1, False), ("T110", 10, 2, False)])

    def test_the_clock_set_back_changes_no_length(self):
        self.assertEqual(made(run(100, at="2027-"), run(400, at="2026-")), [("2027-100", 300, 2, False)])

    def test_done_is_its_own_file_changed_and_ending_well(self):
        done = lambda *lines: any(each.done for each in desk.stretches(lines))
        self.assertTrue(done(opened(0), run(1), ran(2, 1)))
        self.assertFalse(done(opened(0), run(1, GIVEN), ran(2, 1, sha=GIVEN)), "as given, as an exercise that already runs is")
        self.assertFalse(done(opened(0), run(1), ran(2, 1, 101)), "a panic")
        self.assertFalse(done(opened(0), run(1, name="other.rs"), ran(2, 1, name="other.rs")), "another file")
        self.assertFalse(done(opened(0), run(1)), "stopped before it ended")

    def test_a_result_too_late_changes_nothing(self):
        self.assertEqual(made(run(0), ran(601, 0)), [("T0", 0, 1, False)])

    def test_lines_out_of_order_or_cut_short_are_borne(self):
        self.assertEqual(made(run(100.5), run(100.2), "2027 boot", "", "T A x run s n", run(110)), [("T100.5", 9.5, 3, False)])

    def test_more_log_never_changes_one_that_is_over(self):
        lines = [opened(0), run(5), ran(6, 5), run(300), ran(9999, 300), opened(10000), run(10001)]
        self.assertEqual(desk.stretches(lines)[0], desk.stretches(lines[:4])[0])


unittest.main()
