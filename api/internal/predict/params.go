// Package predict learns per-ramp tide-closure behavior from
// ramp_status_history and produces casual open/close outlooks. The county's
// decisions are inconsistent by nature, so everything here deals in risk and
// coarse windows, never precise promises.
package predict

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/donwb/beach/api/internal/database"
)

// ModelTideStation is the NOAA station the model is meant to run on:
// 8721120, Daytona Beach Shores (Sunglow Pier), oceanside. Per-ramp
// thresholds, leads and lags are learned on whatever station is configured,
// but the hand-set timing constants in outlook.go were measured on this one.
const ModelTideStation = "8721120"

// SettingsKey is the settings-table key holding the learned parameters blob.
const SettingsKey = "prediction_params"

// paramsVersion identifies the blob schema. A stored blob with a different
// version is treated as stale, so bumping this forces a retrain on deploy.
// v4 added the county-wide wave regime params (Waves); v5 the persistence
// prior (Persistence); v6 quarantines stale county-data days from labeling;
// v7 learns thresholds on surge-adjusted water heights (Surge); v8 also
// quarantines days a ramp never opened (plain CLOSED past the open); v9
// learns the current season's recent end-of-day offset (DayCloseOffsetBySeason);
// v10 records the tide station the blob was learned on (Station) and moves
// the training window and risk band to the ocean station's clock and scale;
// v11 learns the recent pre-open hold rate for "possible" highs (OpenHold).
const paramsVersion = 11

// RampParams captures one ramp's learned tide-closure behavior.
type RampParams struct {
	// ThresholdFt is the predicted high-tide peak height (ft MLLW) above
	// which this ramp tends to close.
	ThresholdFt float64 `json:"threshold_ft"`
	// Accuracy is the balanced accuracy of the threshold on history.
	Accuracy float64 `json:"accuracy"`
	// NClosures is how many tide closures informed these values.
	NClosures int `json:"n_closures"`
	// CloseRate is the fraction of observed daytime tide peaks around which
	// this ramp was closed — its base tendency, independent of height.
	CloseRate float64 `json:"close_rate"`
	// LeadMin is the median minutes the ramp closes before the tide peak.
	LeadMin int `json:"lead_min"`
	// LagMin is the median minutes after the peak the ramp reopens.
	LagMin int `json:"lag_min"`

	// Persistence is this ramp's own learned prior-day shifts, when its
	// history carries enough labeled pairs on both sides; nil falls back
	// to the county-wide Params.Persistence. Per ramp because the signal
	// differs: a ramp that closes on most peaks gains little from "it
	// stayed open yesterday", one that rarely closes gains a lot.
	Persistence *PersistenceParams `json:"persistence,omitempty"`
}

// Params is the full learned-parameters blob persisted to the settings table.
type Params struct {
	Version int `json:"version"`

	// Station is the NOAA tide station these params were learned on. Every
	// height in the blob is on that station's scale and every lead/lag on
	// its clock, so a blob from another station is not a rough guide — it
	// is wrong (ocean highs run ~1.4 ft over the river gauge's and ~57 min
	// ahead). Serving refuses a mismatched blob (LoadParams) and the trainer
	// retrains at boot.
	Station string `json:"station,omitempty"`

	ComputedAt   time.Time             `json:"computed_at"`
	HistoryStart string                `json:"history_start"`
	Default      RampParams            `json:"default"`
	Ramps        map[string]RampParams `json:"ramps"`

	// HardOpenFt / HardCloseFt are county-wide cutoffs learned as low/high
	// percentiles of the observed daytime peak distribution: below the
	// first, nothing closes; at or above the second, everything does. They
	// are derived from data (not constants) so they stay correct whatever
	// NOAA station — and height scale — the deployment is configured with.
	HardOpenFt  float64 `json:"hard_open_ft,omitempty"`
	HardCloseFt float64 `json:"hard_close_ft,omitempty"`

	// DayCloseOffsetMin is the learned median minutes the county's actual
	// end-of-day close lands relative to the posted close (negative = they
	// clear early, which is the observed norm — the posted turtle-season
	// 7pm has been running closer to 6:30). Learned rather than hard-coded
	// so it tracks whatever the county is actually doing this season.
	DayCloseOffsetMin int `json:"day_close_offset_min,omitempty"`

	// DayCloseOffsetBySeason overrides DayCloseOffsetMin for the season
	// training ran in ("turtle" or "standard"), measured over the trailing
	// two weeks. The pooled median is dominated by whatever months history
	// holds most of — turtle season at −30 against 7pm — and put the
	// November close at 4:30 when the county was clearing at 5 (11/29/2026).
	// Days in a season with no entry use the pooled value.
	DayCloseOffsetBySeason map[string]int `json:"day_close_offset_by_season,omitempty"`

	// Waves is the county-wide wave-energy modifier: the same tide peak
	// closes ramps under a wind swell and passes quietly over a flat ocean,
	// so the current significant wave height shifts every ramp's effective
	// threshold. Nil until training has enough wave-matched peaks — and nil
	// always means "behave exactly as the tide-only model".
	Waves *WaveParams `json:"waves,omitempty"`

	// Persistence is the county-wide "did it close yesterday?" prior: the
	// county's call carries over from one day to the next far more than
	// the tide height alone explains (a ramp that rode out yesterday's
	// tide mostly rides out today's near-identical one; one that closed
	// mostly closes again). Nil until training has enough labeled pairs —
	// and nil always means "behave exactly as the memoryless model".
	Persistence *PersistenceParams `json:"persistence,omitempty"`

	// OpenHold is how often a "possible" high around the morning open has
	// held ramps shut lately (see openhold.go). Nil = not enough recent
	// mornings to say, and the pre-open warning fires as it always did.
	OpenHold *OpenHoldParams `json:"open_hold,omitempty"`

	// Surge is the per-gauge water-level baseline (see surge.go). When set,
	// every peak height in this blob — thresholds, hard cutoffs, the pools
	// behind Waves and Persistence — is the effective water height
	// (predicted + anomaly), and serving must apply the same adjustment.
	// Nil means predicted heights throughout.
	Surge *SurgeParams `json:"surge,omitempty"`
}

