import gzip
import json
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch

import collect as c
import forecast as f
import install_collector as install
import windows as w

START = w.stamp("2026-12-17T18:25:00Z")


class CollectorTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name)

    def test_schedule_and_login(self):
        agent = plistlib.loads(install.agent(self.folder))
        self.assertEqual(agent["StartCalendarInterval"], [{"Minute":25},{"Minute":55}])
        self.assertTrue(agent["RunAtLoad"])
        self.assertEqual(agent["ProgramArguments"][-1], str(self.folder/"data"))
        self.assertFalse(c.due(START+1799, START, 1800))
        self.assertTrue(c.due(START+1800, START, 1800))
        self.assertFalse(c.due(START+1800, START, 3600))
        self.assertTrue(c.due(START+3600, START, 3600))

    def test_duplicate_wake_and_slept_through_ticks(self):
        with patch.object(c,"epoch",return_value=START) as clock, \
             patch.object(c,"collect_windows",side_effect=lambda _: dict(issued=c.epoch())) as windows, \
             patch.object(c,"collect_ponce",side_effect=lambda _: dict(issued=c.epoch())) as ponce, \
             patch.object(c,"grade_ponce",return_value=0) as grade:
            c.collect(self.folder)
            c.collect(self.folder)
            self.assertEqual((windows.call_count, ponce.call_count, grade.call_count),(1,1,1))
            clock.return_value += 1800
            c.collect(self.folder)
            self.assertEqual((windows.call_count, ponce.call_count, grade.call_count),(2,1,1))
            clock.return_value += 7200
            c.collect(self.folder)
            self.assertEqual((windows.call_count, ponce.call_count, grade.call_count),(3,2,2))

    def test_buoy_failure_does_not_block_windows_or_duplicate_on_retry(self):
        with patch.object(c,"epoch",return_value=START), patch("traceback.print_exc"), \
             patch.object(c,"collect_windows",return_value=dict(issued=START)) as windows, \
             patch.object(c,"collect_ponce",side_effect=[OSError("offline"),dict(issued=START)]), \
             patch.object(c,"grade_ponce",return_value=0):
            self.assertEqual(c.collect(self.folder)["errors"], {"ponce":"offline"})
            self.assertEqual(c.collect(self.folder)["errors"], {})
            windows.assert_called_once()

    def test_new_window_version_issues_once_without_reissuing_buoy(self):
        old = dict(ponce=dict(issued=START), graded_through=START,
                   windows=dict(issued=START, version="flagler-window-v1"))
        c.save(self.folder/"status.json", c.encode(old))
        with patch.object(c,"epoch",return_value=START+60), patch.object(c,"collect_ponce") as ponce, \
             patch.object(c,"collect_windows",return_value=dict(issued=START+60)) as windows:
            c.collect(self.folder)
            status = c.collect(self.folder)
            windows.assert_called_once()
            ponce.assert_not_called()
            self.assertEqual(status["windows"],dict(issued=START+60, version=w.VERSION,
                                                    surface_version=w.surface.VERSION))

    def test_immutable_archive_and_preview_refresh(self):
        path = self.folder/"history"/"sample"
        c.save(path,b"original")
        with self.assertRaises(FileExistsError):
            c.save(path,b"new")
        self.assertEqual(path.read_bytes(),b"original")
        c.save(path,b"new",replace=True)
        self.assertEqual(path.read_bytes(),b"new")

    def test_match_only_earlier_issues_covering_walk_and_keep_no_picks(self):
        def archive(issued, start, reason):
            row = dict(start=start,end=start+1800,reason=reason)
            day = dict(date="2026-12-17",rows=[row],rip="Moderate",windows={})
            snapshot = dict(original=dict(issued=issued,version=w.VERSION,days=[day]))
            path = self.folder/"windows"/f"snapshot-{issued}.json.gz"
            c.save(path,gzip.compress(c.encode(snapshot)))
        archive(START-3600, START+300, None)
        archive(START, START+300, "Weather gap")
        archive(START+450, START+2100, None)
        archive(START+900, START+300, None)
        found = c.match(self.folder,START+900)
        self.assertEqual((found["issued"],found["row"]["reason"]), (START,"Weather gap"))
        self.assertIsNone(c.match(self.folder, START-3600))
        self.assertIsNone(c.match(self.folder, START+90000))

    def test_grading_keeps_prior_scores_without_duplicates(self):
        entry = dict(version=f.VERSION, station="41070", issued=f.iso(START), last_ft=3,
                     forecasts=[dict(hours=1,target=f.iso(START+3600),method="both",height_ft=4)])
        c.save(self.folder/f"issue-{START}.json", c.encode(entry))
        for delay, count in [(5399,0),(5400,1),(7200,1),(180000,1)]:
            issue = START+delay
            table = dict(columnNames=["station","time","WVHT","DPD","MWD"],
                         columnUnits=[None,"UTC","m","s","degrees_true"],
                         rows=[["41070",f.iso(START+3600),1,9,45]])
            records = {"41070": json.dumps(dict(table=table))}
            c.save(self.folder/"inputs"/f"input-{issue}.json.gz", gzip.compress(c.encode(records)))
            self.assertEqual(c.grade_ponce(self.folder,issue), count)
