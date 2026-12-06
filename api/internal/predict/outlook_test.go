package predict

import (
	"testing"
	"time"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"github.com/donwb/beach/api/internal/models"
)

func ramp(id int64, accessID, status string) models.RampStatusWithSince {
	return models.RampStatusWithSince{
		RampStatus: models.RampStatus{ID: id, AccessID: accessID, AccessStatus: status},
	}
}

// testParams: one eager closer, one tough ramp, one mid-range flipper.
func testParams() Params {
	return Params{
		Version: paramsVersion,
		Default: toyDefault, HardOpenFt: toyHardOpen, HardCloseFt: toyHardClose,
		Ramps: map[string]RampParams{
			"NS-141": {ThresholdFt: 2.1, Accuracy: 0.71, NClosures: 121, CloseRate: 0.67, LeadMin: 120, LagMin: 80},
			"NS-106": {ThresholdFt: 3.25, Accuracy: 0.76, NClosures: 47, CloseRate: 0.26, LeadMin: 94, LagMin: 53},
			"DB-041": {ThresholdFt: 3.85, Accuracy: 0.61, NClosures: 78, CloseRate: 0.42, LeadMin: 112, LagMin: 86},
		},
	}
}

func TestFmtClock(t *testing.T) {
	assert.Equal(t, "1pm", fmtClock(et(1, 13, 0)))
	assert.Equal(t, "1:30pm", fmtClock(et(1, 13, 30)))
	assert.Equal(t, "11am", fmtClock(et(1, 11, 0)))
	assert.Equal(t, "12pm", fmtClock(et(1, 12, 0)))
	assert.Equal(t, "12:30am", fmtClock(et(1, 0, 30)))
}

func TestClockRange(t *testing.T) {
	assert.Equal(t, "1–4:30pm", clockRange(et(1, 13, 0), et(1, 16, 30)))
	assert.Equal(t, "11am–1:30pm", clockRange(et(1, 11, 0), et(1, 13, 30)))
	assert.Equal(t, "8–10:30am", clockRange(et(1, 8, 0), et(1, 10, 30)))
}

func TestRiskForPeak(t *testing.T) {
	rp := RampParams{ThresholdFt: 2.6, CloseRate: 0.2}
	assert.Equal(t, RiskLikely, riskForPeak(3.6, 0, rp, toyHardOpen, toyHardClose), "hard close rule")
	assert.Equal(t, RiskNone, riskForPeak(1.9, 0, rp, toyHardOpen, toyHardClose), "hard open rule")
	assert.Equal(t, RiskLikely, riskForPeak(3.0, 0, rp, toyHardOpen, toyHardClose), "above threshold band")
	assert.Equal(t, RiskPossible, riskForPeak(2.5, 0, rp, toyHardOpen, toyHardClose), "inside band")
	assert.Equal(t, RiskNone, riskForPeak(2.2, 0, rp, toyHardOpen, toyHardClose), "below band, low close rate")

	flipper := RampParams{ThresholdFt: 3.85, CloseRate: 0.42}
	assert.Equal(t, RiskPossible, riskForPeak(2.6, 0, flipper, toyHardOpen, toyHardClose), "mid-range flipper stays possible")
	assert.Equal(t, RiskNone, riskForPeak(2.2, 0, flipper, toyHardOpen, toyHardClose), "below action zone")

	// The wave shift moves the learnable band, never the hard cutoffs.
	assert.Equal(t, RiskPossible, riskForPeak(3.0, 0.5, rp, toyHardOpen, toyHardClose), "calm raise demotes likely to possible")
	assert.Equal(t, RiskNone, riskForPeak(2.5, 0.5, rp, toyHardOpen, toyHardClose), "calm raise silences the band call")
	assert.Equal(t, RiskPossible, riskForPeak(2.5, -0.4, rp, toyHardOpen, toyHardClose), "swell never raises to likely — the possible band widens instead")
	assert.Equal(t, RiskPossible, riskForPeak(2.0, -0.4, rp, 1.5, toyHardClose), "swell widens the possible band downward")
	assert.Equal(t, RiskLikely, riskForPeak(3.6, 0.8, rp, toyHardOpen, toyHardClose), "hard close is immune to calm")
	assert.Equal(t, RiskNone, riskForPeak(1.9, -0.8, rp, toyHardOpen, toyHardClose), "hard open is immune to swell")
	assert.Equal(t, RiskNone, riskForPeak(2.6, 0.5, flipper, toyHardOpen, toyHardClose), "calm raise lifts the mid-range floor too")
}

// A station on another height scale (a river gauge reads ~1.4 ft under the
// ocean station) must not have the fallback hard rules squash learned
// signals — the learned percentile cutoffs take over.
func TestRiskForPeakScalesToStation(t *testing.T) {
	rp := RampParams{ThresholdFt: 1.6, CloseRate: 0.6} // learned on a low-amplitude station
	// With learned cutoffs for that station, a 2.0 peak is decisively above
	// the threshold band → likely, even though the fallback rule for the
	// model station (≤ hardOpenFt → none) would have wrongly silenced it.
	assert.Equal(t, RiskLikely, riskForPeak(2.0, 0, rp, 1.2, 2.8))
	assert.Equal(t, RiskNone, riskForPeak(2.0, 0, rp, hardOpenFt, hardCloseFt), "the fallback scale alone would have silenced it")
	assert.Equal(t, RiskNone, riskForPeak(1.1, 0, rp, 1.2, 2.8), "below learned hard-open")
	assert.Equal(t, RiskLikely, riskForPeak(2.9, 0, rp, 1.2, 2.8), "above learned hard-close")
}