// ErrParamsStation reports stored params learned on a different tide station
// than the one configured — the window between flipping NOAA_TIDE_STATION
// and the boot-time retrain finishing.
var ErrParamsStation = errors.New("prediction params were learned on another tide station; retraining")

// LoadParams reads the learned params for serving on station. A missing or
// unreadable blob falls back to the defaults — the outlook must never fail
// for want of training. A blob learned on another station is an error
// instead: its numbers would be confidently wrong, so callers serve nothing
// until the trainer catches up.
func LoadParams(ctx context.Context, pool *pgxpool.Pool, station, label string) (Params, error) {
	params := Params{Default: DefaultParams}
	raw, err := database.GetSetting(ctx, pool, SettingsKey)
	if err != nil {
		slog.Warn(label+": reading params, using defaults", "err", err)
		return params, nil
	}
	if raw == "" {
		return params, nil
	}
	if err := json.Unmarshal([]byte(raw), &params); err != nil {
		slog.Warn(label+": unparseable params, using defaults", "err", err)
		return Params{Default: DefaultParams}, nil
	}
	if !params.learnedOn(station) {
		return Params{}, fmt.Errorf("%s: %w (stored %q, configured %q)", label, ErrParamsStation, params.Station, station)
	}
	return params, nil
}

// learnedOn reports whether the blob can serve station. A blob that predates
// the Station field says nothing, and passes: the version bump that added
// the field retrains it at boot.
func (p Params) learnedOn(station string) bool {
	return p.Station == "" || station == "" || p.Station == station
}

// PersistenceParams is the learned one-day persistence prior, expressed as
// threshold shifts like the wave regimes. Both magnitudes are >= 0 and
// clamped to maxPersistShiftFt.
type PersistenceParams struct {
	// OpenRaiseFt raises the effective threshold when the ramp stayed open
	// through yesterday's daytime tide — the stronger side in the data.
	OpenRaiseFt float64 `json:"open_raise_ft"`
	// ClosedDropFt lowers it when the ramp tide-closed yesterday. Like the
	// rough-water drop, it only ever widens "possible" (riskForPeak never
	// lets a negative shift promote to "likely").
	ClosedDropFt float64 `json:"closed_drop_ft"`

	// NSamples is how many labeled peaks with a known prior day trained
	// the shifts; Accuracy is pooled weighted accuracy with them applied.
	NSamples int     `json:"n_samples"`
	Accuracy float64 `json:"accuracy"`
}

// WaveParams is the learned calm/rough wave regime split. Regime boundaries
// are quantiles of the observed wave heights at labeled daytime peaks (so
// they rescale with whatever buoy is configured); the two shifts are learned
// by the same closed-form accuracy scan the tide thresholds use.
type WaveParams struct {
	// CalmMaxFt / RoughMinFt bound the regimes: WVHT <= CalmMaxFt is calm,
	// >= RoughMinFt is rough, between is neutral (shift 0).
	CalmMaxFt  float64 `json:"calm_max_ft"`
	RoughMinFt float64 `json:"rough_min_ft"`

	// CalmRaiseFt raises the effective tide threshold on calm days (a flat
	// ocean needs more tide to close a ramp); RoughDropFt lowers it under a
	// real swell. Both are >= 0 and clamped to maxWaveShiftFt.
	CalmRaiseFt float64 `json:"calm_raise_ft"`
	RoughDropFt float64 `json:"rough_drop_ft"`

	// NSamples is how many wave-matched labeled peaks trained the split;
	// Accuracy is pooled label accuracy with the shifts applied.
	NSamples int     `json:"n_samples"`
	Accuracy float64 `json:"accuracy"`
}

// maxDayCloseOffsetMin clamps the learned offset, so a thin or weird sample
// can never drag the day's close somewhere absurd.
const maxDayCloseOffsetMin = 90

// dayCloseOffset returns the learned end-of-day offset for the season of
// the Eastern day containing t, clamped.
func (p Params) dayCloseOffset(t time.Time) time.Duration {
	m := p.DayCloseOffsetMin
	if v, ok := p.DayCloseOffsetBySeason[seasonOf(t)]; ok {
		m = v
	}
	if m < -maxDayCloseOffsetMin {
		m = -maxDayCloseOffsetMin
	}
	if m > maxDayCloseOffsetMin {
		m = maxDayCloseOffsetMin
	}
	return time.Duration(m) * time.Minute
}

// hardOpen/hardClose return the learned cutoffs, falling back to the
// station-8721120-scale constants when the blob predates them (or no
// training has run).
func (p Params) hardOpen() float64 {
	if p.HardOpenFt > 0 {
		return p.HardOpenFt
	}
	return hardOpenFt
}

func (p Params) hardClose() float64 {
	if p.HardCloseFt > 0 {
		return p.HardCloseFt
	}
	return hardCloseFt
}

// DefaultParams are the county-wide fallbacks used before any training run
// and for ramps with too few closures to learn from: the medians across the
// 27 ramps learned on station 8721120 (oceanside) through 2026 — the county
// closes about an hour ahead of the ocean high and reopens about two after.
var DefaultParams = RampParams{
	ThresholdFt: 4.0,
	LeadMin:     70,
	LagMin:      125,
}
