package fieldreports

import (
	"context"
	"log/slog"
	"time"

	"github.com/donwb/beach/api/internal/predict"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Run a bounded independent writer. Archiving can't stall the live outlook.
// The ticker warms its existing ten-minute cache even with no viewers.
func StartHistory(ctx context.Context, pool *pgxpool.Pool, svc *predict.Service) {
	q := make(chan predict.SurfIssue, 8)
	svc.RecordSurf = func(i predict.SurfIssue) {
		select {
		case q <- i:
		default:
			slog.Warn("surf history queue full")
		}
	}
	go func() {
		for {
			select {
			case <-ctx.Done():
				return
			case i := <-q:
				t, cancel := context.WithTimeout(ctx, 4*time.Second)
				err := record(t, pool, i)
				cancel()
				if err != nil {
					slog.Warn("surf history unavailable")
				}
			}
		}
	}()
	go func() {
		ticker := time.NewTicker(2 * time.Minute)
		defer ticker.Stop()
		for {
			t, cancel := context.WithTimeout(ctx, 45*time.Second)
			_, err := svc.Get(t)
			cancel()
			if err != nil && ctx.Err() == nil {
				slog.Warn("surf history refresh unavailable")
			}
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
			}
		}
	}()
}

func record(ctx context.Context, pool *pgxpool.Pool, i predict.SurfIssue) error {
	// A nil report explicitly closes the previous call's applicability.
	report := predict.SurfReport{}
	if i.Report != nil {
		report = *i.Report
	}
	version := report.ModelVersion
	if version == "" {
		version = predict.RegionalRules
	}
	_, err := pool.Exec(ctx, `INSERT INTO surf_calls
   (issued_at,valid_until,scope,model_version,station_id,inputs,report)
   VALUES($1,$2,'regional',$6,$3,$4,$5) ON CONFLICT DO NOTHING`,
		i.IssuedAt, i.IssuedAt.Add(15*time.Minute), i.Station, i.Inputs, report, version)
	return err
}