func TestTrainLearnsHardCutoffs(t *testing.T) {
	// 50 peaks spread 1.0..3.45 → P05 ≈ 1.1, P97 ≈ 3.35.
	var peaks []models.TidePrediction
	for i := 0; i < 50; i++ {
		peaks = append(peaks, h(et(1+i%28, 13, 0).Add(time.Duration(i)*time.Minute), 1.0+float64(i)*0.05))
	}
	params := Train(map[string][]models.StatusEvent{}, peaks, nil, nil, et(28, 0, 0), nil)
	assert.InDelta(t, 1.1, params.HardOpenFt, 0.11)
	assert.InDelta(t, 3.35, params.HardCloseFt, 0.11)
}

// A turtle-season midafternoon: 3.4 ft peak at 3:30 PM ET.
func afternoonScenario() (time.Time, []models.TidePrediction) {
	now := et(16, 10, 0) // 2026-06-16 10:00 ET
	low1, high1 := 0.4, 3.4
	low2, high2 := 0.5, 3.2
	preds := []models.TidePrediction{
		{Time: et(16, 3, 0), Type: "H", Height: &high2},
		{Time: et(16, 9, 10), Type: "L", Height: &low1},
		{Time: et(16, 15, 30), Type: "H", Height: &high1},
		{Time: et(16, 21, 45), Type: "L", Height: &low2},
		{Time: et(17, 4, 0), Type: "H", Height: &high2},
	}
	return now, preds
}

func TestBuildOutlookTurtleSeasonRisk(t *testing.T) {
	now, preds := afternoonScenario()
	ramps := []models.RampStatusWithSince{
		ramp(1, "NS-141", "OPEN"),
		ramp(2, "NS-106", "OPEN"),
		ramp(3, "DB-041", "OPEN"),
	}

	out := BuildOutlook(now, ramps, testParams(), preds, nil, nil, nil)

	assert.Equal(t, "turtle", out.Season)
	assert.Equal(t, "7pm", out.Schedule.ClosesLabel)
	require.NotNil(t, out.Tide.NextPeakFt)
	assert.InDelta(t, 3.4, *out.Tide.NextPeakFt, 0.001)
	require.Len(t, out.Ramps, 3)

	byID := map[string]RampOutlook{}
	for _, ro := range out.Ramps {
		byID[ro.AccessID] = ro
	}

	// 3.4 ft peak: eager closer far above threshold — likely. Close time =
	// peak 15:30 − 120m lead = 13:30; reopen = 15:30 + 80m lag ≈ 17:00.
	eager := byID["NS-141"]
	assert.Equal(t, RiskLikely, eager.Risk)
	assert.Equal(t, "High-tide closure possible around 1:30pm", eager.Headline)
	assert.Equal(t, "Often back open by 5pm once the tide drops", eager.Detail)
	assert.Equal(t, "tide closure possible ~1:30pm", eager.Short)
	assert.Equal(t, ReasonHighTide, eager.Reason)
	assert.Equal(t, "high", eager.Confidence)
	require.NotNil(t, eager.Window)
	// 120 lead + 45 pad before 15:30 → 12:45 floor → 12:30; 80 lag + 45
	// pad after → 17:35 ceil → 18:00.
	assert.Equal(t, et(16, 12, 30), eager.Window.Start.In(eastern))
	assert.Equal(t, "12:30–6pm", eager.Window.Label)

	// Beachway at 3.25+0.3 > 3.4 > 3.25-0.3 — inside the band, possible.
	tough := byID["NS-106"]
	assert.Equal(t, RiskPossible, tough.Risk)
	assert.Equal(t, "Could close around the 3:30pm high tide", tough.Headline)
	assert.Equal(t, "Depends on surf and sand · could just as well stay open", tough.Detail)
	assert.Equal(t, "could close on the ~3:30pm tide", tough.Short)
	assert.Equal(t, ReasonHighTide, tough.Reason)

	// DB-041: 3.4 < 3.85-0.3 but close_rate 0.42 in the action zone — possible.
	flipper := byID["DB-041"]
	assert.Equal(t, RiskPossible, flipper.Risk)
}

func TestBuildOutlookQuietDay(t *testing.T) {
	now := et(16, 10, 0)
	low, high := 0.3, 1.8
	preds := []models.TidePrediction{
		{Time: et(16, 9, 0), Type: "L", Height: &low},
		{Time: et(16, 15, 0), Type: "H", Height: &high},
		{Time: et(16, 21, 0), Type: "L", Height: &low},
	}

	out := BuildOutlook(now, []models.RampStatusWithSince{ramp(1, "NS-141", "OPEN")}, testParams(), preds, nil, nil, nil)
	ro := out.Ramps[0]
	assert.Equal(t, RiskScheduled, ro.Risk, "1.8 ft peak closes nothing, even the eager closer")
	assert.Equal(t, ReasonEndOfDay, ro.Reason, "with no tide story, the day's close is the next thing")
	assert.Equal(t, "Beach driving closes for the day around 7pm", ro.Headline)
	assert.Nil(t, ro.Window)
}

func TestBuildOutlookClosedNow(t *testing.T) {
	// Closed at 11:30 ET on the rising side of a 1pm peak.
	preds := []models.TidePrediction{
		{Time: et(16, 6, 50), Type: "L", Height: ptrF(0.2)},
		h(et(16, 13, 0), 3.0),
		{Time: et(16, 19, 10), Type: "L", Height: ptrF(0.2)},
	}
	closedRamp := ramp(1, "NS-141", "CLOSED FOR HIGH TIDE")
	since := et(16, 11, 30)
	closedRamp.StatusSince = &since

	out := BuildOutlook(et(16, 12, 0), []models.RampStatusWithSince{closedRamp}, testParams(), preds, nil, nil, nil)
	ro := out.Ramps[0]
	assert.Equal(t, RiskClosedNow, ro.Risk)
	assert.Equal(t, "Closed for high tide", ro.Headline)
	require.NotNil(t, ro.Reopen)
	// The high + NS-141's 80 min lag + reopenPad ≈ 2:50pm, rounded to the
	// half hour.
	assert.Equal(t, "often back open around 3pm", ro.Reopen.Label)

	// The same closure for a high 3.5h before the day's close won't lift
	// before the beach clears (lateHighReach).
	_, afternoon := afternoonScenario() // 15:30 peak, 7pm close
	late := et(16, 14, 0)
	closedRamp.StatusSince = &late
	out = BuildOutlook(et(16, 14, 30), []models.RampStatusWithSince{closedRamp}, testParams(), afternoon, nil, nil, nil)
	require.NotNil(t, out.Ramps[0].Reopen)
	assert.Equal(t, "may stay closed for the day", out.Ramps[0].Reopen.Label)
}

