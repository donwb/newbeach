"""Generate a standalone, public-data-only review of an archived run."""
import csv
import json
from datetime import datetime
from pathlib import Path
import sys


def render(folder):
    report = json.loads((folder/"score.json").read_text())
    points = {str(h): [] for h in (1, 3, 6)}
    with (folder/"backtest.csv").open() as f:
        for row in csv.DictReader(f):
            points[row["horizon_h"]].append([
                int(datetime.fromisoformat(row["issued_utc"].replace("Z", "+00:00")).timestamp()),
                *[round(float(row[k]), 3) for k in ("last_ft", "predicted_ft", "actual_ft")]])
    report["points"] = points
    page = Path(__file__).with_name("review.html").read_text()
    payload = json.dumps(report, separators=(",", ":"), allow_nan=False).replace("<", r"\u003c")
    (folder/"surf.html").write_text(page.replace("/*DATA*/null", payload))


if __name__ == "__main__":
    render(Path(sys.argv[1]))
