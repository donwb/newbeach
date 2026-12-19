import gzip
import json
import tempfile
import unittest
from pathlib import Path

import board
import collect
import evaluate
import surface
import windows
from test_evaluate import payload, CATALOG


class SurfaceTests(unittest.TestCase):
    def call(self, *, history=None, secondary=None, **updates):
        row = dict(height=3, period=10, speed=2, gust=4, direction=245)
        row.update(updates)
        return surface.predict(row, history if history is not None else [(2,245)]*6, secondary)

    def test_memory_and_shifts(self):
        calm = self.call()
        self.assertEqual(calm["label"], "Clean")
        turn = self.call(history=[(15,65)]*6)
        self.assertEqual(turn["label"], "Choppy")
        self.assertGreater(turn["components"]["Wind shift"],0)
        self.assertGreater(turn["components"]["Residual chop"],0)
        older = self.call(history=[(2,245)]*4+[(15,65)]*2)
        self.assertLess(older["score"],turn["score"])
        self.assertEqual(older["label"],"Clean")
        self.assertEqual(self.call(direction=360),self.call(direction=0))

    def test_period_gust_cross_shore_and_abstentions(self):
        self.assertEqual(self.call(direction=65,speed=16)["label"],"Blown out")
        self.assertEqual(self.call(direction=155,speed=10)["label"],"Textured")
        self.assertEqual(self.call(direction=65,speed=7,gust=20)["label"],"Choppy")
        self.assertEqual(self.call(period=5)["label"],"Choppy")
        self.assertEqual(self.call(direction=65,speed=7,secondary=5)["label"],"Choppy")
        self.assertIsNone(self.call(history=[None]*6)["label"])
        self.assertIsNone(self.call(height=1)["label"])
        self.assertIsNone(self.call(period=0)["label"])
        self.assertIsNone(surface.predict({},[])["label"])

    def test_never_uses_wind_after_interval(self):
        row = dict(start=0, height=3, period=10, speed=3, gust=4, direction=245)
        land = {"windSpeed":[(-10800,0,3)], "windDirection":[(-10800,0,245)]}
        first = windows.surface_forecast(row,land,{})
        self.assertEqual(first["history"],6)
        land["windSpeed"].append((1800,3600,65))
        self.assertEqual(windows.surface_forecast(row,land,{}),first)

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name)
        self.t = int(evaluate.timestamp(payload()["report"]["observedAt"]))

    def save(self, age, label="Choppy", version=surface.VERSION):
        t = self.t
        start = (t//1800)*1800
        row = dict(start=start,end=start+1800,surface=dict(label=label,reason="Wind exposure"))
        day = dict(date="2026-12-17",rip="High",rows=[row],windows={"90":{"best":None}})
        report = dict(issued=t-age,surface_version=version,version=windows.VERSION,days=[day])
        collect.save(self.path/"windows"/f"snapshot-{t-age}.json.gz",
                     gzip.compress(collect.encode(dict(original=report))))

    def compare(self,doc=None):
        return evaluate.assess(doc or payload(),CATALOG,self.path)

    def test_preissue_only_and_matched_pairs(self):
        self.save(600)
        self.save(-10,"Clean")
        self.save(0,"Clean")
        d = self.compare()
        self.assertEqual(d["regional"]["grades"]["surface"],"miss")
        self.assertEqual(d["local"]["grade"],"match")
        self.assertTrue(d["local"]["paired"])
        self.assertEqual(d["local"]["issued"],self.t-600)
        self.assertEqual(board.next_surface(self.path,self.t-600,self.t-500)["label"],"Choppy")
        self.assertIsNone(board.next_surface(self.path,self.t-600,self.t+3000))
        doc=payload()
        doc["report"]["confirmed"]=False
        self.assertFalse(self.compare(doc)["local"]["paired"])
        self.assertIsNone(self.compare(doc)["local"]["grade"])
        doc["report"].update(confirmed=True,labels={})
        self.assertFalse(self.compare(doc)["local"]["paired"])
        doc["report"].update(labels={"surface":"Glassy"})
        self.assertEqual(self.compare(doc)["regional"]["grades"]["surface"],"match")
        self.assertEqual(self.compare(doc)["local"]["grade"],"miss")
        doc.pop("evidence")
        self.assertFalse(self.compare(doc)["local"]["paired"])
        doc["report"]["spot"]="Ponce Inlet"
        self.assertIsNone(self.compare(doc)["local"])

    def test_stale_legacy_and_abstaining_calls_never_backfilled(self):
        self.save(5401)
        self.assertIsNone(self.compare()["local"])
        self.save(1500,version=None)
        self.assertIsNone(self.compare()["local"])
        self.save(1000)
        self.save(600,None)
        self.assertIsNone(self.compare()["local"])

    def test_voice_and_video_identical_and_only_project_display_fields(self):
        self.save(600)
        doc=payload()
        video=board.public_row("video",self.compare(doc))
        for source in ("siri","note"):
            doc["report"]["source"]=source
            projection=board.voice_snapshot(dict(limited=False,reports=[doc]),CATALOG,self.path,self.t)
            row=board.public_row(source,projection["entries"][0]["comparison"])
            self.assertEqual(row,dict(video,source=source))
            self.assertNotIn("private note",json.dumps(row))
            self.assertNotIn("test phrase",json.dumps(row))

    def test_live_cutover_grades_published_surface_against_original_rules(self):
        self.save(600,"Clean")
        doc=payload()
        doc["evidence"].update(modelVersion=surface.VERSION, baselineLine="test phrase",
                               line="new textured line",surface="Textured")
        doc["report"]["labels"]["surface"]="Textured"
        d=self.compare(doc)
        self.assertEqual(d["regional"]["grades"]["surface"],"miss")
        self.assertEqual(d["local"]["label"],"Textured")
        self.assertEqual(d["local"]["grade"],"match")
        self.assertTrue(d["local"]["paired"])
        doc["evidence"].pop("baselineLine")
        self.assertFalse(self.compare(doc)["local"]["paired"])
        doc["evidence"]["modelVersion"]="surf-rules-v1"
        self.assertIsNone(self.compare(doc)["local"])
        doc["evidence"]["modelVersion"]=surface.VERSION
        doc["evidence"]["issuedAt"]=doc["report"]["observedAt"]
        self.assertIsNone(self.compare(doc)["local"])
