package predict

import (
	"math"
	"strings"
	"sync"
	"time"

	"github.com/donwb/beach/api/internal/models"
	"github.com/donwb/beach/api/internal/solar"
)

// Risk levels, mildest first. none/possible/likely grade one thing only —
// the chance the tide closes this ramp — and the backtest and scorecard
// read them that way, so nothing else may borrow them. The other two are
// factual states, not gambles: closed_now means the ramp is shut right now
// (tide, or overnight) and carries a reopen estimate; scheduled means the
// only closure coming is the driving day ending, which is not in doubt.
const (
	RiskNone      = "none"
	RiskPossible  = "possible"
	RiskLikely    = "likely"
	RiskScheduled = "scheduled"
	RiskClosedNow = "closed_now"
)

// Closure reasons. Every predicted closure has one of exactly two causes:
// the tide pushing the county off the beach, or the driving day simply
// ending. The strings are informational — the copy already names the
// reason — but they let a client branch (icon, color) without parsing prose.
const (
	ReasonHighTide  = "high_tide"
	ReasonEndOfDay  = "end_of_day"
	ReasonOvernight = "overnight"
)

// Hard county-wide rules: peaks at or above hardCloseFt close essentially
// everything; peaks at or below hardOpenFt close nothing. These are only the
// fallbacks for a deployment that has never trained — training learns both
// from the peak distribution (Params.HardOpenFt/HardCloseFt) — on the scale
// of the model's station, 8721120 (Daytona Beach Shores, oceanside): its
// learned cutoffs ran 3.34–3.36 and 4.9–5.5 ft through 2026.
const (
	hardCloseFt = 5.0
	hardOpenFt  = 3.35

	// hysteresisFt is the half-width of the "could go either way" band
	// around a ramp's learned threshold. Re-measured on the ocean station
	// (2026-12-06, walk-forward May–Dec): 0.3 → 0.35 cut the 9am outlook's
	// false "likely" days 147 → 98 for 2 more misses and graded better on
	// every view (peaks 0.913 → 0.916, 9am 0.903 → 0.908, 1pm 0.930 →
	// 0.933); 0.4 added nothing.
	hysteresisFt = 0.35

	// midRangeFrac/midRangeCloseRate: below its threshold band, a ramp that
	// still closes this often around peaks keeps a "possible" instead of
	// "none" once the peak reaches the county's observed action zone — this
	// far up from the hard-open cutoff toward the hard-close one, so the
	// zone follows the station's height scale like the cutoffs do. (It was
	// a fixed 2.4 ft, a river-gauge number.) 0.27 measured best of
	// 0.27–0.45 on the ocean station; the rule is worth ~10 misses.
	midRangeFrac      = 0.27
	midRangeCloseRate = 0.35

	// windowPadding is added on both sides of the learned lead/lag offsets
	// so the window reads as the rough stretch it is.
	windowPadding = 45 * time.Minute

	// peakLookback is how far behind now a high-tide peak stays in play. A
	// peak the clock has passed is not automatically harmless — the county
	// closes late as often as early — so peaks stay in the running until
	// their learned lag runs out (see decayRisk). Comfortably past the
	// largest lag we have ever learned.
	peakLookback = 3 * time.Hour

	// reopenAfterLow is the fallback reopen estimate: the county tends to
	// reopen roughly this long after the low tide that follows a closure.
	reopenAfterLow = 90 * time.Minute
)

// Window is a coarse predicted closure window, pre-rounded to half hours so
// clients can shade it without implying precision.
type Window struct {
	Label string    `json:"label"`
	Start time.Time `json:"start"`
	End   time.Time `json:"end"`
}

// Reopen carries only a casual label — never a clock time.
type Reopen struct {
	Label string `json:"label"`
}

// RampOutlook is one ramp's tide outlook for the rest of the driving day.
// Short is a compact hint for tight spots (board cards); like every string
// here it is rendered verbatim by clients.
type RampOutlook struct {
	AccessID   string  `json:"access_id"`
	RampID     int64   `json:"ramp_id"`
	City       string  `json:"city,omitempty"` // raw GIS key, matches ramp .city
	Risk       string  `json:"risk"`
	Reason     string  `json:"reason,omitempty"`
	Confidence string  `json:"confidence"`
	Headline   string  `json:"headline"`
	Detail     string  `json:"detail,omitempty"`
	Short      string  `json:"short,omitempty"`
	Window     *Window `json:"window,omitempty"`
	Reopen     *Reopen `json:"reopen,omitempty"`

	// Yesterday echoes the persistence prior the risk call was made under
	// (what this ramp did yesterday, and whether that moved the bar), so an
	// operator can always see what the model saw. Absent when the prior
	// was unavailable or switched off.
	Yesterday *YesterdayContext `json:"yesterday,omitempty"`

	// quotedClose is the clock time this ramp's own copy quotes for the
	// tide closure (peak minus lead when likely, the peak itself when only
	// possible). The city verdict aggregates it so "first around" never
	// names an hour no ramp line mentions. Not serialized.
	quotedClose *time.Time

	// openLate is the reopen time quoted when a high tide around the
	// morning open may hold the ramp shut past it. Not serialized.
	openLate *time.Time

	// openLateWater marks an openLate hold that rests on the water anomaly
	// alone — the day's riskiest high is hours past the open, so the copy
	// blames the high water, not that high. Not serialized.
	openLateWater bool

	// riskPeakAt is the high this ramp's tide risk hangs on, so the city
	// line names the same high the ramp rows do. Not serialized.
	riskPeakAt *time.Time
	// riskPeakNamed is that high's beach clock time (namedAt), for copy.
	riskPeakNamed *time.Time

	// tideRisk/tideRiskPeakAt are the tide grade behind a pre-open row and
	// the high it hangs on — Risk itself says closed_now/overnight there.
	// Not serialized; the assessment harness reads them to measure how
	// often a "possible" or "likely" high holds the open.
	tideRisk       string
	tideRiskPeakAt *time.Time
}

