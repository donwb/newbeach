import json
import tempfile
import unittest
from pathlib import Path
import numpy as np

import forecast as f


class ReplayTests(unittest.TestCase):
    def setUp(self):
        self.hour = f.HOUR
        self.stamp = f.TEST.timestamp()
        t = self.stamp + np.arange(-12, 8) * f.HOUR
        self.issue = np.array([self.stamp])
        self.tables = {station: np.array([[k] + values for k in t], dtype=float)
                       for station, values in {"41070":[3, 10, 80], "41069":[5, 65],
                                               "41113":[2, 9, 91]}.items()}

    def test_station_and_units(self):
        doc = {"table":{"columnNames":["station","time","WVHT","DPD","MWD"],
                        "columnUnits":[None,"UTC","m","s","degrees_true"],
                        "rows":[["41070",f.iso(self.stamp),0.3048,None,30]]}}
        self.assertEqual(f.station_data(doc, "41070")[0,1], 1)
        with self.assertRaises(ValueError):
            f.station_data(doc, "41113")
        doc["table"]["columnUnits"][2] = "feet"
        with self.assertRaises(ValueError):
            f.station_data(doc, "41070")

    def test_future_and_late_observations_cannot_change_inputs(self):
        before, times = f.design(self.tables, self.issue, 2700)
        self.assertEqual(times["41070"][0], self.stamp - self.hour)
        for a in self.tables.values():
            a[a[:,0] >= self.stamp, 1:] = 120
        after, _ = f.design(self.tables, self.issue, 2700)
        np.testing.assert_equal(before["both"], after["both"])
        delayed, _ = f.design(self.tables, self.issue, 5400)
        self.assertEqual(delayed["persistence"][0,0], 3)
        self.assertTrue(np.isfinite(after["both"]).all())

    def test_no_cross_boundary_targets(self):
        for date in (f.VALIDATE, f.TEST, f.END):
            train, val, test = f.split(np.array([date.timestamp()-3*f.HOUR]),
                                       np.array([date.timestamp()-5]), 3)
            self.assertFalse(train[0] or val[0] or test[0])

    def test_nearest_target_and_no_interpolation(self):
        waves = self.tables["41070"]
        waves[15, 0] += 60
        at, _ = f.target(waves, self.issue, 3)
        self.assertEqual(at[0], self.stamp + 3*self.hour + 60)
        at, _ = f.target(np.delete(waves, 15, axis=0), self.issue, 3)
        self.assertTrue(np.isnan(at[0]))

    def test_missing_inputs_are_explicit(self):
        weather = {"properties":{"updateTime":f.iso(self.stamp),"periods":[]}}
        def call():
            return f.forecast(self.tables, weather, {"predictions":[]}, self.stamp,
                              {3:{"selected":"both"}}, {})["forecasts"][0]
        self.tables["41069"] = self.tables["41069"][:3]
        self.assertEqual(call()["method"], "persistence")
        self.tables["41070"] = self.tables["41070"][:3]
        self.assertIsNone(call()["height_ft"])

    def test_no_grading_before_target_window_ends(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            entry = dict(version=f.VERSION, station="41070", issued=f.iso(self.stamp), last_ft=3,
                         forecasts=[dict(hours=1,target=f.iso(self.stamp+3600),method="both",height_ft=4)])
            path = folder/"issue-1.json"
            path.write_text(json.dumps(entry))
            self.assertEqual(f.grade(folder,self.tables,self.stamp+5399), [])
            self.assertEqual(f.grade(folder,self.tables,self.stamp+5400)[0][-3:], [3,4,3])
            self.assertEqual(json.loads(path.read_text()), entry)

    def test_local_context_uses_valid_period_and_tide_in_utc(self):
        weather = {"properties":{"updateTime":"2026-12-17T12:10:00-05:00","periods":[
            dict(startTime="2026-12-17T13:00:00-05:00",endTime="2026-12-17T14:00:00-05:00",
                 windSpeed="5 mph", windDirection="N")]}}
        tides = {"predictions":[dict(t="2026-12-17 18:12",type="H"),dict(t="2026-12-18 00:43",type="L")]}
        at = f.ts("2026-12-17T18:25:00Z")
        context = f.local_context(weather,tides,at-3600,at)
        self.assertEqual((context["tide"],context["wind"]),("Falling","N 5 mph"))
        self.assertNotIn("wind", f.local_context(weather,tides,at-7200,at))
        self.assertNotIn("tide", f.local_context(weather,tides,at,at+86400))

    def test_constant_signal_stays_flat(self):
        x = np.ones((30, 4))
        model = f.fit(x, x[:,0])
        np.testing.assert_allclose(f.predict(x, model), np.ones(30))

    def test_late_test_data_cannot_change_selection_or_earlier_forecasts(self):
        t = np.arange(f.START.timestamp(), f.END.timestamp(), f.HOUR)
        tables = {}
        for station, row in self.tables.items():
            a = np.tile(row[0], (len(t), 1))
            a[:, 0] = t
            a[:, 1] += .4 * np.sin(t / (12*f.HOUR))
            tables[station] = a
        # A sensor gap must be counted as carry-forward hours, not successes.
        outage = (t > self.stamp + 24*f.HOUR) & (t < self.stamp + 48*f.HOUR)
        tables["41070"][outage, 2] = np.nan
        before, _ = f.compare(tables)
        tables["41070"][-50:, 1] += 5
        after, _ = f.compare(tables)
        for h, s in before.items():
            self.assertEqual(s["selected"], after[h]["selected"])
            self.assertEqual(s["validation"], after[h]["validation"])
            self.assertEqual(s["replay"][:100], after[h]["replay"][:100])
            self.assertGreater(s["policy"]["carried"], 0)
            self.assertEqual(s["policy"]["count"], s["n_test"] + s["policy"]["carried"])


if __name__ == "__main__":
    unittest.main()
