package predict

import (
	"math"
	"time"

	"github.com/donwb/beach/api/internal/nwsfc"
)

const (
	FlaglerSurface = "flagler-surface-v1"
	RegionalRules  = "surf-rules-v1"
	SurfTextured   = "textured"
)

// Mirrors scripts/surf/surface.py. Keep the same exposure units, missing
// slots and thresholds. A new calibration needs a new version.
func exposure(w nwsfc.SurfaceWind) (weight, on, cross float64) {
	angle := (w.Direction - 65) * math.Pi / 180
	on, cross = w.Speed*math.Cos(angle), w.Speed*math.Sin(angle)
	return max(on, 0) + .55*math.Abs(cross), on, cross
}

func flaglerSurface(x *nwsfc.SurfaceInputs) string {
	if x == nil || x.Height < 1.5 || x.Period <= 0 {
		return ""
	}
	speed := x.Wind.Speed
	now, on, cross := exposure(x.Wind)
	if on >= 15 || speed >= 25 || (speed >= 18 && x.Gust >= 30) {
		return "Blown out"
	}
	var total, prior, shift float64
	count := 0
	for i, wind := range x.History {
		if wind == nil {
			continue
		}
		count++
		w := math.Exp2(-float64(i) / 2)
		x0, on0, side := exposure(*wind)
		total += w
		prior += w * x0
		shift = max(shift, w*math.Hypot(on-on0, cross-side))
	}
	if total > 0 {
		prior /= total
	}
	score := now + .65*max(0, prior-now) + min(2, max(0, shift-5)*.25)
	score += min(3, max(0, x.Gust-max(speed, 10))*.3)
	score += min(6, max(0, 8-x.Period)*2)
	score += min(2, max(0, x.Height/(x.Period*x.Period)-.07)*30)
	if x.Secondary > 0 && x.Secondary <= 6 && x.Period-x.Secondary >= 3 {
		score += 1.5
	}
	switch {
	case score >= 8 || x.Period < 6:
		return "Choppy"
	case score >= 4 || speed >= 16:
		return "Textured"
	case count < 4:
		return ""
	default:
		return "Clean"
	}
}

// The buoy still determines size. Never create a surf call from grid
// heights alone. Keep the observed timestamp and official rip text intact.
func applySurface(now time.Time, base *SurfReport, x *nwsfc.SurfaceInputs) *SurfReport {
	if base == nil || base.HeightLabel == "" || x == nil || !x.Start.Equal(now.Truncate(30*time.Minute)) {
		return base
	}
	r := *base
	r.Surface = flaglerSurface(x)
	switch r.Surface {
	case "Blown out":
		r.Quality = SurfBlown
	case "Choppy":
		r.Quality = SurfChoppy
	case "Textured":
		r.Quality = SurfTextured
	case "Clean":
		// Preserve the stronger good and firing calls only when both agree.
		if base.Quality != SurfGood && base.Quality != SurfFiring {
			r.Quality = SurfCleanSmall
		}
	default:
		return base
	}
	r.ModelVersion = FlaglerSurface
	r.Line = surfPhrase(now, r.Quality, r.HeightLabel)
	return &r
}
