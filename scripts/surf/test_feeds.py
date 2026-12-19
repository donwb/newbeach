import json
from datetime import datetime, timedelta
from unittest.mock import patch
import unittest

import numpy as np

import forecast as f

NOW = datetime(2026, 12, 18, 15, 0, tzinfo=f.UTC)
START = NOW - timedelta(hours=48)
TEXT = b"""#YY MM DD hh mm WDIR WSPD GST WVHT DPD APD MWD
#yr mo dy hr mn degT m/s m/s m sec sec degT
2026 12 18 15 01 090 8 9 2.0 9 5.2 75
2026 12 18 14 00 360 7 9 1.2 10 5.2 72
2026 12 18 13 00 MM 6 MM 1.1 MM 5.2 MM
2026 12 14 15 00 090 8 9 2.0 9 5.2 75
"""


def get(key):
    return f.live_station(key, "relay", START, NOW, 5)


class LiveTests(unittest.TestCase):
    def test_direct_columns_order_time_limits_and_missing(self):
        wind = f.station_data(f.direct_station(TEXT, "41069", START, NOW), "41069")
        self.assertEqual(wind.shape, (2,3))
        self.assertEqual(wind[:,1].tolist(), [6,7])
        self.assertEqual(wind[-1,2],0)
        self.assertTrue(np.isnan(wind[0,2]))
        waves = f.station_data(f.direct_station(TEXT, "41070", START, NOW), "41070")
        self.assertAlmostEqual(waves[1,1], 1.2/.3048)
        self.assertEqual(waves[1,2:].tolist(), [10,72])
        self.assertTrue(np.isnan(waves[0,2:]).all())
        with self.assertRaises(ValueError):
            f.direct_station(TEXT.replace(b"m sec",b"ft sec"), "41070", START, NOW)

    def test_outage_malformed_and_stale_then_prefer_recovered_relay(self):
        direct = f.direct_station(TEXT,"41070",START,NOW)
        valid = json.dumps(direct).encode()
        direct["table"]["rows"].pop()
        for bad in [OSError("404"),b"bad",json.dumps(direct).encode()]:
            with patch.object(f,"download",side_effect=[bad,TEXT,valid]):
                data, source, raw = get("41070")
                self.assertEqual(source,"NDBC")
                self.assertEqual(raw,TEXT)
                self.assertEqual(json.loads(data),json.loads(valid))
                self.assertEqual(get("41070")[1],"ERDDAP")

    def test_both_down_and_missing_auxiliary(self):
        with patch.object(f, "download",side_effect=OSError("offline")):
            with self.assertRaises(ValueError):
                get("41070")
            aux = {k:get(k)[0] for k in ("41069","41113")}
        aux["41070"] = json.dumps(f.direct_station(TEXT,"41070",START,NOW))
        tables = f.live_tables(aux)
        call = f.forecast(tables, {"properties":{"updateTime":f.iso(NOW.timestamp()),"periods":[]}},
                          {"predictions":[]}, NOW.timestamp(), {3:{"selected":"both"}}, {})
        self.assertEqual(call["forecasts"][0]["method"],"persistence")
        self.assertIsNone(call["inputs"]["41069"])

    def test_optional_context_failure_does_not_drop_wave_forecast(self):
        import tempfile
        from pathlib import Path
        def download(url, timeout):
            if "erddap" in url:
                key=next(s for s in f.FIELDS if s in url)
                return json.dumps(f.direct_station(TEXT,key,START,NOW)).encode()
            raise OSError("context offline")
        with tempfile.TemporaryDirectory() as temp, patch.object(f,"download",side_effect=download):
            folder=Path(temp)
            sources=f.fetch(folder,NOW,start=START,live=True)
            self.assertEqual(set(sources.values()),{"ERDDAP"})
            self.assertEqual((folder/"tide.json").read_text(),"{}")
            self.assertEqual((folder/"nsb.json").read_text(),"{}")
            self.assertEqual(f.local_context({},{},NOW.timestamp(),NOW.timestamp()),{})
