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


def whole(lines):
    return [f"{line}\n" for line in lines]


def made(*lines):
    return [(each.at, each.last - each.began, each.runs, each.done) for each in desk.stretches(whole(lines))]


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
        done = lambda *lines: any(each.done for each in desk.stretches(whole(lines)))
        self.assertTrue(done(opened(0), run(1), ran(2, 1)))
        self.assertFalse(done(opened(0), run(1, GIVEN), ran(2, 1, sha=GIVEN)), "as given, as an exercise that already runs is")
        self.assertFalse(done(opened(0), run(1), ran(2, 1, 101)), "a panic")
        self.assertFalse(done(opened(0), run(1, name="other.rs"), ran(2, 1, name="other.rs")), "another file")
        self.assertFalse(done(opened(0), run(1)), "stopped before it ended")

    def test_a_result_too_late_changes_nothing(self):
        self.assertEqual(made(run(0), ran(601, 0)), [("T0", 0, 1, False)])

    def test_lines_out_of_order_or_cut_short_are_borne(self):
        self.assertEqual(made(run(100.5), run(100.2), "2027 boot", "", "T A x run s n", "T A 105 run", run(110)), [("T100.5", 9.5, 3, False)])

    def test_more_log_never_changes_one_that_is_over(self):
        lines = [opened(0), run(5), ran(6, 5), run(300), ran(9999, 300), opened(10000), run(10001)]
        self.assertEqual(desk.stretches(whole(lines))[0], desk.stretches(whole(lines[:4]))[0])


    def test_opening_one_and_changing_nothing_is_no_work(self):
        self.assertEqual(made(opened(0), run(1, GIVEN), ran(2, 1, sha=GIVEN)), [("T0", 1, 0, False)])
        # One that was done, only looked at again: nothing new is said of it.
        again = made(opened(0), run(1, GIVEN), run(50), ran(51, 50), opened(5000), run(5001), ran(5002, 5001))
        self.assertEqual(again, [("T0", 50, 1, True), ("T5000", 1, 0, False)])
        # Nor is a run whose file was gone when it was to be read, which has no hash.
        self.assertEqual(made(opened(0), run(1, ""), ran(2, 1, 1, sha=""), run(3, GIVEN)), [("T0", 3, 0, False)])
        # Changed while it was closed, or changed after opening: that is work.
        self.assertEqual(made(opened(0), run(1)), [("T0", 1, 1, False)])
        self.assertEqual(made(opened(0), run(1, GIVEN), run(99)), [("T0", 99, 1, False)])

    def test_dsk1_a_line_cut_short_never_counts_whatever_is_written_on_its_end(self):
        """DSK1: a log line cut short changes no stretch before it.

        Family: which kind of line is cut, at which byte (up to only its newline missing), and what
        comes after it: nothing, a run's start or its end from a window left open, or an opening.
        """
        log = desk.LOGS / "2026-w47-TB-101-9.log"
        log.parent.mkdir(parents=True, exist_ok=True)
        start = "".join(whole([run(100), run(200)]))
        want = desk.stretches(start.splitlines(keepends=True))
        # Whole lines as they are written, time and all: the time is what lands on the cut one.
        now = "2026-12-30T10:00:00.000Z "
        later = [now + line.split(" ", 1)[1] for line in (run(900), ran(900, 200), ran(900, 899))]
        for line in (run(300), opened(300), ran(300, 200)):
            line = now + line.split(" ", 1)[1]
            for tail in (line[:n] for n in range(1, len(line) + 1)):
                log.write_text(start + tail)
                self.assertEqual(desk.stretches(log.read_text().splitlines(keepends=True)), want, tail)
                for after in later:
                    glued = f"{start}{tail}{after}\n"
                    self.assertEqual(desk.stretches(glued.splitlines(keepends=True)), want, glued)
                desk.opened(log.stem, "given")
                found = desk.stretches(log.read_text().splitlines(keepends=True))
                self.assertEqual((found[0], len(found)), (want[0], 2), tail)
        log.unlink()

    def test_one_is_told_only_once_nothing_can_still_join_it(self):
        each = desk.stretches(whole([run(0)]))[0]
        self.assertFalse(each.over(A, desk.QUIET + 1))
        self.assertTrue(each.over(A, desk.QUIET + desk.SETTLED + 1))
        self.assertTrue(each.over(B, 5))


unittest.main()
