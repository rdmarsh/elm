"""Unit tests for tools/elm-threshold-whatif.py: the replay and its helpers, on small made-up series.
No API calls. Run: python3 -m unittest discover -s tools/tests"""

import importlib.util
import pathlib
import unittest

spec = importlib.util.spec_from_file_location(
    "whatif", pathlib.Path(__file__).resolve().parents[1] / "elm-threshold-whatif.py")
w = importlib.util.module_from_spec(spec)
spec.loader.exec_module(w)

ND = None   # a No Data poll


def series(*values, step=60, t0=0):
    return [(t0 + i * step, v) for i, v in enumerate(values)]


class Replay(unittest.TestCase):
    def test_trigger_needs_polls_in_a_row(self):
        s = series(96, 50, 96, 96, 50, 50, 50)
        self.assertEqual(w.replay(s, 95, ">=", 2, 1), [[180, 240]])

    def test_polls_needed_is_interval_plus_one(self):
        # LM's interval counts the polls after the first (checked against LM's alerts, 2026-12-07)
        self.assertEqual([w.polls_needed(n) for n in (-1, 0, 1, 2, 5)], [1, 1, 2, 3, 6])

    def test_zero_or_one_poll_triggers_on_the_first(self):
        s = series(50, 96, 50)
        for n in (0, 1):
            self.assertEqual(w.replay(s, 95, ">=", n, n), [[60, 120]])

    def test_interval_two_needs_three_polls(self):
        s = series(96, 96, 50, 96, 96, 96, 50)
        self.assertEqual(w.replay(s, 95, ">=", w.polls_needed(2), w.polls_needed(0)), [[300, 360]])

    def test_clear_needs_polls_in_a_row(self):
        s = series(96, 50, 96, 50, 50, 50, 96)
        # clear 3: one dip, then back up, is the same episode; three below clears; the last poll opens another
        self.assertEqual(w.replay(s, 95, ">=", 1, 3), [[0, 300], [360, None]])

    def test_one_episode_not_one_per_point(self):
        s = series(*[99] * 50)
        self.assertEqual(len(w.replay(s, 80, ">=", 1, 1)), 1)

    def test_operator(self):
        s = series(95, 95, 94)
        self.assertEqual(w.replay(s, 95, ">", 1, 1), [])
        self.assertEqual(w.replay(s, 95, ">=", 1, 1), [[0, 120]])
        self.assertEqual(w.replay(series(5, 50), 10, "<", 1, 1), [[0, 60]])

    def test_lower_threshold_more_episodes(self):
        s = series(70, 82, 70, 87, 70, 91, 70, 96, 70)
        counts = [len(w.replay(s, t, ">=", 1, 1)) for t in (80, 85, 90, 95)]
        self.assertEqual(counts, [4, 3, 2, 1])

    def test_nodata_holds_by_default(self):
        # trigger 3: hit, No Data, hit, hit -> No Data neither resets nor counts
        s = series(96, ND, 96, 96, 50)
        self.assertEqual(w.replay(s, 95, ">=", 3, 1), [[180, 240]])
        # open episode, then No Data, then below: No Data does not clear, the low poll does
        s = series(96, ND, ND, 50)
        self.assertEqual(w.replay(s, 95, ">=", 1, 1), [[0, 180]])
        # clear 2: low, No Data, low -> clears on the second low poll
        s = series(96, 50, ND, 50)
        self.assertEqual(w.replay(s, 95, ">=", 1, 2), [[0, 180]])

    def test_nodata_breaks_when_asked(self):
        s = series(96, ND, 96, 50)
        self.assertEqual(w.replay(s, 95, ">=", 1, 1, nodata_breaks=True), [[0, 60], [120, 180]])
        # and resets the trigger count
        s = series(96, ND, 96, 50)
        self.assertEqual(w.replay(s, 95, ">=", 2, 1, nodata_breaks=True), [])

    def test_strings_and_nan_are_no_data(self):
        s = series(96, "No Data", float("nan"), 50)
        self.assertEqual(w.replay(s, 95, ">=", 1, 1), [[0, 180]])

    def test_still_open_at_the_end(self):
        self.assertEqual(w.replay(series(50, 96, 97), 95, ">=", 1, 1), [[60, None]])

    def test_starting_in_period(self):
        eps = [[10, 20], [100, None], [200, 210]]
        self.assertEqual(w.starting_in(eps, 100, 200), [[100, None]])


