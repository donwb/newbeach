package ingester

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"testing"
	"time"

	beachapi "github.com/donwb/beach/api"
	"github.com/donwb/beach/api/internal/database"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/stretchr/testify/require"
)

func TestPollMissingRampAndRecovery(t *testing.T) {
	url := os.Getenv("DATABASE_URL")
	if url == "" {
		t.Skip("needs test database")
	}
	ctx := context.Background()
	cfg, err := pgxpool.ParseConfig(url)
	require.NoError(t, err)
	// Keep fixtures isolated in a single session's temporary schema.
	cfg.MaxConns = 1
	cfg.ConnConfig.RuntimeParams["search_path"] = "pg_temp"
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	require.NoError(t, err)
	defer pool.Close()
	for _, name := range []string{"001_create_ramp_status", "002_create_ramp_status_history"} {
		sql, err := beachapi.MigrationsFS.ReadFile("migrations/" + name + ".up.sql")
		require.NoError(t, err)
		_, err = pool.Exec(ctx, string(sql))
		require.NoError(t, err)
	}

	const other = `{"attributes":{"AccessName":"OTHER","AccessID":"R2","OBJECTID":2,"AccessStatus":"OPEN"}}`
	const crawford = `{"attributes":{"AccessName":"CRAWFORD RD","AccessID":"NS-108","OBJECTID":179,"AccessStatus":"OPEN - PERMIT HOLDER ONLY"}}`
	snapshots := make(chan string, 3)
	snapshots <- other + `,{"attributes":{"AccessName":"CRAWFORD RD","AccessID":"NS-108","OBJECTID":179,"AccessStatus":"OPEN"}}`
	snapshots <- other
	snapshots <- other + "," + crawford
	close(snapshots)
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte(`{"features":[` + <-snapshots + `]}`))
	}))
	defer server.Close()
	ing := New(pool, server.Listener.Addr().String(), time.Minute)
	ing.httpClient = server.Client()
	ing.poll(ctx)
	clean := ing.Health().LastCleanPollAt
	require.False(t, clean.IsZero())
	before, err := database.GetRampByAccessID(ctx, pool, "NS-108")
	require.NoError(t, err)
	require.NotNil(t, before)

	ing.poll(ctx)
	require.Equal(t, "degraded", ing.Health().Status(time.Now()))
	require.Equal(t, clean, ing.Health().LastCleanPollAt)
	missing, err := database.GetRampByAccessID(ctx, pool, "NS-108")
	require.NoError(t, err)
	require.Equal(t, before, missing)

	ing.poll(ctx)
	require.Equal(t, "ok", ing.Health().Status(time.Now()))
	require.True(t, ing.Health().LastCleanPollAt.After(clean))
	after, err := database.GetRampByAccessID(ctx, pool, "NS-108")
	require.NoError(t, err)
	require.NotNil(t, after)
	require.Equal(t, "limited", after.StatusCategory)
	require.Equal(t, "OPEN - PERMIT HOLDER ONLY", after.AccessStatus)
	history, err := database.GetRampHistory(ctx, pool, "NS-108", 10)
	require.NoError(t, err)
	require.Len(t, history, 2)
}
