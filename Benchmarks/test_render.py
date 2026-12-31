import unittest
import xml.etree.ElementTree as ET
from unittest.mock import patch

import metal
import render


class FrameMetricsTests(unittest.TestCase):
    def test_native_scroll_measures_both_windows_and_excludes_idle_time(self):
        sample = dict(callbacks=[0, 0.008, 0.024], actionDurationsMS=[1, 2, 3], bodies={"row": 2})
        raw = dict(timeline=sample, management=sample.copy())
        scenes = render.scroll_summary(raw)["scenes"]
        self.assertEqual(scenes["timeline"]["total_update_ms"], 6)
        self.assertEqual(scenes["management"]["main_callbacks"]["long_gap_percent"], 50)
        raw["management"]["actionDurationsMS"] = [1.0]
        with self.assertRaises(ValueError):
            render.scroll_summary(raw)

    def test_slow_intervals_and_percentile_thresholds(self):
        # 98 one-slot gaps followed by one two-slot and one four-slot gap.
        times = list(range(99)) + [100, 104]
        metrics = render.cadence(times, 1)
        self.assertEqual(metrics["p95_ms"], 1000)
        self.assertEqual(metrics["p99_ms"], 2000)
        self.assertEqual(metrics["worst_ms"], 4000)
        self.assertEqual(metrics["long_gap_percent"], 2)
        self.assertEqual(metrics["estimated_missed"], 4)
        self.assertAlmostEqual(metrics["estimated_missed_percent"], 400/104)
        self.assertAlmostEqual(metrics["hz"], 100/104)
        self.assertIsNone(render.cadence(times[:-1])["p99_ms"])
        self.assertIsNone(render.cadence(times[:20])["p95_ms"])
        self.assertIsNone(render.cadence([0]))
        with self.assertRaises(ValueError):
            render.cadence([1, 1])

    def test_window_source_and_idle_gaps(self):
        raw = dict(appOnly=False, calibration=[0, 1, 2], show=3, flushed=3.1, firstCallback=3.2,
                   panelFrames=[2, 3.4, 4, 5, 7, 9], previewFrames=[4, 6, 8], samples={})
        for name in render.SCENES:
            raw["samples"][name] = dict(start=4, end=9, actions=2, bodies={"panel": 1}, callbacks=[4, 5, 6, 7, 8])
        summary = render.summarize(raw)
        self.assertAlmostEqual(summary["first_window_frame_ms"], 400)
        scenes = summary["scenes"]
        self.assertEqual(scenes["scroll"]["window_updates"]["estimated_missed"], 1)
        self.assertEqual(scenes["preview"]["window_updates"]["hz"], 0.5)
        self.assertNotIn("estimated_missed", scenes["search"]["window_updates"])
        raw.update(panelFrames=[], previewFrames=[])
        with self.assertRaises(ValueError):
            render.summarize(raw)
        raw.update(appOnly=True, calibration=[])
        summary = render.summarize(raw)
        self.assertIsNone(summary["first_window_frame_ms"])
        self.assertNotIn("window_updates", summary["scenes"]["scroll"])

    def test_trace_references_and_pid_filter(self):
        xml = ET.fromstring("""
        <root><node>
          <schema><col><mnemonic>process</mnemonic></col><col><mnemonic>duration</mnemonic></col></schema>
          <row><process id="1"><pid>10</pid></process><duration id="2">80</duration></row>
          <row><process><pid>11</pid></process><duration>300</duration></row>
          <row><process ref="1"/><duration ref="2"/></row>
        </node></root>""")
        self.assertEqual([r["duration"] for r in metal.rows(xml, 10)], ["80", "80"])

    def test_action_costs_exclude_pauses_and_split_alternating_queries(self):
        raw = dict(appOnly=True, show=0, flushed=0.1, panelFrames=[], samples={})
        for name in render.SCENES:
            raw["samples"][name] = dict(start=1, end=5, actions=3, bodies={"row": 2},
                                        buttonBuilds=6, callbacks=[1, 2, 3, 4])
        raw["samples"]["keyboard"]["actionDurationsMS"] = [0.1, 0.2, 0.5]
        raw["samples"]["search"]["actionDurationsMS"] = [20, 60, 30]
        raw["samples"]["search"]["searchChecks"] = [100, 4, 90]
        scenes = render.summarize(raw)["scenes"]
        self.assertEqual(scenes["keyboard"]["action_ms"]["median"], 0.2)
        self.assertEqual(scenes["keyboard"]["buttons_per_action"], 2)
        self.assertEqual(scenes["search"]["broad_ms"]["median"], 25)
        self.assertEqual(scenes["search"]["narrow_ms"]["median"], 60)
        self.assertEqual(scenes["search"]["broad_checks"]["median"], 95)
        self.assertEqual(scenes["search"]["narrow_checks"]["median"], 4)
        self.assertIsNone(scenes["search"]["action_ms"]["p95"])
        for invalid in ([1], [1, -1, 1]):
            raw["samples"]["search"]["searchChecks"] = invalid
            with self.assertRaises(ValueError):
                render.summarize(raw)
        del raw["samples"]["search"]["searchChecks"]
        for invalid in ([1], [1, 2, float("nan")], [1, 2, -1]):
            raw["samples"]["keyboard"]["actionDurationsMS"] = invalid
            with self.assertRaises(ValueError):
                render.summarize(raw)

    def test_gpu_overlap_and_missing_data(self):
        self.assertEqual(metal.overlap_ns(10, 50, [(8, 17), (10, 15), (16, 25), (45, 60)]), 20)
        markers = [{"subsystem": "com.acehinnnqru.pasket", "name": "Render Scroll",
                    "event-type": kind, "time": time} for kind, time in [("Begin", "10"), ("End", "50")]]
        work = [{"state": "Active", "start": "8", "duration": "12"},
                {"state": "Active", "start": "15", "duration": "15"},
                {"state": "Idle", "start": "30", "duration": "20"}]
        with patch.object(metal, "export"), patch.object(metal, "rows", side_effect=[markers, work]):
            self.assertEqual(metal.analyze(None, 1, ["scroll"])["scroll"]["active_percent"], 50)
        with patch.object(metal, "export"), patch.object(metal, "rows", side_effect=[markers, []]):
            self.assertIsNone(metal.analyze(None, 1, ["scroll"])["scroll"]["active_ms"])
        with patch.object(metal, "export"), patch.object(metal, "rows", side_effect=[markers[:1], []]):
            with self.assertRaises(ValueError):
                metal.analyze(None, 1, ["scroll"])
