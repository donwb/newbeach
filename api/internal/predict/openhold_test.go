package predict

import (
	"testing"
	"time"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"github.com/donwb/beach/api/internal/models"
)

func TestPossibleHoldsOpen(t *testing.T) {
	assert.True(t, Params{}.possibleHoldsOpen(), "no recent evidence: warn as before")
	assert.True(t, Params{OpenHold: &OpenHoldParams{PossibleRate: 0.75}}.possibleHoldsOpen(), "fall and winter")
	assert.True(t, Params{OpenHold: &OpenHoldParams{PossibleRate: openHoldMinRate}}.possibleHoldsOpen())
	assert.False(t, Params{OpenHold: &OpenHoldParams{PossibleRate: 0.06}}.possibleHoldsOpen(), "summer")
}

// A "possible" high around the open draws the warning only while such highs
// have been holding ramps; a "likely" one and a high-water morning always do.
func TestBuildOutlookOpenLatePossibleGate(t *testing.T) {
	preds := []models.TidePrediction{
		{Time: et(16, 2, 0), Type: "L", Height: ptrF(0.1)},
		h(et(16, 8, 30), 3.0), // NS-106 (3.25 ft): possible, lead starts before the open
		{Time: et(16, 14, 40), Type: "L", Height: ptrF(0.3)},
	}
	ramps := []models.RampStatusWithSince{ramp(1, "NS-106", "CLOSED"), ramp(2, "NS-141", "CLOSED")}
	build := func(oh *OpenHoldParams) []RampOutlook {
		p := testParams()
		p.OpenHold = oh
		return BuildOutlook(et(16, 6, 30), ramps, p, preds, nil, nil, nil).Ramps
	}

	unknown := build(nil)
	require.NotNil(t, unknown[0].openLate, "no recent evidence: the possible high still warns")

	holding := build(&OpenHoldParams{PossibleRate: 0.8, NSamples: 40})
	require.NotNil(t, holding[0].openLate)
	assert.Contains(t, holding[0].Detail, "could keep it closed until")

	quiet := build(&OpenHoldParams{PossibleRate: 0.06, NSamples: 200})
	assert.Nil(t, quiet[0].openLate, "possible highs have not been holding ramps: plain open copy")
	assert.Equal(t, "Beach driving opens around 8am, once ramps are cleared for turtles", quiet[0].Detail)
	require.NotNil(t, quiet[1].openLate, "NS-141 (2.1 ft) is likely at 3.0 ft: never gated")
}

// The trailing rate, on the county fixture: summer mornings rarely held for
// a "possible" high, King Tide season and the winter after it mostly did.
func TestTrainOpenHoldFromFixture(t *testing.T) {
	history := loadHistoryFile(t, "testdata/history_county.json")
	hilo := loadHiloFile(t, countyHilo)
	waves := loadWavesFixture(t)
	levels := loadLevelsFixture(t)

	summer := Train(history, hilo, waves, levels, time.Date(2026, 8, 1, 0, 0, 0, 0, eastern), nil)
	require.NotNil(t, summer.OpenHold)
	t.Logf("Aug 1: %+v", *summer.OpenHold)
	assert.Less(t, summer.OpenHold.PossibleRate, openHoldMinRate)
	assert.False(t, summer.possibleHoldsOpen())

	winter := Train(history, hilo, waves, levels, time.Date(2026, 12, 6, 0, 0, 0, 0, eastern), nil)
	if winter.OpenHold != nil {
		t.Logf("Dec 6: %+v", *winter.OpenHold)
	}
	assert.True(t, winter.possibleHoldsOpen())
}