// Schedule is the driving-hours frame for the day: fixed clock hours in
// turtle season, sunrise-to-sunset otherwise.
type Schedule struct {
	OpensLabel  string     `json:"opens_label"`
	ClosesLabel string     `json:"closes_label"`
	OpensAt     *time.Time `json:"opens_at,omitempty"`
	ClosesAt    *time.Time `json:"closes_at,omitempty"`
}

// TideContext is the shared tide backdrop for the outlook.
type TideContext struct {
	NextPeakFt *float64   `json:"next_peak_ft,omitempty"`
	NextPeakAt *time.Time `json:"next_peak_at,omitempty"`

	// nextPeakNamed is NextPeakAt's beach clock time (namedAt), for copy.
	// The echo above stays the model station's own numbers.
	nextPeakNamed *time.Time
}

// SurfContext is the sea state the outlook was computed under — present only
// when a fresh buoy observation informed the risk calls, so an operator can
// always see what the model saw. Regime names which learned wave regime
// applied (calm/neutral/rough — rough also when the dominant period is at or
// above longPeriodS, whatever the height), empty when no wave params are
// trained yet.
type SurfContext struct {
	WaveHeightFt    float64   `json:"wave_height_ft"`
	DominantPeriodS *float64  `json:"dominant_period_s,omitempty"`
	ObservedAt      time.Time `json:"observed_at"`
	Regime          string    `json:"regime,omitempty"`
}

// Outlook is the full response served at /api/v2/outlook. SurfReport is the
// casual surf line (a product feature with its own kill switch), attached by
// the service after BuildOutlook — distinct from Surf, the model echo.
type Outlook struct {
	GeneratedAt time.Time     `json:"generated_at"`
	Season      string        `json:"season"`
	Schedule    Schedule      `json:"schedule"`
	Tide        TideContext   `json:"tide"`
	Surf        *SurfContext  `json:"surf,omitempty"`
	Surge       *SurgeContext `json:"surge,omitempty"`
	SurfReport  *SurfReport   `json:"surf_report,omitempty"`
	Ramps       []RampOutlook `json:"ramps"`
	Cities      []CityVerdict `json:"cities,omitempty"`
}

// eveningReach is how far past the driving day's (learned) close a high tide
// can peak and still close ramps before the beach clears — the county pulls
// drivers off ahead of an evening high, often hours early (2026-09-25: DBS and
// NS closed ~3pm for a high peaking two hours past the ~6:30 close). Measured
// on the ocean station's clock (2026-12-06; the same rule read 2.5h on the
// river gauge, which runs ~57 min behind the beach). Walk-forward, 27 ramps
// May–Dec, 1pm outlook, did the ramp tide-close that driving day: 75 min
// reach 60 misses, 95 min 34, 120 min 34 with 126 more hedges on evenings
// that stayed open, 150 min 28 with 319 more. A taper (judging later peaks by
// the water at close+reach) caught more but over-hedged open evenings — past
// the reach the day ends first.
//
// Serving only. Training keeps its fixed daytime window (tidePeaks): an
// evening high usually "stays open" because the beach clears first or the
// county posts plain CLOSED early, and those labels drag thresholds to the
// top of the range — daytime-learned thresholds grade evening peaks better
// than evening-contaminated ones.
const eveningReach = 95 * time.Minute

// eveningSurgeReachPerFt stretches eveningReach on high-water days: the
// water reaches a ramp's closing level earlier, so the county clears ahead
// of a later high (9/26/2026, +1.0 ft: most ramps closed 4–5pm for a 9:23pm
// high, 2.9h past the close). Day-level walk-forward, May–Sep: 2pm-outlook
// misses 58 → 37 (September 24 → 3), grade score 0.906 → 0.909; 9am flat.
// Larger values only added hedges on evenings that stayed open.
const eveningSurgeReachPerFt = 30 * time.Minute

// servePeakInPlay reports whether a high tide peaking at p can still close
// ramps during the driving day that ends at closes (offset-corrected).
// surgeFt is the water-level anomaly the day is running at.
func servePeakInPlay(p models.TidePrediction, closes time.Time, surgeFt float64) bool {
	limit := closes.Add(eveningReach)
	ce := closes.In(eastern)
	if floor := time.Date(ce.Year(), ce.Month(), ce.Day(), eveningReachClockHour, 0, 0, 0, eastern); floor.After(limit) {
		limit = floor
	}
	if surgeFt > 0 {
		limit = limit.Add(time.Duration(surgeFt * float64(eveningSurgeReachPerFt)))
	}
	return p.Time.Before(limit)
}

// eveningReachClockHour floors the evening reach at 8pm ET. The county
// reacts to an evening high by the clock, not by how far it lands past the
// close: in turtle season the ~6:30pm close + eveningReach is ~8pm already,
// but off-season the beach clears at a ~5pm sunset and highs through about
// 8pm still closed about half the ramps before it (11/8–11/9/2026), while
// one half an hour later closed none. Ocean clock, 1pm outlook: a 7:30pm
// floor 44 misses, 8pm 34, 8:30pm 34 with ~150 more hedges.
const eveningReachClockHour = 20

