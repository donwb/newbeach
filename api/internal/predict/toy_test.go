package predict

// The unit tests run on a toy tide station: highs around 2–3.5 ft, a county
// that closes ~1h45 ahead of the high and reopens ~1h20 after. (It is the
// scale and clock of the inlet gauge the engine was first written against;
// the real model station is ModelTideStation, and the backtests replay
// that.) Nothing in the engine may depend on the difference — thresholds,
// cutoffs, leads and lags all arrive through Params — so these stay put.
const (
	toyHardOpen  = 2.0
	toyHardClose = 3.5
)

var toyDefault = RampParams{ThresholdFt: 2.6, LeadMin: 105, LagMin: 80}

// toyParams is an untrained deployment on the toy station.
func toyParams() Params {
	return Params{Default: toyDefault, HardOpenFt: toyHardOpen, HardCloseFt: toyHardClose}
}
