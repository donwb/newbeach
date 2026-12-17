import unittest

import numpy as np

import visual as v


def scene(bands=(), slope=0, width=720):
    horizon = 640 + np.rint(np.arange(720)*slope).astype(int)
    depth = np.arange(1280)[:,None]-horizon
    image = np.where(depth < 0, 150, 70).astype(np.uint8)
    for start, end in bands:
        image[(depth >= start) & (depth < end) & (np.arange(720) < width)] = 220
    return image


class VisualTests(unittest.TestCase):
    def test_missing_horizon_is_unknown(self):
        result = v.measure([np.full((1280,720), 110, dtype=np.uint8)])
        self.assertEqual(result["horizon_tracked"],0)
        self.assertIsNone(result["multiple_band_frames_by_threshold"])

    def test_flat_and_single_band(self):
        result = v.measure([scene(), scene([(30,45)]), scene([(30,40),(43,50),(70,71)])])
        self.assertEqual(result["horizon_tracked"],3)
        self.assertFalse(any(result["multiple_band_frames_by_threshold"].values()))

    def test_tilt_clouds_and_threshold_sensitivity(self):
        frame = scene([(30,42),(60,72)],slope=-.04)
        frame[410:450,:120] = 90
        result = v.measure([frame])["multiple_band_frames_by_threshold"]
        self.assertEqual(result,{180:1,195:1,210:1,225:0})
        frame[410:450,:180] = 90
        self.assertIsNone(v.water(frame))

    def test_small_region_does_not_dominate(self):
        bands = [(32,45),(62,75)]
        self.assertFalse(v.multiple_bands(v.water(scene(bands,width=300)),195))
        self.assertTrue(v.multiple_bands(v.water(scene(bands,width=360)),195))