class Windows(unittest.TestCase):
    def test_episode_across_a_window_boundary_is_one(self):
        # polls fetched in two windows, out of order and overlapping at the edge, as the fetch merges them
        win1 = {0: 50, 60: 96, 120: 96}
        win2 = {120: 96, 180: 96, 240: 50}
        merged = sorted({**win2, **win1}.items())
        self.assertEqual(w.replay(merged, 95, ">=", 3, 1), [[180, 240]])

    def test_windows_cover_the_range(self):
        ws = w.windows(0, 1000, 300)
        self.assertEqual(ws, [(0, 300), (300, 600), (600, 900), (900, 1000)])

    def test_window_size(self):
        self.assertEqual(w.window_size(60, 10, per_response=False), int(500 * w.FILL) * 60)
        self.assertEqual(w.window_size(60, 10, per_response=True), int(500 * w.FILL / 10 * 60))
        self.assertEqual(w.window_size(60, 10000, per_response=True), 120)   # never under two polls

    def test_truncated(self):
        self.assertTrue(w.truncated({"nextPageParams": "start=1&end=2"}, False))
        full = {"nextPageParams": "", "instances": {"a": {"time": list(range(500))}}}
        self.assertTrue(w.truncated(full, False))
        two = {"nextPageParams": "", "instances": {"a": {"time": list(range(300))}, "b": {"time": list(range(300))}}}
        self.assertFalse(w.truncated(two, False))
        self.assertTrue(w.truncated(two, True))

    def test_instance_key(self):
        self.assertEqual(w.instance_key("vm-alpha [ID:123]"), 123)
        self.assertEqual(w.instance_key("vm-alpha"), "vm-alpha")


class Settings(unittest.TestCase):
    base = {"globalAlertExpr": ">= 95", "globalAlertTransitionInterval": 3, "globalAlertClearTransitionInterval": 2,
            "alertExpr": "", "parentDeviceGroupAlertExprList": [], "disableAlerting": False}

    def test_parse_expr(self):
        self.assertEqual(w.parse_expr(">= 80 90 95"), (">=", [80.0, 90.0, 95.0]))
        self.assertEqual(w.parse_expr("> 95"), (">", [95.0]))
        self.assertIsNone(w.parse_expr(""))
        self.assertIsNone(w.parse_expr("> abc"))

    def test_absolute_operators(self):
        self.assertEqual(w.parse_expr("|> 0.1"), ("|>", [0.1]))
        s = series(0.05, -0.2, 0.0, 0.3, 0.0)
        self.assertEqual(w.replay(s, 0.1, "|>", 1, 1), [[60, 120], [180, 240]])

    def test_default(self):
        s = w.effective_setting(dict(self.base))
        self.assertEqual((s["source"], s["op"], s["levels"], s["trigger"], s["clear"]),
                         ("DataSource default", ">=", [95.0], 3, 2))

    def test_instance_wins(self):
        rec = dict(self.base, alertExpr="> 90", alertTransitionInterval=5, alertClearTransitionInterval=1,
                   parentDeviceGroupAlertExprList=[{"alertExpr": "> 85", "groupFullPath": "Example/Group"}])
        s = w.effective_setting(rec)
        self.assertEqual((s["source"], s["expr"], s["trigger"], s["clear"]), ("instance", "> 90", 5, 1))

    def test_nearest_group_before_default(self):
        rec = dict(self.base, parentDeviceGroupAlertExprList=[
            {"alertExpr": "", "groupFullPath": "Example/Near"},
            {"alertExpr": "> 85", "alertTransitionInterval": 4, "groupFullPath": "Example"}])
        s = w.effective_setting(rec)
        self.assertEqual((s["source"], s["expr"], s["trigger"], s["clear"]), ("group Example", "> 85", 4, 2))

    def test_disabled(self):
        self.assertTrue(w.effective_setting(dict(self.base, disableAlerting=True))["disabled"])
        rec = dict(self.base, parentDeviceGroupAlertExprList=[{"alertExpr": "", "alertEnabled": False}])
        self.assertTrue(w.effective_setting(rec)["disabled"])


