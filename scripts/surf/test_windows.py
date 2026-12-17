import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import windows as w


NOW = "2026-12-17T17:53:00Z"
ISSUE = w.stamp(NOW)
FIRST = w.stamp("2026-12-17T18:00:00Z")
SURF = """FLZ141-347-447-172100-
.REST OF TODAY...
Rip Current Risk*...........Moderate.
Surf Height.................Around 3 feet.
Sunrise.....................7:11 AM.
Sunset......................5:28 PM.
.TONIGHT...
Rip Current Risk*...........Low.
.FRIDAY...
Rip Current Risk*...........High.
Surf Height.................3 to 5 feet.
Sunrise.....................7:12 AM.
Sunset......................5:29 PM.
&&
$$
FLZ999-172100-
.TODAY...
Rip Current Risk*...........High.
"""


def grid(**fields):
    props = dict(updateTime=NOW)
    for key, value in dict(weather=[], probabilityOfThunder=0, **fields).items():
        props[key] = dict(uom=w.UNITS.get(key), values=[dict(validTime=NOW+"/P1DT6H", value=value)])
    return dict(properties=props)


class WindowTests(unittest.TestCase):
    def setUp(self):
        self.docs = dict(land=grid(windSpeed=12, windDirection=270, windGust=16),
                         marine=grid(waveHeight=.9144, wavePeriod=9),
                         srf=dict(issuanceTime=NOW, issuingOffice="KMLB", productText=SURF),
                         alerts=dict(updated=NOW, type="FeatureCollection", features=[]))

    def today(self):
        return w.build(self.docs, ISSUE)["days"][0]

    def test_daylight_and_risk_by_date(self):
        d, tomorrow = w.build(self.docs, ISSUE)["days"]
        self.assertEqual((d["rip"], tomorrow["rip"]), ("Moderate","High"))
        self.assertEqual(d["rows"][0]["start"], FIRST)
        self.assertEqual(d["rows"][-1]["end"], FIRST+8*w.STEP)
        self.assertAlmostEqual(d["rows"][0]["height"], 3)
        self.assertEqual(tomorrow["rows"][0]["start"], w.stamp("2026-12-18T12:30:00Z"))
        for m in w.DURATIONS:
            option = d["windows"][str(m)]
            self.assertEqual(option["best"]["end"], FIRST+m*60)
            self.assertEqual(option["alternative"]["start"], FIRST+m*60)
            self.assertEqual(tomorrow["windows"][str(m)]["best"]["start"], tomorrow["rows"][0]["start"])

    def test_rip_outlook_does_not_change_scores_or_windows(self):
        reference = self.today()
        for risk in ("Low", "Moderate", "High"):
            self.docs["srf"]["productText"] = SURF.replace("Moderate", risk)
            d = self.today()
            self.assertEqual(d["rip"], risk)
            self.assertEqual(d["rows"], reference["rows"])
            self.assertEqual(d["windows"], reference["windows"])

    def test_rip_statement_is_preserved_without_masking_other_alerts(self):
        self.docs["srf"]["productText"] = SURF.replace("Moderate", "High")
        baseline = self.today()["windows"]
        alert = dict(status="Actual", event="Rip Current Statement", severity="Moderate",
                     effective="2026-12-17T17:00:00Z", expires="2026-12-17T18:30:00Z")
        features = self.docs["alerts"]["features"]
        features.append(dict(properties=alert))
        d = self.today()
        self.assertTrue(d["rows"][0]["rip_statement"])
        self.assertNotIn("rip_statement", d["rows"][1])
        self.assertEqual(d["windows"], baseline)
        features.append(dict(properties=dict(alert,event="High Surf Warning")))
        for _ in range(2):
            d = self.today()
            self.assertTrue(d["rows"][0]["rip_statement"])
            self.assertEqual(d["rows"][0]["reason"], "High Surf Warning")
            self.assertEqual(d["windows"]["90"]["best"]["start"], FIRST+w.STEP)
            features.reverse()

    def test_high_risk_day_can_still_fail_for_wave_quality(self):
        self.docs["srf"]["productText"] = SURF.replace("Moderate", "High")
        self.docs["marine"]["properties"]["wavePeriod"]["values"][0]["value"] = 5
        d = self.today()
        self.assertIsNone(d["windows"]["90"]["best"])
        self.assertEqual(d["rows"][0]["reason"], "Very short period")

    def test_summer_and_remaining_light(self):
        issue = w.stamp("2026-07-02T19:55:00Z")
        self.docs["srf"]["issuanceTime"] = "2026-07-02T18:00:00Z"
        self.docs["alerts"]["updated"] = "2026-07-02T19:54:00Z"
        for name in ("land","marine"):
            props = self.docs[name]["properties"]
            props["updateTime"] = "2026-07-02T18:00:00Z"
            for field in props.values():
                if isinstance(field, dict):
                    field["values"][0]["validTime"] = "2026-07-02T18:00:00Z/P2D"
        day = w.build(self.docs, issue)["days"][0]
        self.assertEqual(day["sunset"], w.stamp("2026-07-02T21:28:00Z"))
        self.assertIsNotNone(day["windows"]["60"]["best"])
        self.assertIsNone(day["windows"]["90"]["best"])

    def test_no_pick_for_missing_or_stale_data(self):
        for key, field in (("marine","waveHeight"), ("land","windGust"), ("land","weather"),
                           ("marine","probabilityOfThunder")):
            props = self.docs[key]["properties"]
            saved = props.pop(field)
            self.assertIsNone(self.today()["windows"]["60"]["best"])
            props[field] = saved
        for obj, key in ((self.docs["marine"]["properties"], "updateTime"),
                         (self.docs["land"]["properties"], "updateTime"),
                         (self.docs["srf"], "issuanceTime"), (self.docs["alerts"], "updated")):
            for invalid in ("2026-12-16T17:00:00Z", "2026-12-17T18:00:00Z"):
                obj[key] = invalid
                self.assertIsNone(self.today()["windows"]["60"]["best"])
            obj[key] = NOW
        self.docs["marine"]["properties"]["waveHeight"]["uom"] = "feet"
        self.assertIsNone(self.today()["windows"]["60"]["best"])

    def test_no_inferred_risk_or_alerts(self):
        self.docs["srf"]["productText"] = SURF.replace("Moderate", "Unknown")
        self.assertIsNone(self.today()["windows"]["60"]["best"])
        self.docs["srf"]["productText"] = SURF
        del self.docs["alerts"]
        self.assertIsNone(self.today()["windows"]["60"]["best"])

    def test_alert_blocks_only_intersecting_sessions(self):
        alert = dict(status="Actual", event="High Surf Advisory", severity="Moderate",
                     effective="2026-12-17T17:00:00Z", expires="2026-12-17T18:31:00Z")
        self.docs["alerts"]["features"].append(dict(properties=alert))
        self.assertEqual(self.today()["windows"]["90"]["best"]["start"], FIRST+2*w.STEP)
        alert["expires"] = "2026-12-17T18:30:00Z"
        self.assertEqual(self.today()["windows"]["90"]["best"]["start"], FIRST+w.STEP)

    def test_thunder_either_grid(self):
        for key in ("land","marine"):
            props = self.docs[key]["properties"]
            for field, value in [("probabilityOfThunder", 15), ("weather", [dict(weather="thunderstorms")])]:
                entry = props[field]["values"][0]
                old = entry["value"]
                entry["value"] = value
                self.assertIsNone(self.today()["windows"]["60"]["best"])
                entry["value"] = old

    def test_wind_and_minimums(self):
        offshore, cross, onshore = [w.quality(3,9,8,d,12)[0] for d in [270,0,90]]
        self.assertGreater(offshore, cross)
        self.assertGreater(cross, onshore)
        for args in [(1,9,5,0,6),(3,5,5,0,6),(3,9,12,90,16),(3,9,8,0,26)]:
            self.assertIsNone(w.quality(*args)[0])

    def test_worst_interval_and_gap(self):
        rows = self.today()["rows"][:5]
        for r, score in zip(rows,[90,50,None,68,68]):
            r["score"] = score
        self.assertEqual(w.rank(rows,60,[])["best"]["start"], FIRST+3*w.STEP)
        self.assertIsNone(w.rank(rows,90,[])["best"])
        del rows[2]
        self.assertIsNone(w.rank(rows,90,[])["best"])

    def test_tide_context_only(self):
        pick = self.today()["windows"]["90"]["best"]
        self.assertIsNone(pick["tide"])
        self.docs["tide"] = dict(predictions=[dict(t="2026-12-17 12:15",type="L"),
                                              dict(t="2026-12-17 18:12",type="H")])
        actual = self.today()["windows"]["90"]["best"]
        self.assertEqual(actual, dict(pick, tide="High turn"))

    def test_ponce_is_optional_and_time_limited(self):
        call = dict(station="41070", version="ponce-ridge-v1", issued=NOW,
                    forecasts=[dict(target="2026-12-17T18:15:00Z", height_ft=5, method="both")])
        d = w.build(self.docs, ISSUE, call)["days"][0]
        self.assertTrue(d["rows"][0]["divergent"])
        self.assertNotIn("ponce", d["rows"][2])
        self.assertEqual(d["windows"], self.today()["windows"])
        call["issued"] = "2026-12-17T16:52:00Z"
        self.assertNotIn("ponce", w.build(self.docs, ISSUE, call)["days"][0]["rows"][0])

    def test_replay_preserves_original_without_network(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)/"saved.json"
            report = w.build(self.docs, ISSUE)
            report["days"][0]["surf"] = "</script>"
            path.write_text(json.dumps(dict(original=report)))
            with patch.object(w, "fetch", side_effect=AssertionError), patch("builtins.print"):
                self.assertEqual(w.run(Path(tmp), path), report)
            html = (Path(tmp)/"windows/window.html").read_text()
            self.assertEqual(html.count("</script>"),1)
            self.assertNotIn("/*WINDOW*/null", html)
