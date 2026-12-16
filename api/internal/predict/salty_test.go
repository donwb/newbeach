package predict

import (
	"testing"
	"time"
	"unicode/utf8"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"github.com/donwb/beach/api/internal/models"
	"github.com/donwb/beach/api/internal/weather"
)

func TestSaltyRotation(t *testing.T) {
	// A Saturday before the spring clock change, to exercise both DST and
	// the weekly rotation that matters for the Orlando lines.
	start := time.Date(2026, 3, 7, 8, 0, 0, 0, eastern)
	for _, pools := range []map[string][]string{boardPools, surfPools} {
		for key, pool := range pools {
			require.Len(t, pool, 5, key)
			for _, step := range []int{1, 7} {
				seen := map[string]bool{}
				for i := 0; i < len(pool); i++ {
					now := start.AddDate(0, 0, i*step)
					line := saltyLine(now, key, pool)
					assert.NotEmpty(t, line)
					assert.Equal(t, line, saltyLine(now.UTC().Add(2*time.Hour), key, pool))
					assert.NotEqual(t, line, saltyLine(now.Add(5*time.Hour), key, pool))
					seen[line] = true
				}
				assert.Len(t, seen, len(pool), key)
			}
		}
	}
	for _, pool := range boardPools {
		for _, line := range pool {
			assert.LessOrEqual(t, utf8.RuneCountInString(line), 40, line)
		}
	}
}

func TestSaltyBoard(t *testing.T) {
	nsb := "NEW SMYRNA BEACH"
	monday := time.Date(2026, 6, 1, 14, 0, 0, 0, eastern)
	saturday := time.Date(2026, 6, 6, 9, 0, 0, 0, eastern)
	calm := 5.0
	for _, tt := range []struct {
		name, city, state, status string
		at                        time.Time
		cond                      *weather.Conditions
		want                      string
	}{
		{"ordinary", "PONCE INLET", CityStateAllOpen, "OPEN", monday, nil, "open"},
		{"local", nsb, CityStateAllOpen, "OPEN", monday.AddDate(0, 0, 2), nil, "nsb"},
		{"weekend", nsb, CityStateAllOpen, "OPEN", saturday, nil, "saturday"},
		{"soft sand", nsb, CityStateSomeClosed, "4X4 ONLY", monday, nil, "4X4 ONLY"},
		{"full", nsb, CityStateSomeClosed, "CLOSED - AT CAPACITY", monday, nil, "CLOSED - AT CAPACITY"},
		{"tide", nsb, CityStateSomeClosed, tideClosedStatus, monday, nil, tideClosedStatus},
		{"turtles", nsb, CityStateOvernight, turtleClearedStatus, monday.Add(6 * time.Hour), nil, turtleClearedStatus},
		{"night", nsb, CityStateOvernight, "CLOSED", monday.Add(6 * time.Hour), nil, "night"},
		{"night outside NSB", "ORMOND BEACH", CityStateOvernight, "CLOSED", monday.Add(6 * time.Hour), nil, "afterhours"},
		{"no Flagler in morning", nsb, CityStateOvernight, "CLOSED", monday.Add(-8 * time.Hour), nil, ""},
		{"unknown closure", nsb, CityStateSomeClosed, "CLOSED", monday, nil, ""},
		{"hoodies", nsb, CityStateAllOpen, "OPEN", monday, &weather.Conditions{Temperature: 68}, "cool"},
		{"heat", nsb, CityStateAllOpen, "OPEN", monday, &weather.Conditions{Temperature: 95}, "hot"},
		{"storm", nsb, CityStateAllOpen, "OPEN", monday, &weather.Conditions{Description: "Thunderstorms and Rain", Temperature: 95}, "storms"},
		{"sun", nsb, CityStateAllOpen, "OPEN", monday, &weather.Conditions{Description: "Fair", Temperature: 79, WindSpeedMph: &calm}, "perfect"},
	} {
		t.Run(tt.name, func(t *testing.T) {
			cv := CityVerdict{City: tt.city, State: tt.state, Headline: "facts", Detail: "timing"}
			out := Outlook{GeneratedAt: tt.at.UTC(), Cities: []CityVerdict{cv}}
			ramps := []models.RampStatusWithSince{cityRamp(1, "A", tt.status, tt.city, nil)}
			addBoardAsides(&out, ramps, nil, tt.cond)
			got := out.Cities[0]
			if tt.want == "" {
				assert.Empty(t, got.Aside)
			} else {
				assert.Contains(t, boardPools[tt.want], got.Aside)
			}
			got.Aside = ""
			assert.Equal(t, cv, got)
		})
	}
}

func TestSaltyReopenAndWarnings(t *testing.T) {
	now := et(1, 14, 0)
	cv := CityVerdict{City: "PONCE INLET", State: CityStateAllOpen}
	ramps := []models.RampStatusWithSince{cityRamp(1, "A", "OPEN", cv.City, nil)}
	events := map[string][]models.StatusEvent{"A": {
		{AccessStatus: tideClosedStatus, RecordedAt: now.Add(-2 * time.Hour)},
		{AccessStatus: "OPEN", RecordedAt: now.Add(-15 * time.Minute)},
	}}
	assert.Equal(t, "reopened", boardVoiceKey(now, cv, ramps, events, nil, nil))
	assert.False(t, recentlyReopened(now.Add(time.Hour), events["A"]))
	events["A"][0].AccessStatus = "CLOSED"
	assert.False(t, recentlyReopened(now, events["A"]))
	risk := []RampOutlook{{City: cv.City, Reason: ReasonHighTide, Risk: "possible"}}
	assert.Empty(t, boardVoiceKey(now, cv, ramps, events, risk, nil))
	cv.State = CityStateSomeClosed
	ramps[0].AccessStatus = "4X4 ONLY"
	ramps = append(ramps, cityRamp(2, "B", tideClosedStatus, cv.City, nil))
	assert.Empty(t, boardVoiceKey(now, cv, ramps, events, nil, nil))
}

func TestSaltyWeekend(t *testing.T) {
	days := []WeekendDay{{Weekday: "Saturday", Verdict: VerdictGreat}, {Weekday: "Sunday", Verdict: VerdictGreat}}
	seen := map[string]bool{}
	for i := 0; i < 5; i++ {
		line := weekendHeadline(et(1+7*i, 9, 0), days)
		assert.Contains(t, greatWeekendLines, line)
		seen[line] = true
	}
	assert.Len(t, seen, 5)
	days[1].Verdict = VerdictTough
	assert.Contains(t, weekendHeadline(et(1, 9, 0), days), "Sunday looks rough")
}