func TestBuildOutlookMetadataOverride(t *testing.T) {
	now, preds := afternoonScenario()
	r := ramp(1, "NS-141", "OPEN")
	override := 4.2 // operator says this ramp basically never closes
	r.ClosureHeightFt = &override

	out := BuildOutlook(now, []models.RampStatusWithSince{r}, testParams(), preds, nil, nil, nil)
	assert.Equal(t, RiskScheduled, out.Ramps[0].Risk, "operator override beats learned threshold")
	assert.Equal(t, ReasonEndOfDay, out.Ramps[0].Reason)
}

func TestBuildOutlookOffSeason(t *testing.T) {
	// 2026-12-16 10:00 ET — off-season, standard hours.
	now := time.Date(2026, 12, 16, 10, 0, 0, 0, eastern)
	low, high := 0.3, 1.8
	preds := []models.TidePrediction{
		{Time: now.Add(-2 * time.Hour), Type: "L", Height: &low},
		{Time: now.Add(3 * time.Hour), Type: "H", Height: &high},
	}

	out := BuildOutlook(now, []models.RampStatusWithSince{ramp(1, "NS-141", "OPEN")}, testParams(), preds, nil, nil, nil)
	assert.Equal(t, "standard", out.Season)
	require.NotNil(t, out.Schedule.ClosesAt)
	// Mid-December NSB sunset ~5:30 PM ET; schedule closes 15 min early and
	// the labels carry the approximate clock times.
	assert.Equal(t, 17, out.Schedule.ClosesAt.In(eastern).Hour())
	assert.Regexp(t, `^sunrise \(~\d{1,2}(:30)?am\)$`, out.Schedule.OpensLabel)
	assert.Regexp(t, `^~\d{1,2}(:30)?pm \(sunset \d{1,2}:\d{2}\)$`, out.Schedule.ClosesLabel)
	assert.Equal(t, ReasonEndOfDay, out.Ramps[0].Reason)
}

func TestReopenEstimateFallsBackToLowTide(t *testing.T) {
	// Closure logged on the falling side (feed lag): falling-limb estimator
	// declines, fallback = next low + 90 min.
	low, high := 0.4, 3.0
	preds := []models.TidePrediction{
		{Time: et(16, 9, 0), Type: "H", Height: &high},
		{Time: et(16, 15, 0), Type: "L", Height: &low},
		{Time: et(16, 21, 0), Type: "H", Height: &high},
	}
	closedAt := et(16, 10, 0) // after the high — falling side
	reopen := reopenEstimate(preds, closedAt, et(16, 10, 30))
	assert.Equal(t, et(16, 16, 30), reopen.In(eastern), "next low 15:00 + 90m")
}

// The clock moving past a predicted close time must change the story: the
// ramp is visibly still open, so the outlook stops quoting a time in the
// past, softens as the peak goes by, and finally clears.
func TestBuildOutlookDecaysAsClockPasses(t *testing.T) {
	_, preds := afternoonScenario()
	ramps := []models.RampStatusWithSince{ramp(1, "NS-141", "OPEN")}

	// Peak 15:30, NS-141 lead 120 / lag 80 → close ~13:30, lag ends 16:50.

	// Before the learned close time: the clock time is a fair thing to quote.
	ahead := BuildOutlook(et(16, 12, 0), ramps, testParams(), preds, nil, nil, nil).Ramps[0]
	assert.Equal(t, RiskLikely, ahead.Risk)
	assert.Equal(t, "High-tide closure possible around 1:30pm", ahead.Headline)
	assert.Equal(t, "tide closure possible ~1:30pm", ahead.Short)

	// Past it, still open: same risk, but no stale clock time in the copy.
	due := BuildOutlook(et(16, 14, 0), ramps, testParams(), preds, nil, nil, nil).Ramps[0]
	assert.Equal(t, RiskLikely, due.Risk, "a late closure is still a closure")
	assert.Equal(t, "High-tide closure possible any time now", due.Headline)
	assert.Equal(t, "Often back open by 5pm once the tide drops", due.Detail)
	assert.Equal(t, "tide closure possible soon", due.Short)

	// Past the peak: the ramp beat this tide, so likely softens to possible.
	falling := BuildOutlook(et(16, 16, 0), ramps, testParams(), preds, nil, nil, nil).Ramps[0]
	assert.Equal(t, RiskPossible, falling.Risk)
	assert.Equal(t, "Could still close while the tide drops", falling.Headline)
	assert.Equal(t, "tide closure still possible", falling.Short)

	// Past the learned lag (16:50) the peak stops counting, and the line
	// falls through to the next scheduled thing rather than going blank.
	done := BuildOutlook(et(16, 16, 55), ramps, testParams(), preds, nil, nil, nil).Ramps[0]
	assert.Equal(t, RiskScheduled, done.Risk)
	assert.Equal(t, ReasonEndOfDay, done.Reason)
	assert.Nil(t, done.Window)
}