// eveningRisk caps a peak landing after the day's close at "possible":
// whether the county posts a tide closure ahead of an evening high or just
// clears the beach early is a coin-flip even for a big tide (the reach table
// above tops out near 50%). Walk-forward, 9am outlook: "likely" precision
// 0.729 → 0.765 at an unchanged miss count; grade score flat.
func eveningRisk(risk string, p models.TidePrediction, closes *time.Time) string {
	if risk == RiskLikely && isEveningPeak(p, closes) {
		return RiskPossible
	}
	return risk
}

// inTurtleSeason reports whether the Eastern date falls in Volusia County's
// sea-turtle nesting season, May 1 through October 31.
func inTurtleSeason(t time.Time) bool {
	m := t.In(eastern).Month()
	return m >= time.May && m <= time.October
}

// seasonOf names the season of the Eastern day containing t: "turtle" or
// "standard" (the Schedule/Outlook season vocabulary).
func seasonOf(t time.Time) string {
	if inTurtleSeason(t) {
		return "turtle"
	}
	return "standard"
}

// postedHours returns the county's nominal driving hours for the Eastern
// calendar day containing t: fixed 8am–7pm in turtle season, sunrise to
// fifteen minutes before sunset otherwise.
func postedHours(t time.Time) (opens, closes time.Time, ok bool) {
	et := t.In(eastern)
	if inTurtleSeason(t) {
		opens = time.Date(et.Year(), et.Month(), et.Day(), 8, 0, 0, 0, eastern)
		closes = time.Date(et.Year(), et.Month(), et.Day(), 19, 0, 0, 0, eastern)
		return opens, closes, true
	}
	h := solarDay(t)
	return h.opens, h.closes, h.ok
}

// solarDay returns the memoized off-season frame for the Eastern day
// containing t: sunrise, the posted close (sunset − 15 min), and sunset.
func solarDay(t time.Time) solarHours {
	key := t.In(eastern).Format("2006-01-02")
	if v, hit := solarHoursCache.Load(key); hit {
		return v.(solarHours)
	}
	var h solarHours
	if sunrise, sunset := solar.Events(t, solar.NSB); sunrise != nil && sunset != nil {
		h = solarHours{opens: *sunrise, closes: sunset.Add(-15 * time.Minute), sunset: *sunset, ok: true}
	}
	solarHoursCache.Store(key, h)
	return h
}

// solarHoursCache memoizes postedHours' off-season branch by ET date: the
// solar computation is pure in the date and costly, and the staleness scan
// asks for the same days on every outlook, scorecard and training pass.
// Bounded by the calendar — a few hundred entries a year.
var solarHoursCache sync.Map

type solarHours struct {
	opens, closes, sunset time.Time
	ok                    bool
}

// buildSchedule derives the day's driving-hours frame, rolling to tomorrow
// once today's driving is done. The close carries the learned offset: the
// posted time is policy, but this is a prediction, so it should say when the
// county actually clears the beach.
func buildSchedule(now time.Time, params Params) (string, Schedule) {
	season := "standard"
	if inTurtleSeason(now) {
		season = "turtle"
	}

	opens, closes, ok := postedHours(now)
	if !ok {
		return season, Schedule{OpensLabel: "around sunrise", ClosesLabel: "around sunset"}
	}
	closes = closes.Add(params.dayCloseOffset(closes))
	if !now.Before(closes) {
		nextOpens, nextCloses, nextOK := postedHours(now.AddDate(0, 0, 1))
		if !nextOK {
			return season, Schedule{OpensLabel: "around sunrise", ClosesLabel: "around sunset"}
		}
		opens, closes = nextOpens, nextCloses.Add(params.dayCloseOffset(nextCloses))
	}

	sched := Schedule{OpensAt: &opens, ClosesAt: &closes}
	// Labels carry approximate clock times in the same half-hour-rounded
	// voice as the rest of the copy.
	if season == "turtle" {
		sched.OpensLabel = "around " + fmtClock(roundNearest30(opens)) + ", once ramps are cleared for turtles"
		sched.ClosesLabel = fmtClock(roundNearest30(closes))
	} else {
		sched.OpensLabel = "sunrise (~" + fmtClock(roundNearest30(opens)) + ")"
		sched.ClosesLabel = offSeasonClosesLabel(closes)
	}
	return season, sched
}

// offSeasonClosesLabel is the off-season close: the predicted clear-out,
// half-hour rounded, with the day's actual sunset beside it — "~5pm (sunset
// 5:28)". The county clears ahead of sunset, so labeling the predicted time
// itself "sunset" (as this once did) read as a wrong sunset. The sunset is a
// fact, not a promise, so it alone keeps its minutes.
func offSeasonClosesLabel(closes time.Time) string {
	label := "~" + fmtClock(roundNearest30(closes))
	if h := solarDay(closes); h.ok {
		label += " (sunset " + h.sunset.In(eastern).Format("3:04") + ")"
	}
	return label
}

// ClosesPhrase is the close label ready to follow "closes": the off-season
// label already carries its "~" hedge, so it must not get a second
// "around" ("closes around ~5pm").
func ClosesPhrase(s Schedule) string {
	if strings.HasPrefix(s.ClosesLabel, "~") {
		return s.ClosesLabel
	}
	return "around " + s.ClosesLabel
}

// effectiveParams resolves a ramp's parameters: learned when available,
// county default otherwise, with an operator-set closure height from
// ramp_metadata overriding the learned threshold.
func effectiveParams(accessID string, closureHeightFt *float64, params Params) (RampParams, bool) {
	rp, learned := params.Ramps[accessID]
	if !learned {
		rp = params.Default
	}
	if closureHeightFt != nil && *closureHeightFt > 0 {
		rp.ThresholdFt = *closureHeightFt
		// The operator's threshold is authoritative — don't let the learned
		// base rate second-guess it via the mid-range rule.
		rp.CloseRate = 0
	}
	return rp, learned
}

