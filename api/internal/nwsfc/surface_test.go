package nwsfc

import (
	"github.com/stretchr/testify/require"
	"testing"
	"time"
)

func TestSurfaceCoverage(t *testing.T) {
	now := time.Date(2026, 12, 19, 12, 51, 0, 0, time.UTC)
	pair := surfaceGrids{land: &gridpointResponse{}, sea: &gridpointResponse{}}
	l, s := &pair.land.Properties, &pair.sea.Properties
	l.UpdateTime = now.Add(-time.Hour).Format(time.RFC3339)
	s.UpdateTime = l.UpdateTime
	block := func(v float64, uom string) valuedSeries {
		return valuedSeries{UOM: uom, Values: []valuedPoint{{ValidTime: "2026-12-19T10:00:00Z/PT3H", Value: &v}}}
	}
	l.WindSpeed = block(16.09344, "wmoUnit:km_h-1")
	l.WindDirection = block(320, "wmoUnit:degree_(angle)")
	l.WindGust = block(18, "wmoUnit:km_h-1")
	s.WaveHeight = block(.9144, "wmoUnit:m")
	s.WavePeriod = block(9, "nwsUnit:s")
	x := pair.inputs(now)
	require.NotNil(t, x)
	require.InDelta(t, 10, x.Wind.Speed, .0001)
	require.InDelta(t, 3, x.Height, .0001)
	require.NotNil(t, x.History[4])
	require.Nil(t, x.History[5])
	require.Nil(t, pair.inputs(now.Add(10*time.Minute)))
	s.UpdateTime = now.Add(-13 * time.Hour).Format(time.RFC3339)
	require.Nil(t, pair.inputs(now))
	s.UpdateTime = l.UpdateTime
	l.WindGust.UOM = "unknown"
	require.Nil(t, pair.inputs(now))
	l.WindGust = block(18, "wmoUnit:km_h-1")
	l.WindGust.Values[0].ValidTime = "2026-12-19T12:30:00Z/PT29M"
	require.Nil(t, pair.inputs(now))
}