// A "possible" peak still ahead keeps quoting the high-tide time — that
// time has not passed, so there is nothing stale about it.
func TestBuildOutlookPossibleKeepsPeakTimeUntilItPasses(t *testing.T) {
	_, preds := afternoonScenario()
	ramps := []models.RampStatusWithSince{ramp(2, "NS-106", "OPEN")}

	ahead := BuildOutlook(et(16, 14, 30), ramps, testParams(), preds, nil, nil, nil).Ramps[0]
	assert.Equal(t, RiskPossible, ahead.Risk)
	assert.Equal(t, "Could close around the 3:30pm high tide", ahead.Headline)

	// NS-106 lag is 53 min → the 15:30 peak stops counting at 16:23, and
	// the day's close becomes the next thing worth saying.
	past := BuildOutlook(et(16, 16, 30), ramps, testParams(), preds, nil, nil, nil).Ramps[0]
	assert.Equal(t, RiskScheduled, past.Risk)
	assert.Equal(t, ReasonEndOfDay, past.Reason)
}

// Every predicted closure has one of two causes, and the copy has to say
// which: the tide, or the driving day simply ending.
func TestBuildOutlookEndOfDay(t *testing.T) {
	// A quiet tide day in turtle season: with no tide risk to talk about,
	// the next thing that happens is the 7pm close.
	low, high := 0.3, 1.8
	preds := []models.TidePrediction{
		{Time: et(16, 9, 0), Type: "L", Height: &low},
		{Time: et(16, 15, 0), Type: "H", Height: &high},
		{Time: et(16, 21, 0), Type: "L", Height: &low},
	}
	ramps := []models.RampStatusWithSince{ramp(1, "NS-141", "OPEN")}

	ro := BuildOutlook(et(16, 17, 30), ramps, testParams(), preds, nil, nil, nil).Ramps[0]
	assert.Equal(t, RiskScheduled, ro.Risk)
	assert.Equal(t, ReasonEndOfDay, ro.Reason)
	assert.Equal(t, "Beach driving closes for the day around 7pm", ro.Headline)
	assert.Equal(t, "End of the driving day, not the tide · they often start clearing a bit early", ro.Detail)
	assert.Equal(t, "closes for the day ~7pm", ro.Short)
	assert.Nil(t, ro.Window, "the day's close is not a tide window")
}

// Off-season the day ends at sunset, and the copy says so.
func TestBuildOutlookEndOfDaySunset(t *testing.T) {
	// Mid-December NSB: driving ends ~5pm, so 4pm is inside the lead.
	now := time.Date(2026, 12, 16, 16, 0, 0, 0, eastern)
	low, high := 0.3, 1.8
	preds := []models.TidePrediction{
		{Time: now.Add(-3 * time.Hour), Type: "L", Height: &low},
		{Time: now.Add(4 * time.Hour), Type: "H", Height: &high},
	}

	ro := BuildOutlook(now, []models.RampStatusWithSince{ramp(1, "NS-141", "OPEN")}, testParams(), preds, nil, nil, nil).Ramps[0]
	assert.Equal(t, ReasonEndOfDay, ro.Reason)
	assert.Regexp(t, `^Beach driving closes around \d{1,2}(:30)?pm, ahead of the \d{1,2}:\d{2} sunset$`, ro.Headline)
	assert.Regexp(t, `^closes for the day ~\d{1,2}(:30)?pm$`, ro.Short)
}

// When the tide is about to close a ramp and the day is also winding down,
// the tide wins — it is the nearer and less certain of the two.
func TestBuildOutlookTideBeatsEndOfDay(t *testing.T) {
	// Turtle season, 5:30pm: the day is winding down, but a 3.4 ft peak
	// lands at 6pm.
	low, high := 0.4, 3.4
	preds := []models.TidePrediction{
		{Time: et(16, 12, 0), Type: "L", Height: &low},
		{Time: et(16, 18, 0), Type: "H", Height: &high},
		{Time: et(17, 0, 30), Type: "L", Height: &low},
	}

	ro := BuildOutlook(et(16, 17, 30), []models.RampStatusWithSince{ramp(1, "NS-141", "OPEN")}, testParams(), preds, nil, nil, nil).Ramps[0]
	assert.Equal(t, RiskLikely, ro.Risk)
	assert.Equal(t, ReasonHighTide, ro.Reason)
	assert.Equal(t, "High-tide closure possible any time now", ro.Headline)
	assert.Equal(t, "Might not reopen before the day's 7pm close", ro.Detail)
}

// Outside driving hours the line predicts the morning open — it is never a
// place to report what happened earlier. Overnight reuses closed_now so the
// reopen label carries the story to clients unchanged.
func TestBuildOutlookOvernightLooksForward(t *testing.T) {
	_, preds := afternoonScenario()
	ramps := []models.RampStatusWithSince{ramp(1, "NS-141", "CLOSED")}

	// 9pm, after the 7pm close: the schedule has rolled to tomorrow.
	night := BuildOutlook(et(16, 21, 0), ramps, testParams(), preds, nil, nil, nil).Ramps[0]
	assert.Equal(t, RiskClosedNow, night.Risk)
	assert.Equal(t, ReasonOvernight, night.Reason)
	assert.Equal(t, "Closed until morning", night.Headline)
	assert.Equal(t, "Beach driving opens around 8am, once ramps are cleared for turtles", night.Detail)
	require.NotNil(t, night.Reopen)
	assert.Equal(t, "opens around 8am", night.Reopen.Label)

	// Same story before the morning open.
	dawn := BuildOutlook(et(16, 6, 30), ramps, testParams(), preds, nil, nil, nil).Ramps[0]
	assert.Equal(t, ReasonOvernight, dawn.Reason)
	assert.Equal(t, "opens around 8am", dawn.Reopen.Label)
}