// confidence buckets how much to trust a ramp's learned behavior.
func confidence(rp RampParams, learned bool) string {
	switch {
	case !learned || rp.NClosures < 10:
		return "low"
	case rp.Accuracy >= 0.7 && rp.NClosures >= 20:
		return "high"
	default:
		return "medium"
	}
}

// riskForPeak classifies one predicted peak against a ramp's parameters.
// hardOpen/hardClose are the county-wide cutoffs (learned percentiles of the
// peak distribution, so they track the configured station's height scale).
//
// waveShiftFt moves the learnable band with the current sea state — positive
// on calm water, negative under a swell, 0 when wave data is missing. The
// asymmetry is deliberate: surf evidence can silence a call or hedge it, but
// only tide evidence promotes to "likely" (a swell never lowers the likely
// bar — it widens the possible band downward instead), and the hard cutoffs
// don't move at all: extreme tides close ramps regardless of surf, so recall
// at the top end never depends on the buoy.
func riskForPeak(peakFt, waveShiftFt float64, rp RampParams, hardOpen, hardClose float64) string {
	likelyShift := math.Max(waveShiftFt, 0)
	switch {
	case peakFt >= hardClose:
		return RiskLikely
	case peakFt <= hardOpen:
		return RiskNone
	case peakFt >= rp.ThresholdFt+likelyShift+hysteresisFt:
		return RiskLikely
	case peakFt >= rp.ThresholdFt+waveShiftFt-hysteresisFt:
		return RiskPossible
	case peakFt >= hardOpen+midRangeFrac*(hardClose-hardOpen)+waveShiftFt && rp.CloseRate >= midRangeCloseRate:
		return RiskPossible
	default:
		return RiskNone
	}
}

// clampTotalShift bounds the summed wave + persistence shift so two nudges
// never add up to a rewrite of the tide model.
func clampTotalShift(v float64) float64 {
	return math.Max(-(maxWaveShiftFt + maxPersistShiftFt), math.Min(maxWaveShiftFt+maxPersistShiftFt, v))
}

func riskRank(r string) int {
	switch r {
	case RiskLikely:
		return 2
	case RiskPossible:
		return 1
	default:
		return 0
	}
}

// decayRisk softens a peak's risk as the clock overtakes it, for a ramp
// that is still open. The learned lead/lag are medians, so passing the
// predicted close time means the closure is late, not cancelled — but once
// the peak itself is behind us the water is falling and the ramp has
// already beaten this tide, so "likely" drops to "possible". Past the
// learned lag the peak stops counting altogether.
func decayRisk(risk string, now time.Time, peak models.TidePrediction, rp RampParams) string {
	if riskRank(risk) == 0 {
		return risk
	}
	if !now.Before(peak.Time.Add(time.Duration(rp.LagMin) * time.Minute)) {
		return RiskNone
	}
	if risk == RiskLikely && !now.Before(peak.Time) {
		return RiskPossible
	}
	return risk
}

// roundDown30/roundUp30 snap times to half-hour boundaries in Eastern time.
func roundDown30(t time.Time) time.Time {
	et := t.In(eastern)
	return et.Truncate(30 * time.Minute)
}

func roundUp30(t time.Time) time.Time {
	down := roundDown30(t)
	if down.Equal(t.In(eastern)) {
		return down
	}
	return down.Add(30 * time.Minute)
}

// closureWindow builds the coarse window around a peak, clamped to the
// driving day. An evening high that peaks after the close anchors on the
// close instead: the county clears ahead of it, so the window runs from a
// lead before the close to the close (2026 evening closures began 3–6:30pm
// for 8–9pm highs against a ~6:30pm close).
func closureWindow(peak models.TidePrediction, rp RampParams, sched Schedule) *Window {
	start := peak.Time.Add(-time.Duration(rp.LeadMin)*time.Minute - windowPadding)
	if isEveningPeak(peak, sched.ClosesAt) {
		start = sched.ClosesAt.Add(-time.Duration(rp.LeadMin)*time.Minute - windowPadding)
	}
	end := peak.Time.Add(time.Duration(rp.LagMin)*time.Minute + windowPadding)
	if sched.OpensAt != nil && start.Before(*sched.OpensAt) {
		start = *sched.OpensAt
	}
	if sched.ClosesAt != nil && end.After(*sched.ClosesAt) {
		end = *sched.ClosesAt
	}
	if !end.After(start) {
		return nil
	}
	start = roundDown30(start)
	end = roundUp30(end)
	return &Window{Label: clockRange(start, end), Start: start, End: end}
}

// heightAtCos interpolates the tide height at t between hilo extremes using
// the half-cosine curve tides actually follow.
func heightAtCos(preds []models.TidePrediction, t time.Time) (float64, bool) {
	for i := 1; i < len(preds); i++ {
		p0, p1 := preds[i-1], preds[i]
		if p0.Height == nil || p1.Height == nil {
			continue
		}
		if t.Before(p0.Time) || t.After(p1.Time) {
			continue
		}
		span := p1.Time.Sub(p0.Time).Seconds()
		if span <= 0 {
			return *p0.Height, true
		}
		frac := t.Sub(p0.Time).Seconds() / span
		blend := (1 - math.Cos(frac*math.Pi)) / 2
		return *p0.Height + (*p1.Height-*p0.Height)*blend, true
	}
	return 0, false
}

