package predict

import (
	"testing"

	"github.com/stretchr/testify/assert"
)

// A blob learned on one tide station must not serve another: the heights are
// on a different scale and the leads and lags on a different clock.
func TestParamsLearnedOn(t *testing.T) {
	tests := []struct {
		name       string
		stored     string
		configured string
		want       bool
	}{
		{"same station", ModelTideStation, ModelTideStation, true},
		{"river-gauge blob after the move to the ocean station", "8721164", ModelTideStation, false},
		{"blob from before the field existed (the version bump retrains it)", "", ModelTideStation, true},
		{"caller with no station to check against", ModelTideStation, "", true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			assert.Equal(t, tt.want, Params{Station: tt.stored}.learnedOn(tt.configured))
		})
	}
}