// The county clears the beach before the posted close, so the day's close is
// learned from history rather than taken from the posted hours.
func TestDayCloseOffsetIsLearned(t *testing.T) {
	// 12 ramp-days of a 6:30pm clear-out against the posted turtle 7pm.
	history := map[string][]models.StatusEvent{}
	for d := 1; d <= 12; d++ {
		history["NS-141"] = append(history["NS-141"],
			models.StatusEvent{AccessStatus: "OPEN", RecordedAt: et(d, 8, 0)},
			models.StatusEvent{AccessStatus: "CLOSED", RecordedAt: et(d, 18, 30)})
	}
	params := Train(history, nil, nil, nil, et(20, 0, 0), nil)
	assert.Equal(t, -30, params.DayCloseOffsetMin)

	// And the schedule honors it: the posted 7pm becomes a predicted 6:30pm.
	_, sched := buildSchedule(et(16, 12, 0), params)
	require.NotNil(t, sched.ClosesAt)
	assert.Equal(t, et(16, 18, 30), sched.ClosesAt.In(eastern))
	assert.Equal(t, "6:30pm", sched.ClosesLabel)

	// A wild offset can never drag the close somewhere absurd.
	assert.Equal(t, -maxDayCloseOffsetMin*time.Minute, Params{DayCloseOffsetMin: -600}.dayCloseOffset(et(16, 12, 0)))
}

// The current season's close comes from the trailing two weeks, not the
// pooled history: turtle-season 7pm cleared at 6:30 (and a spring that
// cleared 45 min early) must not drag the November close half an hour early
// (11/29/2026: "sunset (~4:30pm)" on a 5:28 sunset, county clearing at 5pm).
func TestDayCloseOffsetTracksRecentSeason(t *testing.T) {
	history := map[string][]models.StatusEvent{}
	clear := func(day time.Time, offset time.Duration) {
		_, posted, ok := postedHours(day)
		require.True(t, ok)
		history["NS-141"] = append(history["NS-141"],
			models.StatusEvent{AccessStatus: "OPEN", RecordedAt: posted.Add(-9 * time.Hour)},
			models.StatusEvent{AccessStatus: "CLOSED", RecordedAt: posted.Add(offset)})
	}
	for d := 1; d <= 5; d++ { // spring off-season, cleared 45 min early
		clear(time.Date(2026, 4, d, 12, 0, 0, 0, eastern), -45*time.Minute)
	}
	for d := 1; d <= 20; d++ { // turtle season, 6:30 against 7pm
		clear(et(d, 12, 0), -30*time.Minute)
	}
	for d := 7; d <= 19; d++ { // November, 13 min early
		clear(time.Date(2026, 11, d, 12, 0, 0, 0, eastern), -13*time.Minute)
	}
	params := Train(history, nil, nil, nil, time.Date(2026, 11, 20, 0, 0, 0, 0, eastern), nil)
	assert.Equal(t, map[string]int{"standard": -13}, params.DayCloseOffsetBySeason)
	assert.Equal(t, -30, params.DayCloseOffsetMin, "pooled fallback")

	// The schedule applies it, and the label carries the real sunset
	// beside the rounded close.
	now := time.Date(2026, 11, 29, 12, 0, 0, 0, eastern)
	_, posted, _ := postedHours(now)
	_, sched := buildSchedule(now, params)
	require.NotNil(t, sched.ClosesAt)
	assert.Equal(t, posted.Add(-13*time.Minute), *sched.ClosesAt)
	sunset := solarDay(now).sunset.In(eastern)
	assert.Equal(t, 17, sunset.Hour(), "late-November NSB sunset is in the 5 o'clock hour EST")
	assert.Equal(t, "~"+fmtClock(roundNearest30(*sched.ClosesAt))+" (sunset "+sunset.Format("3:04")+")", sched.ClosesLabel)

	// A season with no recent entry uses the pooled value.
	_, turtle := buildSchedule(et(16, 12, 0), params)
	assert.Equal(t, et(16, 18, 30), turtle.ClosesAt.In(eastern))

	// Too few recent days (one evening, many ramps) earns no override.
	_, ok := recentSeasonCloseOffset([]closeOffsetSample{
		{at: time.Date(2026, 11, 19, 17, 0, 0, 0, eastern), delta: -60},
		{at: time.Date(2026, 11, 19, 17, 0, 0, 0, eastern), delta: -60},
	}, time.Date(2026, 11, 20, 0, 0, 0, 0, eastern))
	assert.False(t, ok)
}

func TestClosesPhraseHedgesOnce(t *testing.T) {
	assert.Equal(t, "~5pm (sunset 5:28)", ClosesPhrase(Schedule{ClosesLabel: "~5pm (sunset 5:28)"}))
	assert.Equal(t, "around 6:30pm", ClosesPhrase(Schedule{ClosesLabel: "6:30pm"}))
}

// An evening high that peaks after the close still threatens the driving
// day — the county clears ahead of it — but only as "possible", with the
// window and quoted time anchored on the close, never the after-hours peak.
func TestBuildOutlookEveningPeak(t *testing.T) {
	// June: posted close 7pm, no learned offset in testParams.
	ramps := []models.RampStatusWithSince{ramp(1, "NS-141", "OPEN")}
	preds := []models.TidePrediction{h(et(16, 20, 30), 3.0)} // well over NS-141's 2.1 ft

	morning := BuildOutlook(et(16, 10, 0), ramps, testParams(), preds, nil, nil, nil).Ramps[0]
	assert.Equal(t, RiskPossible, morning.Risk, "an evening high is capped at possible, however big")
	assert.Equal(t, ReasonHighTide, morning.Reason)
	assert.Equal(t, "Could close early for the ~8:30pm high tide", morning.Headline)
	assert.Equal(t, "Possible from around 5pm · the county often clears ahead of an evening high", morning.Detail)
	assert.Equal(t, "may close ~5pm for the evening tide", morning.Short)
	require.NotNil(t, morning.Window)
	assert.Equal(t, et(16, 16, 0), morning.Window.Start, "a lead (+padding) before the close, not before the peak")
	assert.Equal(t, et(16, 19, 0), morning.Window.End)

	late := BuildOutlook(et(16, 17, 30), ramps, testParams(), preds, nil, nil, nil).Ramps[0]
	assert.Equal(t, RiskPossible, late.Risk)
	assert.Equal(t, "may close early for the evening tide", late.Short, "a quoted time already passed is never repeated")

	// Past eveningReach the day ends first: the close is the only story.
	beyond := []models.TidePrediction{h(et(16, 19, 0).Add(eveningReach), 3.0)}
	assert.Equal(t, RiskScheduled, BuildOutlook(et(16, 10, 0), ramps, testParams(), beyond, nil, nil, nil).Ramps[0].Risk)
}