// reopenEstimate ports the web client's falling-limb estimator: the water
// that forced the closure recedes to the same height on the way down, so the
// reopen estimate is the falling curve's return to the closure-time height.
// Fallback: the low tide after the closure plus the county-practice offset.
// Returns zero time when nothing applies.
func reopenEstimate(preds []models.TidePrediction, closedAt, now time.Time) time.Time {
	if closureHeight, ok := heightAtCos(preds, closedAt); ok {
		// Only meaningful when the closure precedes a high — i.e. the tide
		// was still coming up.
		var nextExt *models.TidePrediction
		for i := range preds {
			if preds[i].Time.After(closedAt) {
				nextExt = &preds[i]
				break
			}
		}
		if nextExt != nil && nextExt.Type == "H" {
			limit := closedAt.Add(30 * time.Hour)
			step := 5 * time.Minute
			prev := nextExt.Time
			for t := prev.Add(step); t.Before(limit); t = t.Add(step) {
				h, ok := heightAtCos(preds, t)
				if !ok {
					break
				}
				if h <= closureHeight {
					lo, hi := prev, t
					for i := 0; i < 20; i++ {
						mid := lo.Add(hi.Sub(lo) / 2)
						if m, ok := heightAtCos(preds, mid); ok && m <= closureHeight {
							hi = mid
						} else {
							lo = mid
						}
					}
					if hi.After(now) {
						return hi
					}
					break
				}
				prev = t
			}
		}
	}

	for _, p := range preds {
		if p.Type == "L" && p.Time.After(closedAt) {
			reopen := p.Time.Add(reopenAfterLow)
			if reopen.After(now) {
				return reopen
			}
			break
		}
	}
	return time.Time{}
}

// High-water reopen floor. On mornings with the water well above normal the
// county holds tide closures far longer than an ordinary day's: 9/24–9/26/2026
// (+0.7 to +1.2 ft) closures posted at the 8am open reopened hours after the
// high while the estimate said ~1h, and a few ramps stayed shut all day. With
// the anomaly ≥ surgeReopenFt the estimate is floored at the high +
// surgeReopenLag. The 0.9 ft bar leaves ordinary days alone. On the ocean
// clock the lag is 4.5h (3.5h on the river gauge, ~57 min behind it); 3.5h
// here said "open" more than 30 min too early on 23% of pre-open quotes
// against 20% (5h: 19%). A "stayed closed yesterday → may stay closed today"
// rule was tried and dropped: ~100 false all-day calls.
const (
	surgeReopenFt  = 0.9
	surgeReopenLag = 270 * time.Minute
)

// highWaterReopen floors a reopen estimate on high-water days (see
// surgeReopenFt): no earlier than surgeReopenLag after the high tide that
// caused the closure (the high nearest closedAt, within peakMatchWindow).
// Past the day's close the copy already says "may stay closed for the day".
func highWaterReopen(est time.Time, water []models.TidePrediction, closedAt time.Time, surge *SurgeContext) time.Time {
	if surge == nil || surge.AnomalyFt < surgeReopenFt {
		return est
	}
	peak := highNear(water, closedAt)
	if peak == nil {
		return est
	}
	if floor := peak.Time.Add(surgeReopenLag); est.IsZero() || floor.After(est) {
		return floor
	}
	return est
}

// heldAtOpen reports whether a high tide's closure would already be under
// way at the morning open — the county posts it at the open rather than
// opening the ramp. Measured against the ocean high (2026-12-06, normal
// water, ramp-mornings May–Dec by the high's offset from the open). A
// "possible" high: 3h before the open 7% held shut at it, 2h 21%, 1.5h 30%,
// 1h 50%, 30 min 34%; a "likely" one 82–100% from 1.5h before. So a high
// more than earlyHighCutoff before the open is left alone — the water is
// already well down when the county arrives (75 → 100 min: 34 more held
// mornings caught for 84 flags; 100 → 120 min: 16 for 65). After the open a
// "possible" high holds it only inside the ramp's learned lead; a "likely"
// one from much further out (likelyHoldReach).
func heldAtOpen(peak models.TidePrediction, risk string, rp RampParams, opens time.Time) bool {
	if peak.Time.Before(opens.Add(-earlyHighCutoff)) {
		return false
	}
	if risk == RiskLikely && !peak.Time.After(opens.Add(likelyHoldReach)) {
		return true
	}
	return !peak.Time.Add(-time.Duration(rp.LeadMin) * time.Minute).After(opens)
}

// Pre-open holds beyond the lead (2026-11-12, King Tide review). When the
// day's high is "likely", the county posts the closure at the open far
// earlier than the ramp's learned lead implies. Ocean clock, May–Dec 2026,
// normal water: a likely high 30 min–1h after the open had the ramp shut at
// the open 76–77% of the time, 1.5h 61%, 2–2.5h 43–44%, 3h 11%. Hence 2h45
// (165 → 185 min bought 8 more catches for 45 flags).
//
// Separately, high water holds the open whatever time the high is: with the
// anomaly ≥ highWaterHoldFt at dawn, 79% of ramp-mornings were shut at the
// open (10/19–10/24/2026: shut from 8am for 4–6pm highs). It is a second
// trigger on any day that already carries tide risk.
const (
	likelyHoldReach = 165 * time.Minute
	highWaterHoldFt = 0.8
)

// highWaterHold reports a morning the water anomaly alone may hold shut.
func highWaterHold(surge *SurgeContext) bool {
	return surge != nil && surge.AnomalyFt >= highWaterHoldFt
}

