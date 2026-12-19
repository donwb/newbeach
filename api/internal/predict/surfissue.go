package predict

import (
	"github.com/donwb/beach/api/internal/models"
	"github.com/donwb/beach/api/internal/nwsfc"
	"time"
)

// SurfIssue is generated once on an actual outlook rebuild. A cache hit,
// including stale fallback, must never refresh the timestamp.
type SurfIssue struct {
	IssuedAt time.Time
	Station  string
	Report   *SurfReport
	Inputs   struct {
		Baseline      *SurfReport          `json:"baseline,omitempty"`
		SurfaceGrid   *nwsfc.SurfaceInputs `json:"surface_grid,omitempty"`
		ForecastAt    time.Time            `json:"forecast_at"`
		Wave          *models.WaveSample   `json:"wave,omitempty"`
		Tide          TideContext          `json:"tide"`
		WindRetrieved *time.Time           `json:"wind_retrieved,omitempty"`
		WindAt        *time.Time           `json:"wind_at,omitempty"`
		WindDeg       *float64             `json:"wind_deg,omitempty"`
		WindMph       *float64             `json:"wind_mph,omitempty"`
		ZoneIssued    *time.Time           `json:"zone_issued,omitempty"`
		ZoneHeight    string               `json:"zone_height,omitempty"`
	}
}
