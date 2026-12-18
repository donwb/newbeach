import gzip
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from urllib.error import HTTPError

import collect as c
import evaluate as e


NOW = 1797532512
ID = "11111111-2222-3333-4444-555555555555"
CATALOG = {"test phrase":dict(quality="clean_small",height="waist-high")}


def payload():
    return dict(report=dict(observedAt="2026-12-17T13:35:00-05:00", source="video",
                            spot="Flagler Avenue", confirmed=True, revision=1,
                            labels=dict(size="Waist",surface="Choppy",rides="No rides seen",
                                        organization="Mixed",other="hidden"),
                            original="secret",note="private note"),
                evidence=dict(line="test phrase",issuedAt="2026-12-17T18:34:59.750Z"))


class ReviewTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        (self.root/"clips").mkdir()
        (self.root/"windows").mkdir()
        self.movie = self.root/"clips"/(ID+".mov")
        self.movie.write_bytes(b"synthetic movie")
        c.save(self.root/"catalog.json",c.encode(CATALOG))
        self.data = payload()
        self.clock = self.mock("collect.epoch",NOW)
        self.fetch = self.mock("evaluate.fetch_report",self.data)
        self.analysis = self.mock("evaluate.analyze",dict(sampled=149,horizon_tracked=100))

    def mock(self, name, value):
        p = patch(name,return_value=value)
        self.addCleanup(p.stop)
        return p.start()

    def scan(self):
        return e.run(self.root,self.root,self.root)

    def record(self):
        return self.scan()["records"][ID]

    def test_no_text_or_private_metadata(self):
        result = self.scan()
        record = result["records"][ID]
        self.assertEqual(record["state"],"ready")
        self.fetch.assert_called_once_with(ID,self.root)
        self.analysis.assert_called_once_with(self.movie)
        for text in ("secret","private note","hidden","synthetic movie","test phrase"):
            self.assertNotIn(text,(self.root/"review.json").read_text())
        self.assertEqual(e.summary(result)["regional"],dict(size={"match":1},surface={"miss":1}))
        self.assertEqual(record["comparison"]["flagler"]["state"],"no_prior_issue")

    def test_ignores_incomplete_symlink_and_deleted(self):
        self.movie.rename(self.movie.with_suffix(".part"))
        self.movie.symlink_to(self.movie.with_suffix(".part"))
        self.assertFalse(self.scan()["records"])
        self.fetch.assert_not_called()
        self.analysis.assert_not_called()

    def test_late_report_corrections_and_unconfirmed(self):
        self.fetch.return_value = None
        self.assertEqual(self.record()["state"],"awaiting_report")
        self.analysis.assert_not_called()
        self.fetch.return_value = self.data
        self.clock.return_value += 300
        self.data["report"]["confirmed"] = False
        self.assertEqual(self.record()["comparison"]["regional"]["grades"],{})
        self.assertEqual(e.summary(self.scan())["confirmed"],0)
        self.data["report"].update(revision=2, confirmed=True, labels={"surface":"Clean"})
        self.clock.return_value += 1800
        actual = self.record()["comparison"]
        self.assertEqual(actual["revision"],2)
        self.assertEqual(actual["regional"]["grades"],{"surface":"match"})
        self.analysis.assert_called_once()
        self.assertEqual(self.fetch.call_count,3)

    def test_transient_failure_then_remote_removal(self):
        self.record()
        self.fetch.side_effect = TimeoutError("secret")
        self.clock.return_value += 1800
        result = self.scan()
        self.assertEqual(e.summary(result)["confirmed"],0)
        self.assertEqual(result["records"][ID]["state"],"api_error")
        self.assertNotIn("secret",str(result))
        self.fetch.side_effect = None
        self.fetch.return_value = None
        self.clock.return_value += 300
        record = self.record()
        self.assertNotIn("visual",record)
        self.assertNotIn("comparison",record)

    def test_tombstone_even_during_processing(self):
        def delete(path):
            path.with_suffix(".deleted").touch()
            return dict(sampled=5)
        self.analysis.side_effect = delete
        self.assertFalse(self.scan()["records"])
        self.assertFalse(self.scan()["records"])
        self.analysis.assert_called_once()

    def test_replacement_and_removal(self):
        self.record()
        self.movie.write_bytes(b"new")
        self.record()
        self.assertEqual(self.analysis.call_count,2)
        self.movie.unlink()
        self.assertFalse(self.scan()["records"])

    def test_retry_failed_video(self):
        self.analysis.side_effect = [ValueError("decoder"),dict(sampled=20)]
        self.assertEqual(self.record()["state"],"video_error")
        self.clock.return_value += 300
        self.assertEqual(self.record()["state"],"ready")

    def test_unknown_or_stale_predictions_are_not_scored(self):
        for issued in ("2026-12-17T18:35:00Z","2026-12-17T18:36:00Z","2026-12-17T18:20:00Z"):
            ev = dict(self.data["evidence"],issuedAt=issued)
            self.assertNotIn("grades",e.regional(ev,CATALOG,NOW-12,{"size":"Waist"}))
        self.data["evidence"]["line"] = "Other waist-high line"
        self.data["report"]["spot"] = "Ponce Inlet"
        comparison = self.record()["comparison"]
        self.assertEqual(comparison["regional"]["state"],"unrecognized")
        self.assertEqual(comparison["flagler"]["state"],"other_spot")

    def test_current_window_matches_as_issued_not_later_update(self):
        t = NOW-12
        for issued in [t-601,t+1]:
            block = dict(start=t-300,end=t+5100)
            day = dict(date="2026-12-17",rip="High",rows=[dict(start=t-300,end=t+1500)],
                       windows={"90":dict(best=block if issued<t else None,alternative=None)})
            snapshot = dict(original=dict(issued=issued,version="test",days=[day]))
            c.save(self.root/"windows"/f"snapshot-{issued}.json.gz",gzip.compress(c.encode(snapshot)))
        comparison = self.record()["comparison"]["flagler"]
        self.assertEqual((comparison["issued"],comparison["state"],comparison["rip"]), (t-601,"best","High"))


class ReaderTests(unittest.TestCase):
    def test_get_only_and_no_redirect(self):
        with tempfile.TemporaryDirectory() as tmp, patch("evaluate.build_opener") as op:
            root = Path(tmp)
            (root/"report.key").write_text("placeholder")
            for status in [404,410,401,503]:
                op.return_value.open.side_effect = HTTPError("",status,"",{},None)
                if status in (404,410):
                    self.assertIsNone(e.fetch_report(ID,root))
                else:
                    with self.assertRaises(HTTPError):
                        e.fetch_report(ID,root)
                req = op.return_value.open.call_args.args[0]
                self.assertEqual(req.get_method(),"GET")
                self.assertEqual(req.full_url,e.ENDPOINT+ID)
                self.assertIsNone(op.call_args.args[0].redirect_request(req))