// On a high-water morning the county holds a tide closure hours past the
// peak; the reopen estimate is floored at peak + surgeReopenLag instead of
// the falling-limb mirror (9/26/2026: said ~10am, reopened ~12:10).
func TestHighWaterReopen(t *testing.T) {
	water := []models.TidePrediction{
		{Time: et(16, 2, 50), Type: "L", Height: ptrF(0.2)},
		h(et(16, 9, 5), 3.8),
		{Time: et(16, 15, 20), Type: "L", Height: ptrF(1.0)},
	}
	closedAt := et(16, 8, 0)
	mirror := reopenEstimate(water, closedAt, et(16, 9, 45))
	require.False(t, mirror.IsZero())
	assert.True(t, mirror.Before(et(16, 10, 30)), "the mirror of an 8am posting around a 9:05 peak")

	high := &SurgeContext{AnomalyFt: 1.0}
	assert.Equal(t, et(16, 9, 5).Add(surgeReopenLag), highWaterReopen(mirror, water, closedAt, high))
	assert.Equal(t, mirror, highWaterReopen(mirror, water, closedAt, &SurgeContext{AnomalyFt: 0.5}), "ordinary water keeps the mirror")
	assert.Equal(t, mirror, highWaterReopen(mirror, water, closedAt, nil))

	// A later estimate than the floor is kept.
	late := et(16, 14, 0)
	assert.Equal(t, late, highWaterReopen(late, water, closedAt, high))
}

// High water stretches the evening reach: the county clears earlier ahead
// of a later high.
func TestServePeakInPlaySurge(t *testing.T) {
	closes := et(16, 18, 30)
	peak := h(closes.Add(2*time.Hour), 2.8) // 9/26: an 8:29pm high vs a 6:30 close
	assert.False(t, servePeakInPlay(peak, closes, 0))
	assert.True(t, servePeakInPlay(peak, closes, 1.0), "+1 ft buys another half hour")
	assert.False(t, servePeakInPlay(peak, closes, -1.0), "low water never shrinks the reach")
}

// Before the open, a high tide around it that may hold the ramp shut past
// the open says so — the open first, then the tide, with a hedged reopen.
func TestBuildOutlookOpenLate(t *testing.T) {
	ramps := []models.RampStatusWithSince{ramp(1, "NS-141", "CLOSED")}
	preds := []models.TidePrediction{
		{Time: et(16, 2, 0), Type: "L", Height: ptrF(0.1)},
		h(et(16, 8, 30), 3.0), // NS-141 closes ~2h ahead of a high: already shut at the 8am open; high + openLateMinLag
		{Time: et(16, 14, 40), Type: "L", Height: ptrF(0.3)},
	}
	ro := BuildOutlook(et(16, 6, 30), ramps, testParams(), preds, nil, nil, nil).Ramps[0]
	assert.Equal(t, RiskClosedNow, ro.Risk, "closed right now is a fact")
	assert.Equal(t, ReasonOvernight, ro.Reason)
	assert.Equal(t, "Closed until morning", ro.Headline)
	assert.Equal(t, "Opens around 8am, but the ~8:30am high tide could keep it closed until ~11:30am", ro.Detail)
	require.NotNil(t, ro.Reopen)
	assert.Equal(t, "may open late, ~11:30am, for the tide", ro.Reopen.Label)

	// The city line hedges the open too — never "every ramp reopens around 8am".
	two := []models.RampStatusWithSince{ramp(1, "NS-141", "CLOSED"), ramp(2, "NS-106", "CLOSED")}
	for i := range two {
		two[i].City = "NEW SMYRNA BEACH"
	}
	out := BuildOutlook(et(16, 6, 30), two, testParams(), preds, nil, nil, nil)
	require.Len(t, out.Cities, 1)
	assert.Equal(t, "Opens around 8am, but the high tide could keep any of them closed past it", out.Cities[0].Detail)

	// A high just before the open: the county holds the ramp a while once
	// it is on the beach, so the quote is at least open + openHoldFloor —
	// here later than the high + openLateMinLag.
	before := []models.TidePrediction{h(et(16, 7, 10), 3.0), {Time: et(16, 13, 20), Type: "L", Height: ptrF(0.3)}}
	pre := BuildOutlook(et(16, 6, 30), ramps, testParams(), before, nil, nil, nil).Ramps[0]
	require.NotNil(t, pre.Reopen)
	assert.Equal(t, "may open late, ~"+fmtClock(roundNearest30(et(16, 8, 0).Add(openHoldFloor)))+", for the tide", pre.Reopen.Label)

	// A high well before the open is gone by then: plain open copy.
	early := []models.TidePrediction{h(et(16, 4, 0), 3.0), {Time: et(16, 10, 10), Type: "L", Height: ptrF(0.3)}}
	plain := BuildOutlook(et(16, 3, 0), ramps, testParams(), early, nil, nil, nil).Ramps[0]
	assert.Equal(t, "Beach driving opens around 8am, once ramps are cleared for turtles", plain.Detail)
}

