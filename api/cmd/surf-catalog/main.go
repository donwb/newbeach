// Command surf-catalog exports an exact lookup for the regional lines
// preserved by the field report API. It never accesses a database.
package main

import (
	"encoding/json"
	"fmt"
	"os"
	"time"

	"github.com/donwb/beach/api/internal/models"
	"github.com/donwb/beach/api/internal/predict"
	"github.com/donwb/beach/api/internal/weather"
)

type call struct {
	Quality string `json:"quality"`
	Height  string `json:"height"`
}

func catalog() map[string]call {
	lines := make(map[string]call)
	// Sample the actual renderer across all height bands, wind regimes
	// and the five-day phrase rotation. A blown-out line omits size.
	for day := 1; day <= 5; day++ {
		now := time.Date(2026, 1, day, 17, 0, 0, 0, time.UTC)
		for _, ft := range []float64{1, 2, 3, 4, 5, 7} {
			for _, period := range []float64{6, 9, 11} {
				for _, speed := range []float64{4, 10, 18} {
					east := 90.0
					w := models.WaveSample{Time: now, HeightFt: ft, DominantPeriodS: &period}
					c := weather.Conditions{WindDirDeg: &east, WindSpeedMph: &speed}
					r := predict.BuildSurfReport(now, &w, &c, nil)
					entry := call{r.Quality, r.HeightLabel}
					if r.Quality == predict.SurfBlown {
						entry.Height = ""
					}
					if old, ok := lines[r.Line]; ok && old != entry {
						panic(fmt.Sprintf("ambiguous forecast line %q", r.Line))
					}
					lines[r.Line] = entry
				}
			}
		}
	}
	return lines
}

func main() {
	if err := json.NewEncoder(os.Stdout).Encode(catalog()); err != nil {
		panic(err)
	}
}
