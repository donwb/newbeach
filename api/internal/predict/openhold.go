package predict

import (
	"math"
	"sort"
	"time"

	"github.com/donwb/beach/api/internal/models"
)

// The pre-open "possible" gate (2026-12-06). A "possible" high around the
// morning open draws "could keep it closed until ~X" — worth saying in fall
// and winter, when such a high held the ramp shut on 73–79% of flagged
// ramp-mornings, and noise in summer, when it held 17 of 264 (6%). Why the
// seasons differ isn't modeled (a wider summer beach? the 8am turtle-season
// open?), so rather than hard-code months the trainer measures what the
// county has been doing: over the trailing openHoldWindowDays, the share of
// ramp-mornings with a "possible" high in the hold window that stood
// tide-closed 20 minutes after the open. Below openHoldMinRate the warning
// is dropped for "possible" highs; "likely" highs and high-water mornings
// are untouched. Walk-forward May–Dec 2026, 27 ramps: warnings 1256 → 1037
// for 9 fewer held mornings caught (778 → 769 of 913), precision 0.62 →
// 0.74, summer 0.27 → 0.43. A 30- or 45-day window kept 36 more false
// summer flags, 60 days 81; a 0.15 or 0.35 bar changed little. Fewer than
// openHoldMinSamples such mornings in the window says nothing, and the
// warning fires as before.
const (
	openHoldWindowDays = 21
	openHoldMinRate    = 0.25
	openHoldMinSamples = 20
)

// OpenHoldParams is how often a "possible" high around the morning open has
// actually held a ramp shut at it lately, county-wide: PossibleRate over
// NSamples flagged ramp-mornings in the trailing WindowDays.
type OpenHoldParams struct {
	PossibleRate float64 `json:"possible_rate"`
	NSamples     int     `json:"n_samples"`
	WindowDays   int     `json:"window_days"`
}

// statusAt is a ramp's status (and since when) at t, from its ascending
// history.
func statusAt(events []models.StatusEvent, t time.Time) (string, time.Time, bool) {
	i := sort.Search(len(events), func(i int) bool { return events[i].RecordedAt.After(t) })
	if i == 0 {
		return "", time.Time{}, false
	}
	return events[i-1].AccessStatus, events[i-1].RecordedAt, true
}

// trainOpenHold measures the trailing window: every ramp-morning whose
// riskiest high inside the pre-open hold window is "possible" (the same
// heldAtOpen test serving applies, without the sea-state and prior-day
// shifts), and whether the ramp stood tide-closed 20 minutes after the
// posted open. water is the surge-adjusted prediction series training runs
// on; quarantined ramp-days are skipped.
func trainOpenHold(historyByRamp map[string][]models.StatusEvent, water []models.TidePrediction, params Params, excl exclusions, now time.Time) *OpenHoldParams {
	var highs []models.TidePrediction
	for _, p := range water {
		if p.Type == "H" && p.Height != nil {
			highs = append(highs, p)
		}
	}
	et := now.In(eastern)
	today := time.Date(et.Year(), et.Month(), et.Day(), 0, 0, 0, 0, eastern)
	var n, held int
	for d := today.AddDate(0, 0, -openHoldWindowDays); d.Before(today); d = d.AddDate(0, 0, 1) {
		opens, _, ok := postedHours(d.Add(12 * time.Hour))
		if !ok {
			continue
		}
		for id, rp := range params.Ramps {
			events := historyByRamp[id]
			if excl.excluded(id, opens) {
				continue
			}
			st, _, ok := statusAt(events, opens.Add(20*time.Minute))
			if !ok {
				continue
			}
			flagged := false
			for _, p := range highs {
				if p.Time.Before(opens.Add(-earlyHighCutoff)) || p.Time.After(opens.Add(likelyHoldReach)) {
					continue
				}
				risk := riskForPeak(*p.Height, 0, rp, params.hardOpen(), params.hardClose())
				if risk == RiskLikely {
					flagged = false
					break
				}
				if risk == RiskPossible && heldAtOpen(p, risk, rp, opens) {
					flagged = true
				}
			}
			if !flagged {
				continue
			}
			n++
			if st == tideClosedStatus {
				held++
			}
		}
	}
	if n < openHoldMinSamples {
		return nil
	}
	return &OpenHoldParams{PossibleRate: math.Round(float64(held)/float64(n)*1000) / 1000, NSamples: n, WindowDays: openHoldWindowDays}
}

// possibleHoldsOpen reports whether a "possible" high around the open is
// worth a pre-open warning right now: unknown (nil) says yes.
func (p Params) possibleHoldsOpen() bool {
	return p.OpenHold == nil || p.OpenHold.PossibleRate >= openHoldMinRate
}