class Sdt(unittest.TestCase):
    def test_applies(self):
        a = lambda kind, item: w.sdt_applies({"type": kind, "itemId": item}, 10, 20, 30, 40, {1, 2})
        self.assertTrue(a("DeviceSDT", 10))
        self.assertFalse(a("DeviceSDT", 11))
        self.assertTrue(a("DeviceGroupSDT", 2))
        self.assertFalse(a("DeviceGroupSDT", 3))
        self.assertTrue(a("DeviceDataSourceSDT", 20))
        self.assertTrue(a("DeviceDataSourceInstanceSDT", 30))
        self.assertFalse(a("DeviceDataSourceInstanceSDT", 31))
        self.assertTrue(a("DeviceDataSourceInstanceGroupSDT", 40))
        self.assertFalse(a("DeviceEventSourceSDT", 10))
        self.assertFalse(a("CollectorSDT", 10))

    def test_windows_merge_and_units(self):
        T = 1_780_000_000                                                                  # epoch seconds
        recs = [{"approximateStartEpoch": (T + 100) * 1000, "approximateEndEpoch": (T + 200) * 1000},  # ms
                {"approximateStartEpoch": T + 150, "approximateEndEpoch": T + 300},       # s, overlaps
                {"approximateStartEpoch": T + 1000, "duration": 2}]                       # 2 minutes, no end
        wins = w.sdt_windows(recs)
        self.assertEqual(wins, [(T + 100, T + 300), (T + 1000, T + 1120)])
        self.assertTrue(w.in_windows(T + 250, wins))
        self.assertFalse(w.in_windows(T + 500, wins))
        self.assertTrue(w.in_windows(T + 1120, wins))

    def test_episode_counts_with_and_without_sdt(self):
        s = series(96, 50, 50, 96, 50, 50, 96, 50)       # episodes start at 0, 180, 360
        eps = w.replay(s, 95, ">=", 1, 1)
        wins = w.sdt_windows([{"approximateStartEpoch": 170, "approximateEndEpoch": 200}])
        self.assertEqual(len(eps), 3)
        self.assertEqual(sum(1 for e in eps if not w.in_windows(e[0], wins)), 2)


class Validation(unittest.TestCase):
    def test_merge_overlapping_severities(self):
        # warning 0..600, critical 120..300 on the same instance; a separate one later
        self.assertEqual(w.merge_alerts([(0, 600), (120, 300), (5000, None)]), [[0, 600], [5000, None]])
        # a re-alert one poll after a clear is a new episode, as in the replay
        self.assertEqual(w.merge_alerts([(0, 100), (220, 300)]), [[0, 100], [220, 300]])
        self.assertEqual(w.merge_alerts([(0, None), (220, 300)]), [[0, None]])

    def test_match(self):
        replayed = [[0, 300], [1000, 1200], [9000, None]]
        real = [[60, 320], [9100, None], [20000, 20100]]
        m, missed, extra, offs = w.match(replayed, real, slack=120, horizon=30000)
        self.assertEqual((m, missed, extra), (2, 1, 1))
        self.assertEqual(sorted(offs), [-100, -60])


if __name__ == "__main__":
    unittest.main()