// A closure the county posts at the open is quoted like the pre-open
// warning for the same high (openLateUntil), whichever side of the open the
// high falls on — not the low tide + 90 min fallback.
func TestPostedAtOpenReopen(t *testing.T) {
	water := []models.TidePrediction{h(et(16, 7, 10), 3.0), {Time: et(16, 13, 20), Type: "L", Height: ptrF(0.3)}}
	opens := et(16, 8, 0)
	fallback := et(16, 15, 20)
	rp := RampParams{LagMin: 120}
	assert.Equal(t, opens.Add(openHoldFloor), postedAtOpenReopen(fallback, water, et(16, 8, 2), opens, rp), "high before the open: the hold floor")
	assert.Equal(t, fallback, postedAtOpenReopen(fallback, water, et(16, 11, 0), opens, rp), "mid-day postings keep their estimate")
	rising := []models.TidePrediction{h(et(16, 9, 5), 3.0)}
	assert.Equal(t, et(16, 9, 5).Add(openLateMinLag), postedAtOpenReopen(fallback, rising, et(16, 8, 2), opens, rp), "high after the open: high + the minimum lag")
	slow := RampParams{LagMin: 200}
	assert.Equal(t, et(16, 9, 5).Add(200*time.Minute), postedAtOpenReopen(fallback, rising, et(16, 8, 2), opens, slow), "a ramp's own longer lag wins")
	assert.Equal(t, fallback, postedAtOpenReopen(fallback, nil, et(16, 8, 2), opens, rp), "no high near it: nothing to hang a time on")
}

// A "likely" high holds the open from hours out — the county posts the
// closure at the open, not a lead before the peak. A "possible" high keeps
// the lead rule.
func TestBuildOutlookOpenLateLikelyReach(t *testing.T) {
	preds := []models.TidePrediction{
		{Time: et(16, 4, 10), Type: "L", Height: ptrF(0.1)},
		h(et(16, 10, 30), 3.0), // 2.5h after the 8am open
		{Time: et(16, 16, 45), Type: "L", Height: ptrF(0.3)},
	}
	likely := BuildOutlook(et(16, 6, 30), []models.RampStatusWithSince{ramp(1, "NS-141", "CLOSED")}, testParams(), preds, nil, nil, nil).Ramps[0]
	require.NotNil(t, likely.openLate, "NS-141 (2.1 ft) is likely at 3.0 ft: the open may be held")
	assert.Equal(t, "Opens around 8am, but the ~10:30am high tide could keep it closed until ~1:30pm", likely.Detail)

	possible := BuildOutlook(et(16, 6, 30), []models.RampStatusWithSince{ramp(2, "NS-106", "CLOSED")}, testParams(), preds, nil, nil, nil).Ramps[0]
	assert.Nil(t, possible.openLate, "NS-106 (3.25 ft) is only possible, and its lead starts after the open")

	far := []models.TidePrediction{h(et(16, 11, 0), 3.0), {Time: et(16, 17, 15), Type: "L", Height: ptrF(0.3)}}
	assert.Nil(t, BuildOutlook(et(16, 6, 30), []models.RampStatusWithSince{ramp(1, "NS-141", "CLOSED")}, testParams(), far, nil, nil, nil).Ramps[0].openLate,
		"past likelyHoldReach the open goes ahead")
}

// A hold resting on the water alone (the day's high is hours off) blames
// the water, not that high, and quotes no reopen time — 10/19–10/21/2026
// served "the ~4pm high tide could keep it closed until ~6pm" at dawn.
func TestOpenLateWaterText(t *testing.T) {
	opens, closes := et(19, 8, 0), et(19, 18, 30)
	sched := Schedule{OpensAt: &opens, ClosesAt: &closes}
	d, r := openLateWaterText("turtle", sched, et(19, 13, 0))
	assert.Equal(t, "Opens around 8am, but high water could keep it closed", d)
	assert.Equal(t, "may open late for high water", r.Label)

	d, r = openLateWaterText("off", sched, closes.Add(time.Minute))
	assert.Equal(t, "Opens at sunrise, around 8am, but high water could keep it closed for the day", d)
	assert.Equal(t, "may stay closed for the day", r.Label)
}

func TestHeldAtOpen(t *testing.T) {
	opens := et(16, 8, 0)
	rp := RampParams{LeadMin: 90}
	tests := []struct {
		name string
		peak time.Time
		risk string
		want bool
	}{
		{"high two hours before the open is gone", et(16, 6, 0), RiskLikely, false},
		{"high an hour before the open still holds it", et(16, 7, 0), RiskPossible, true},
		{"high at the cutoff", et(16, 6, 20), RiskPossible, true},
		{"possible, lead starts before the open", et(16, 9, 15), RiskPossible, true},
		{"possible, lead starts after the open", et(16, 9, 45), RiskPossible, false},
		{"likely, 2h45 out", et(16, 10, 45), RiskLikely, true},
		{"likely, past the reach", et(16, 11, 0), RiskLikely, false},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			assert.Equal(t, tt.want, heldAtOpen(h(tt.peak, 3.0), tt.risk, rp, opens))
		})
	}
}

func TestHighWaterAndStormWater(t *testing.T) {
	seas := func(ft float64) *models.WaveSample { return &models.WaveSample{HeightFt: ft} }
	assert.False(t, highWaterHold(nil))
	assert.False(t, highWaterHold(&SurgeContext{AnomalyFt: 0.79}))
	assert.True(t, highWaterHold(&SurgeContext{AnomalyFt: 0.8}))

	tests := []struct {
		name  string
		surge *SurgeContext
		wave  *models.WaveSample
		want  bool
	}{
		{"no gauge", nil, seas(7), false},
		{"10/25: +1.4 ft", &SurgeContext{AnomalyFt: 1.41}, nil, true},
		{"10/28: +1.0 ft, 5.6 ft seas", &SurgeContext{AnomalyFt: 0.97}, seas(5.6), true},
		{"9/25: +1.18 ft, 4.9 ft seas — most ramps reopened", &SurgeContext{AnomalyFt: 1.18}, seas(4.9), false},
		{"high water, no buoy", &SurgeContext{AnomalyFt: 1.0}, nil, false},
		{"big seas, ordinary water", &SurgeContext{AnomalyFt: 0.3}, seas(6.5), false},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			assert.Equal(t, tt.want, stormWater(tt.surge, tt.wave))
		})
	}
}