// Morning-open timing. A ramp the tide holds shut at the morning open
// reopens on two clocks (ocean station, 2026-12-06, every closure posted at
// the open May–Dec that lifted before the day's close): for a high after the
// open, a steady ~2.6h past the high (medians 2.5–2.7h for highs 30 min to
// 2.5h after it); for a high before the open, not until the county has been
// on the beach a while — a median 1.3–2.6h after the open however long ago
// the water peaked. So the quote is the later of high + openLateMinLag (or
// the ramp's own lag when longer) and open + openHoldFloor, a little past
// the medians because a quote that says "open" too early is the worse miss:
// more than 30 min early on 14% of held mornings, mean +1.8h. (The river
// gauge needed two unrelated rules for this — high + 2h, or high + 4.5h for
// a high before the open — because its clock ran ~57 min behind the beach.)
//
// atOpenWindow bounds what counts as "posted at the open" (see postedAtOpen).
const (
	openLateMinLag  = 3 * time.Hour
	openHoldFloor   = 150 * time.Minute
	atOpenWindow    = 45 * time.Minute
	earlyHighCutoff = 100 * time.Minute
)

// openLateUntil is the reopen quote for a ramp a high tide holds shut at the
// morning open — the same number before the open ("could keep it closed
// until ~11am") and once the county has posted the closure, so it doesn't
// jump. The caller applies the high-water floor.
func openLateUntil(peak models.TidePrediction, rp RampParams, opens time.Time) time.Time {
	lag := time.Duration(rp.LagMin) * time.Minute
	if lag < openLateMinLag {
		lag = openLateMinLag
	}
	until := peak.Time.Add(lag)
	if floor := opens.Add(openHoldFloor); floor.After(until) {
		return floor
	}
	return until
}

// postedAtOpenReopen replaces the reopen estimate for a closure the county
// posted at the morning open with the pre-open quote for the same high
// (openLateUntil), so the number doesn't jump when the county posts it. Any
// other closure keeps est.
func postedAtOpenReopen(est time.Time, water []models.TidePrediction, closedAt, opens time.Time, rp RampParams) time.Time {
	if !postedAtOpen(closedAt, opens) {
		return est
	}
	peak := highNear(water, closedAt)
	if peak == nil {
		return est
	}
	return openLateUntil(*peak, rp, opens)
}

// postedAtOpen reports a closure the county posted at the morning open
// rather than mid-day: from the overnight hours through atOpenWindow past it.
func postedAtOpen(closedAt, opens time.Time) bool {
	return !closedAt.Before(opens.Add(-90*time.Minute)) && closedAt.Before(opens.Add(atOpenWindow))
}

// Storm water: closures that won't lift before the beach clears. On the
// worst water the county posts tide closures and leaves them for the day —
// 10/25–10/28/2026 (+1.0 to +1.4 ft, 5.6–6.9 ft seas): 82 of 82 ramp
// closures ran to the evening close while the outlook quoted reopens around
// midday. Non-trivial closures (high ≥ 3h before the close), May–Nov: ran
// to the close 46/46 at an anomaly ≥ stormSurgeFt and 36/36 at ≥
// stormSurgeWithSeasFt with seas ≥ stormSeasFt, against ~20% for the rest
// of the ≥ 0.9 ft days. Thin (essentially one nor'easter plus 10/19), so
// the bars sit above 9/25 (+1.18 ft, 4.9 ft seas), when most ramps did
// reopen. Walk-forward, fall: reopens promised but never delivered 240 →
// 153 for 6 more wrong "may stay closed for the day".
const (
	stormSurgeFt         = 1.2
	stormSurgeWithSeasFt = 0.9
	stormSeasFt          = 5.0
)

// stormWater reports storm water from the anomaly and the latest fresh buoy
// observation (nil when stale or missing — the surge bar alone then).
func stormWater(surge *SurgeContext, wave *models.WaveSample) bool {
	if surge == nil {
		return false
	}
	if surge.AnomalyFt >= stormSurgeFt {
		return true
	}
	return wave != nil && surge.AnomalyFt >= stormSurgeWithSeasFt && wave.HeightFt >= stormSeasFt
}

// forTheDay moves a reopen estimate past the day's close when allDay, so
// every consumer that compares it against the close (closedNowText,
// openLateText) says "may stay closed for the day".
func forTheDay(t time.Time, allDay bool, sched Schedule) time.Time {
	if allDay && sched.ClosesAt != nil && t.Before(*sched.ClosesAt) {
		return sched.ClosesAt.Add(time.Minute)
	}
	return t
}

// servedReopen is the reopen estimate the outlook quotes for a ramp
// tide-closed since closedAt: the ramp's learned lag past the high for a
// midday closure (lagReopen), floored on high water (highWaterReopen),
// replaced for a closure posted at the open (postedAtOpenReopen), and pushed
// past the close on storm water or when the closure won't lift before the
// beach clears (lateOrNoHigh).
func servedReopen(water []models.TidePrediction, closedAt, now time.Time, surge *SurgeContext, storm bool, sched Schedule, rp RampParams) time.Time {
	reopen := lagReopen(reopenEstimate(water, closedAt, now), water, closedAt, now, sched, rp)
	reopen = highWaterReopen(reopen, water, closedAt, surge)
	if sched.OpensAt != nil {
		reopen = postedAtOpenReopen(reopen, water, closedAt, *sched.OpensAt, rp)
	}
	return forTheDay(reopen, storm || lateOrNoHigh(water, closedAt, sched), sched)
}

// reopenPad is added to a ramp's learned lag for the midday reopen quote.
// Against the ocean high the county closes a median 1.2–1.6h ahead and
// reopens 1.5–2.2h after (mid-day closures May–Dec 2026), so the quote is
// high + the ramp's lag + reopenPad. It is no longer capped by the
// falling-limb mirror: on the ocean curve the mirror sits before the lag
// (the county reopens later than the water alone would say) and quoted more
// than 30 min early on 38% of closures against 18% without the cap. Pad 0
// was 25% early, 30 min 18% (mean error 1.1h, >90 min late 12%).
const reopenPad = 30 * time.Minute

