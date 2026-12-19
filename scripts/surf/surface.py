"""Experimental Flagler surface labels. Uses only grids frozen at issue time."""
import math

VERSION = "flagler-surface-v1"
# Approximate wind-from bearing perpendicular to the beach, a pilot assumption.
NORMAL = 65
LABELS = ("Clean","Textured","Choppy","Blown out")


def exposure(speed, direction):
    angle = math.radians(direction - NORMAL)
    onshore = speed * math.cos(angle)
    cross = speed * math.sin(angle)
    return max(onshore, 0) + .55 * abs(cross), onshore, cross


def predict(row, history, secondary=None):
    """Heuristic, not a probability. history is 6 prior half-hour winds, newest first, in mph."""
    if not all(k in row for k in ("speed","direction","gust","height","period")):
        return dict(label=None, reason="Missing wind or waves")
    if row["height"] < 1.5 or row["period"] <= 0:
        return dict(label=None, reason="Insufficient wave signal")

    speed, direction = row["speed"], row["direction"]
    now, onshore, cross = exposure(speed,direction)
    past = [(2**(-i/2), *exposure(*wind)) for i,wind in enumerate(history) if wind is not None]
    # One-hour half-life. Missing slots keep their actual age. Require two
    # hours of support before calling a light breeze a clean surface.
    total = sum(p[0] for p in past)
    prior = sum(weight*x for weight,x,_,_ in past)/total if past else 0
    memory = .65 * max(0,prior-now)
    shift = max((weight * math.hypot(onshore-on,cross-side)
                 for weight,_,on,side in past),default=0)
    # A sustained offshore reversal can leave chop even after a wind change.
    gust = max(0,row["gust"]-max(speed,10))
    period = row["period"]
    terms = {
        "Wind exposure":now,
        "Residual chop":memory,
        "Wind shift":min(2,max(0,shift-5)*.25),
        "Gusts":min(3,gust*.3),
        "Short period":min(6,max(0,8-period)*2),
        "Steep seas":min(2,max(0,row["height"]/(period*period)-.07)*30),
        "Mixed periods":1.5 if secondary and 0 < secondary <= 6 and period-secondary >= 3 else 0,
    }
    score = sum(terms.values())
    if onshore >= 15 or speed >= 25 or (speed >= 18 and row["gust"] >= 30):
        label, reason = "Blown out","Strong wind"
    elif score >= 8 or period < 6:
        label, reason = "Choppy",max(terms,key=terms.get)
    elif score >= 4 or speed >= 16:
        label, reason = "Textured",max(terms,key=terms.get)
    elif len(past) < 4:
        label, reason = None,"Limited wind history"
    else:
        label, reason = "Clean","Low wind exposure"
    return dict(label=label,reason=reason,history=len(past),score=round(score,2),
                components={k:round(v,2) for k,v in terms.items()})
