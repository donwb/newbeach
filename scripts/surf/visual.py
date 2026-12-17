"""Measure visible bright bands in one daylight beach clip, locally and without audio."""
import argparse
import json
from pathlib import Path
import subprocess

import numpy as np

FPS = 5
STRIPS = 12
THRESHOLDS = (180, 195, 210, 225)


def frames(path):
    # FFmpeg applies the phone's display rotation. PGM keeps dimensions in
    # the pipe, so no frames, audio or identifying metadata need to be saved.
    movie = path.resolve(strict=True)
    if not movie.is_file():
        raise ValueError("Expected a local movie")
    cmd = ["ffmpeg", "-nostdin", "-loglevel", "error", "-protocol_whitelist", "file",
           "-i", str(movie), "-map", "0:v:0", "-an", "-t", "30",
           "-vf", f"fps={FPS},scale=720:-2,format=gray", "-c:v", "pgm", "-f", "image2pipe", "-"]
    with subprocess.Popen(cmd, stdout=subprocess.PIPE) as proc:
        stream = proc.stdout
        while header := stream.readline():
            if header.strip() != b"P5":
                raise ValueError("Expected grayscale PGM")
            width, height = map(int, stream.readline().split())
            if stream.readline().strip() != b"255" or width != 720 or not 240 <= height <= 2000:
                raise ValueError("Unexpected image dimensions or depth")
            image = stream.read(width*height)
            if len(image) != width*height:
                raise ValueError("Truncated frame")
            yield np.frombuffer(image, dtype=np.uint8).reshape(height, width)
        if proc.wait():
            raise ValueError("Movie decode failed")


def water(frame):
    """Track a nearly straight bright-sky to dark-water edge across the middle of the frame."""
    h, width = frame.shape
    lo, hi = int(.28*h), int(.68*h)
    profiles = frame[lo:hi].reshape(hi-lo, STRIPS, -1).mean(axis=2)
    step = max(2, round(h*5/1280))
    edges = profiles[:-step] - profiles[step:] > 35
    first = edges.argmax(axis=0) + lo
    x = np.arange(STRIPS)
    # A cloud edge or obstruction can precede the horizon in a few strips.
    left, right = np.triu_indices(STRIPS, 1)
    slope = np.median((first[right]-first[left]) / (right-left))
    line = slope*x + np.median(first-slope*x)
    agree = edges.any(axis=0) & (abs(first-line) <= max(2, .004*h))
    if agree.sum() < STRIPS-2 or np.ptp(line) > .08*h:
        return None
    first = np.where(agree, first, np.rint(line).astype(int))
    # This is a fixed image region relative to the horizon, not a distance at sea.
    offsets = np.arange(round(h*14/1280), round(h*122/1280))
    rows = np.repeat(first, width//STRIPS)[None, :] + offsets[:, None]
    return frame[rows, np.arange(width)]


def band_count(hits, gap, minimum):
    """Merge small dark gaps within foam and reject isolated bright specks."""
    indices = np.flatnonzero(hits)
    if len(indices) < minimum:
        return 0
    cuts = np.flatnonzero(np.diff(indices) > gap+1) + 1
    return int(np.count_nonzero(np.diff(np.r_[0, cuts, len(indices)]) >= minimum))


def multiple_bands(region, threshold):
    depth = len(region)
    bright = (region > threshold).reshape(depth, STRIPS, -1).mean(axis=2) > .4
    gap, minimum = max(1,round(depth*5/108)), max(2,round(depth*4/108))
    return sum(band_count(column, gap, minimum) >= 2 for column in bright.T) >= STRIPS//2


def measure(images):
    totals = {t: 0 for t in THRESHOLDS}
    sampled = tracked = 0
    for frame in images:
        sampled += 1
        region = water(frame)
        if region is None:
            continue
        tracked += 1
        for threshold in totals:
            totals[threshold] += int(multiple_bands(region, threshold))
    if not sampled:
        raise ValueError("No frames decoded")
    return dict(version="bright-bands-v1", fps=FPS, sampled=sampled, horizon_tracked=tracked,
                multiple_band_frames_by_threshold=totals if tracked else None)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("movie", type=Path)
    args = parser.parse_args()
    print(json.dumps(measure(frames(args.movie)), indent=2))