// lagReopen replaces est with the high + the ramp's lag + reopenPad for a
// closure posted mid-day ahead of its high. A closure at the open, after
// its high, or already quoted past the close keeps est, as does a lag quote
// the clock has already passed (the closure is running long).
func lagReopen(est time.Time, water []models.TidePrediction, closedAt, now time.Time, sched Schedule, rp RampParams) time.Time {
	if est.IsZero() || (sched.ClosesAt != nil && est.After(*sched.ClosesAt)) {
		return est
	}
	peak := highNear(water, closedAt)
	if peak == nil || !closedAt.Before(peak.Time) {
		return est
	}
	if sched.OpensAt != nil && postedAtOpen(closedAt, *sched.OpensAt) {
		return est
	}
	lag := peak.Time.Add(time.Duration(rp.LagMin)*time.Minute + reopenPad)
	if !lag.After(now) {
		return est
	}
	return lag
}

// lateHighReach is how close to the day's end a high can peak and still see
// its closure lifted: mid-day closures by the hours from their (ocean) high
// to the close, May–Dec 2026, ran to the close 97–100% of the time inside
// 2h, 79% at 3h, 42% at 4h, 9% at 5h. (On the river gauge this fell out of
// the falling-limb mirror landing past the close; the ocean mirror is ~100
// min earlier and promised 418 reopens that never came.) 3h / 3.5h / 4h:
// promised-never 240 / 207 / 166 for 93 / 113 / 140 wrong "for the day".
const lateHighReach = 210 * time.Minute

// lateOrNoHigh reports a closure that won't lift before the beach clears:
// posted with no high near it at all — a closure about the water, not a
// passing peak, nothing to wait out (176 of 208 ran to the close, May–Dec
// 2026) — or for a high within lateHighReach of the day's close.
func lateOrNoHigh(water []models.TidePrediction, closedAt time.Time, sched Schedule) bool {
	peak := highNear(water, closedAt)
	if peak == nil {
		return true
	}
	return sched.ClosesAt != nil && !peak.Time.Before(sched.ClosesAt.Add(-lateHighReach))
}

// highNear returns the high tide nearest t within peakMatchWindow — the
// high a closure posted at t belongs to — or nil when there is none.
func highNear(water []models.TidePrediction, t time.Time) *models.TidePrediction {
	var peak *models.TidePrediction
	for i := range water {
		p := &water[i]
		if p.Type != "H" || p.Height == nil {
			continue
		}
		d := p.Time.Sub(t).Abs()
		if d <= peakMatchWindow && (peak == nil || d < peak.Time.Sub(t).Abs()) {
			peak = p
		}
	}
	return peak
}

