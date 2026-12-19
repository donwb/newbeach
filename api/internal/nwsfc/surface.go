package nwsfc

import (
	"context"
	"time"

	"golang.org/x/sync/errgroup"
)

// SurfaceInputs describe the current half hour and the six preceding ones,
// all from a single pair of forecast grids. No later observations are used.
type SurfaceInputs struct {
	Start         time.Time       `json:"start"`
	LandUpdated   time.Time       `json:"land_updated"`
	MarineUpdated time.Time       `json:"marine_updated"`
	Wind          SurfaceWind     `json:"wind"`
	Gust          float64         `json:"gust_mph"`
	History       [6]*SurfaceWind `json:"previous"`
	Height        float64         `json:"height_ft"`
	Period        float64         `json:"period_s"`
	Secondary     float64         `json:"secondary_s,omitempty"`
}

type SurfaceWind struct {
	Speed     float64 `json:"mph"`
	Direction float64 `json:"degrees"`
}

type surfaceGrids struct {
	land, sea *gridpointResponse
	fetched   time.Time
}

// Surface uses a separate, shorter cache than the weekend outlook. Bound
// the total time of both parallel requests even if NWS is unavailable.
func (c *Client) Surface(ctx context.Context, now time.Time) *SurfaceInputs {
	grids, err := c.surfaceCache.get(ctx, c.now, "surface", func(ctx context.Context) (*surfaceGrids, error) {
		ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
		defer cancel()
		var pair surfaceGrids
		g, ctx := errgroup.WithContext(ctx)
		g.Go(func() error { var e error; pair.land, e = c.fetchGridpoint(ctx, c.landGrid); return e })
		g.Go(func() error { var e error; pair.sea, e = c.fetchGridpoint(ctx, c.marineGrid); return e })
		if err := g.Wait(); err != nil {
			return nil, err
		}
		pair.fetched = c.now()
		return &pair, nil
	})
	if err != nil || c.now().Sub(grids.fetched) > 45*time.Minute {
		return nil
	}
	return grids.inputs(now)
}

const halfHour = 30 * time.Minute

// Require the correct units and full coverage. Rounding a partial block
// out to an hour could silently bridge an input gap.
func (s valuedSeries) covering(start time.Time, unit string, limit float64) (float64, bool) {
	if s.UOM != unit {
		return 0, false
	}
	for _, p := range s.Values {
		begin, dur, err := expandValidTime(p.ValidTime)
		if err != nil || begin.After(start) || begin.Add(dur).Before(start.Add(halfHour)) {
			continue
		}
		if p.Value == nil || *p.Value < 0 || *p.Value > limit {
			return 0, false
		}
		return *p.Value, true
	}
	return 0, false
}

func (g *surfaceGrids) inputs(now time.Time) *SurfaceInputs {
	land, sea := g.land.Properties, g.sea.Properties
	start := now.Truncate(halfHour)
	x := SurfaceInputs{Start: start}
	x.LandUpdated, _ = time.Parse(time.RFC3339, land.UpdateTime)
	x.MarineUpdated, _ = time.Parse(time.RFC3339, sea.UpdateTime)
	for _, t := range []time.Time{x.LandUpdated, x.MarineUpdated} {
		if t.After(now) || now.Sub(t) > 12*time.Hour {
			return nil
		}
	}
	windAt := func(t time.Time) *SurfaceWind {
		speed, ok := land.WindSpeed.covering(t, "wmoUnit:km_h-1", 400)
		dir, known := land.WindDirection.covering(t, "wmoUnit:degree_(angle)", 360)
		if !ok || !known {
			return nil
		}
		return &SurfaceWind{Speed: speed / 1.609344, Direction: dir}
	}
	wind := windAt(start)
	gust, ok := land.WindGust.covering(start, "wmoUnit:km_h-1", 500)
	height, hasHeight := sea.WaveHeight.covering(start, "wmoUnit:m", 40)
	period, hasPeriod := sea.WavePeriod.covering(start, "nwsUnit:s", 40)
	if wind == nil || !ok || !hasHeight || !hasPeriod {
		return nil
	}
	x.Wind, x.Gust, x.Height, x.Period = *wind, gust/1.609344, height/.3048, period
	x.Secondary, _ = sea.WavePeriod2.covering(start, "nwsUnit:s", 40)
	for i := range x.History {
		x.History[i] = windAt(start.Add(-time.Duration(i+1) * halfHour))
	}
	return &x
}