// Reopen quotes for a ramp closed right now.
func TestServedReopen(t *testing.T) {
	_, sched := buildSchedule(et(16, 6, 0), testParams()) // 8am–7pm
	rp := testParams().Ramps["NS-106"]                    // lag 53
	water := []models.TidePrediction{
		{Time: et(16, 6, 50), Type: "L", Height: ptrF(0.2)},
		h(et(16, 13, 0), 3.0),
		{Time: et(16, 19, 10), Type: "L", Height: ptrF(0.2)},
	}

	t.Run("midday closure ahead of the high: peak + lag + pad", func(t *testing.T) {
		mirror := reopenEstimate(water, et(16, 11, 0), et(16, 11, 20))
		require.True(t, mirror.After(et(16, 14, 45)), "the mirror sits ~2h past the peak")
		got := servedReopen(water, et(16, 11, 0), et(16, 11, 20), nil, false, sched, rp)
		assert.Equal(t, et(16, 13, 0).Add(53*time.Minute+reopenPad), got)
	})
	t.Run("a lag quote the clock has passed falls back to the mirror", func(t *testing.T) {
		got := servedReopen(water, et(16, 11, 0), et(16, 14, 40), nil, false, sched, rp)
		assert.Equal(t, reopenEstimate(water, et(16, 11, 0), et(16, 14, 40)), got)
	})
	t.Run("closure at the open: the pre-open quote, not the mirror", func(t *testing.T) {
		morning := []models.TidePrediction{
			{Time: et(16, 3, 50), Type: "L", Height: ptrF(0.2)},
			h(et(16, 10, 0), 3.0),
			{Time: et(16, 16, 10), Type: "L", Height: ptrF(0.2)},
		}
		got := servedReopen(morning, et(16, 8, 2), et(16, 8, 22), nil, false, sched, rp)
		assert.Equal(t, et(16, 10, 0).Add(openLateMinLag), got)
		assert.Equal(t, openLateUntil(morning[1], rp, *sched.OpensAt), got, "the number the pre-open warning quoted")
	})
	t.Run("a high inside lateHighReach of the close: for the day", func(t *testing.T) {
		evening := []models.TidePrediction{
			{Time: et(16, 9, 50), Type: "L", Height: ptrF(0.2)},
			h(et(16, 16, 0), 3.0),
			{Time: et(16, 22, 10), Type: "L", Height: ptrF(0.2)},
		}
		got := servedReopen(evening, et(16, 14, 30), et(16, 14, 50), nil, false, sched, rp)
		assert.True(t, got.After(*sched.ClosesAt), "3h before the 7pm close: it runs to the close")
		earlier := []models.TidePrediction{
			{Time: et(16, 8, 50), Type: "L", Height: ptrF(0.2)},
			h(et(16, 15, 0), 3.0),
			{Time: et(16, 21, 10), Type: "L", Height: ptrF(0.2)},
		}
		got = servedReopen(earlier, et(16, 13, 30), et(16, 13, 50), nil, false, sched, rp)
		assert.Equal(t, et(16, 15, 0).Add(53*time.Minute+reopenPad), got, "4h before it: a time")
	})
	t.Run("storm water: for the day", func(t *testing.T) {
		got := servedReopen(water, et(16, 11, 0), et(16, 11, 20), &SurgeContext{AnomalyFt: 1.3}, true, sched, rp)
		assert.True(t, got.After(*sched.ClosesAt))
		_, detail, r := closedNowText(got, sched)
		assert.Equal(t, "may stay closed for the day", r.Label)
		assert.Contains(t, detail, "may stay closed for the day")
	})
	t.Run("no high anywhere near the closure: for the day", func(t *testing.T) {
		// 10/19 shape: posted at the open, the overnight high long gone and
		// the next one late afternoon.
		far := []models.TidePrediction{
			h(et(16, 3, 30), 3.0),
			{Time: et(16, 9, 45), Type: "L", Height: ptrF(0.4)},
			h(et(16, 16, 10), 2.9),
		}
		got := servedReopen(far, et(16, 8, 0), et(16, 8, 20), nil, false, sched, rp)
		assert.True(t, got.After(*sched.ClosesAt), "low tide + 90 min would have said ~11:15am")
	})
}

// The evening reach runs to at least 8pm ET: off-season the beach clears at
// a ~5pm sunset, and the county still closes ahead of a 7–8pm high.
func TestServePeakInPlayClockFloor(t *testing.T) {
	novClose := time.Date(2026, 11, 8, 16, 50, 0, 0, eastern)
	at := func(h, m int) models.TidePrediction {
		return models.TidePrediction{Time: time.Date(2026, 11, 8, h, m, 0, 0, eastern), Type: "H", Height: ptrF(2.2)}
	}
	assert.True(t, servePeakInPlay(at(19, 48), novClose, 0), "11/9: 10 of 21 ramps closed for a 7:48pm high")
	assert.False(t, servePeakInPlay(at(20, 27), novClose, 0), "11/10: an 8:27pm high closed none")

	// Turtle season is unchanged: the 6:30 close + eveningReach is 8:05pm.
	assert.True(t, servePeakInPlay(h(et(16, 20, 4), 2.8), et(16, 18, 30), 0))
	assert.False(t, servePeakInPlay(h(et(16, 20, 6), 2.8), et(16, 18, 30), 0))
}