// BuildOutlook computes the full outlook. preds are hilo predictions
// covering at least [now-1d, now+2d]; ramps come from
// GetRampsWithStatusSince. wave is the latest buoy observation, nil when
// unavailable; an observation older than maxWaveAge is ignored, so a drifting
// or silent buoy degrades cleanly to tide-only behavior. Pure — no I/O,
// fully testable. prior is each ramp's previous-day fact (priorDayFacts);
// nil — or a ramp missing from it — means no persistence prior, i.e. the
// memoryless model. levels is the recent gauge water-level series (the last
// surgeWindow or more); nil — or a stale series — assumes normal water, i.e.
// predicted heights. The payload's tide context always carries NOAA's own
// predicted numbers; only the risk calls see the surge-adjusted water.
func BuildOutlook(now time.Time, ramps []models.RampStatusWithSince, params Params, preds []models.TidePrediction, wave *models.WaveSample, levels []models.WaterLevelSample, prior map[string]PriorDay) Outlook {
	season, sched := buildSchedule(now, params)
	water, surge := params.withSurge(preds, levels, now)
	var surgeNow float64
	if surge != nil {
		surgeNow = surge.AnomalyFt
	}

	out := Outlook{
		GeneratedAt: now.UTC(),
		Season:      season,
		Schedule:    sched,
		Ramps:       make([]RampOutlook, 0, len(ramps)),
		Surge:       surge,
	}

	// One shift for the whole response: the sea state is county-wide.
	waveShiftFt := 0.0
	var freshWave *models.WaveSample
	if wave != nil {
		age := now.Sub(wave.Time)
		if age < 0 {
			age = -age
		}
		if age <= maxWaveAge {
			freshWave = wave
			waveShiftFt = params.waveShiftFor(&wave.HeightFt, wave.DominantPeriodS)
			surf := SurfContext{
				WaveHeightFt:    wave.HeightFt,
				DominantPeriodS: wave.DominantPeriodS,
				ObservedAt:      wave.Time,
				Regime:          params.waveRegime(wave.HeightFt, wave.DominantPeriodS),
			}
			out.Surf = &surf
		}
	}

	storm := stormWater(surge, freshWave)

	// Shared tide context: the next high-tide peak from now.
	for i := range preds {
		if preds[i].Type == "H" && preds[i].Time.After(now) && preds[i].Height != nil {
			out.Tide.NextPeakFt = preds[i].Height
			t, named := preds[i].Time, namedAt(preds[i])
			out.Tide.NextPeakAt = &t
			out.Tide.nextPeakNamed = &named
			break
		}
	}

	// Peaks that could disturb the current driving day: highs from the
	// recent past (still inside their closure lag) through the evening highs
	// the county clears the beach ahead of (eveningReach).
	var dayPeaks []models.TidePrediction
	for _, p := range water {
		if p.Type != "H" || p.Height == nil || p.Time.Before(now.Add(-peakLookback)) {
			continue
		}
		if sched.ClosesAt != nil && !servePeakInPlay(p, *sched.ClosesAt, surgeNow) {
			continue
		}
		dayPeaks = append(dayPeaks, p)
	}

	for _, ramp := range ramps {
		rp, learned := effectiveParams(ramp.AccessID, ramp.ClosureHeightFt, params)
		ro := RampOutlook{
			AccessID:   ramp.AccessID,
			RampID:     ramp.ID,
			City:       ramp.City,
			Confidence: confidence(rp, learned),
		}

		// The persistence prior is per ramp: what this ramp did yesterday
		// shifts its bar today, on top of the county-wide sea state.
		shiftFt := waveShiftFt
		if pd, ok := prior[ramp.AccessID]; ok && pd.Known {
			ps := params.persistShift(pd, rp)
			shiftFt = clampTotalShift(waveShiftFt + ps)
			ro.Yesterday = &YesterdayContext{Closed: pd.Closed, PeakFt: pd.MaxPeakFt, Applied: ps != 0}
		}

		// Riskiest remaining peak wins; note a later troublesome peak.
		risk := RiskNone
		var riskPeak *models.TidePrediction
		riskIdx := -1
		risks := make([]string, len(dayPeaks))
		for i := range dayPeaks {
			r := eveningRisk(riskForPeak(*dayPeaks[i].Height, shiftFt, rp, params.hardOpen(), params.hardClose()), dayPeaks[i], sched.ClosesAt)
			risks[i] = decayRisk(r, now, dayPeaks[i], rp)
			if riskRank(risks[i]) > riskRank(risk) {
				risk = risks[i]
				riskPeak = &dayPeaks[i]
				riskIdx = i
			}
		}

		// Outside driving hours nothing is open — the next thing that
		// happens is the morning open, so say that. A high tide around the
		// open can hold the ramp shut past it; then the open is the story's
		// first half and the tide its second.
		if sched.OpensAt != nil && now.Before(*sched.OpensAt) {
			ro.Risk = RiskClosedNow
			ro.Reason = ReasonOvernight
			ro.tideRisk = risk
			if riskPeak != nil {
				pt := riskPeak.Time
				ro.tideRiskPeakAt = &pt
			}
			ro.Headline, ro.Detail, ro.Reopen = beforeOpenText(season, sched)
			tideHold := riskPeak != nil && riskRank(risk) >= 1 && heldAtOpen(*riskPeak, risk, rp, *sched.OpensAt)
			// A "possible" high only earns the warning while such highs
			// have actually been holding ramps lately (see openhold.go).
			if risk == RiskPossible && !params.possibleHoldsOpen() {
				tideHold = false
			}
			if riskPeak != nil && riskRank(risk) >= 1 && (tideHold || highWaterHold(surge)) {
				until := forTheDay(highWaterReopen(openLateUntil(*riskPeak, rp, *sched.OpensAt), water, *sched.OpensAt, surge), storm, sched)
				if until.After(sched.OpensAt.Add(15 * time.Minute)) {
					ro.openLate = &until
					ro.Window = closureWindow(*riskPeak, rp, sched)
					if tideHold {
						ro.Detail, ro.Reopen = openLateText(season, sched, *riskPeak, until)
					} else {
						ro.openLateWater = true
						ro.Detail, ro.Reopen = openLateWaterText(season, sched, until)
					}
				}
			}
			out.Ramps = append(out.Ramps, ro)
			continue
		}

		if ramp.AccessStatus == tideClosedStatus {
			ro.Risk = RiskClosedNow
			ro.Reason = ReasonHighTide
			closedAt := now
			if ramp.StatusSince != nil {
				closedAt = *ramp.StatusSince
			}
			reopen := servedReopen(water, closedAt, now, surge, storm, sched, rp)
			ro.Headline, ro.Detail, ro.Reopen = closedNowText(reopen, sched)
			out.Ramps = append(out.Ramps, ro)
			continue
		}

		var laterPeakRisky bool
		for i := riskIdx + 1; i > 0 && i < len(dayPeaks); i++ {
			if riskRank(risks[i]) >= 1 {
				laterPeakRisky = true
			}
		}

		// A live tide risk is the nearer, less certain story, so it wins;
		// otherwise the end of the driving day is the closure to warn about.
		switch {
		case riskPeak != nil && riskRank(risk) >= 1:
			ro.Risk = risk
			ro.Reason = ReasonHighTide
			ro.Window = closureWindow(*riskPeak, rp, sched)
			qc := quotedCloseAt(risk, *riskPeak, rp, sched.ClosesAt)
			ro.quotedClose = &qc
			pt, named := riskPeak.Time, namedAt(*riskPeak)
			ro.riskPeakAt = &pt
			ro.riskPeakNamed = &named
			ro.Headline, ro.Detail, ro.Short = tideText(now, risk, *riskPeak, rp, sched, laterPeakRisky, ro.Yesterday)
		case sched.ClosesAt != nil:
			// No tide story, so the next scheduled thing is the day ending.
			// This line always looks forward — it is never a place to say
			// what already happened.
			ro.Risk = RiskScheduled
			ro.Reason = ReasonEndOfDay
			ro.Headline, ro.Detail, ro.Short = endOfDayText(season, sched)
		default:
			ro.Risk = RiskNone
			ro.Headline, ro.Detail = quietText(sched)
		}
		out.Ramps = append(out.Ramps, ro)
	}

	out.Cities = buildCityVerdicts(now, ramps, out.Ramps, sched, season, out.Tide)
	return out
}
