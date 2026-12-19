package predict

import (
	"testing"
	"time"

	"github.com/donwb/beach/api/internal/nwsfc"
	"github.com/stretchr/testify/require"
)

func TestFlaglerSurface(t *testing.T) {
	now := time.Date(2026, 12, 19, 12, 51, 0, 0, time.UTC)
	at := now.Add(-time.Hour)
	baseline := &SurfReport{Quality: SurfCleanSmall, Line: "old", HeightLabel: "waist-high", RipRisk: "High", ObservedAt: &at}
	for _, tc := range []struct {
		name                                string
		speed, dir, gust, period, secondary float64
		prior                               *nwsfc.SurfaceWind
		want                                string
	}{
		{"morning", 9.206235584, 320, 16.11091227, 12, 0, nil, SurfTextured},
		{"strong", 15, 65, 21, 9, 0, nil, SurfBlown},
		{"chop", 10, 65, 15, 9, 0, nil, SurfChoppy},
		{"short period", 1, 245, 2, 5, 0, nil, SurfChoppy},
		{"mixed", 7, 65, 9, 10, 5, nil, SurfChoppy},
		{"residual", 2, 245, 4, 10, 0, &nwsfc.SurfaceWind{Speed: 15, Direction: 65}, SurfChoppy},
		{"clean", 2, 245, 4, 10, 0, &nwsfc.SurfaceWind{Speed: 2, Direction: 245}, SurfCleanSmall},
		{"limited history", 2, 245, 4, 10, 0, nil, ""},
	} {
		t.Run(tc.name, func(t *testing.T) {
			x := &nwsfc.SurfaceInputs{Start: now.Truncate(30 * time.Minute), Height: 3, Period: tc.period, Secondary: tc.secondary, Wind: nwsfc.SurfaceWind{Speed: tc.speed, Direction: tc.dir}, Gust: tc.gust}
			for i := range x.History {
				x.History[i] = tc.prior
			}
			got := applySurface(now, baseline, x)
			require.Equal(t, "old", baseline.Line)
			if tc.want == "" {
				require.Same(t, baseline, got)
				return
			}
			require.Equal(t, FlaglerSurface, got.ModelVersion)
			require.Equal(t, tc.want, got.Quality)
			require.Equal(t, "High", got.RipRisk)
			require.Equal(t, baseline.HeightLabel, got.HeightLabel)
			require.Equal(t, baseline.ObservedAt, got.ObservedAt)
			require.NotEmpty(t, got.Line)
			require.Same(t, baseline, applySurface(now.Add(time.Hour), baseline, x))
			require.Nil(t, applySurface(now, nil, x))
			flat := &SurfReport{Quality: SurfFlat}
			require.Same(t, flat, applySurface(now, flat, x))
		})
	}
}
