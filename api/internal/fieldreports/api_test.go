package fieldreports

import (
	"context"
	"fmt"
	"io/fs"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	beachapi "github.com/donwb/beach/api"
	"github.com/donwb/beach/api/internal/database"
	"github.com/donwb/beach/api/internal/models"
	"github.com/donwb/beach/api/internal/predict"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/labstack/echo/v4"
	"github.com/stretchr/testify/require"
)

const testID = "7e191b73-71fe-479d-9ed8-86abc0e2705d"
const testKey = "temporary-test-credential-123456789"

func call(h http.Handler, method, path, key, body string) *httptest.ResponseRecorder {
	r := httptest.NewRequest(method, path, strings.NewReader(body))
	r.Header.Set("Authorization", "Bearer "+key)
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	return w
}

func TestPrivate(t *testing.T) {
	e := echo.New()
	Register(e, nil, "")
	require.Equal(t, 404, call(e, "GET", Prefix+"/check", testKey, "").Code)
	e = echo.New()
	Register(e, nil, testKey)
	for _, m := range []string{"GET", "PUT", "DELETE"} {
		require.Equal(t, 401, call(e, m, Prefix+"/"+testID, "wrong", "").Code)
	}
	require.Equal(t, 400, call(e, "PUT", Prefix+"/"+testID, testKey, "{}").Code)
	require.Equal(t, 200, call(e, "GET", Prefix+"/check", testKey, "").Code)
}

// Isolate all fixtures (including migrations) in a private schema.
func testDB(t *testing.T) *pgxpool.Pool {
	t.Helper()
	url := os.Getenv("DATABASE_URL")
	if url == "" {
		t.Skip("needs test database")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, url)
	require.NoError(t, err)
	t.Cleanup(pool.Close)
	schema := fmt.Sprintf("field_test_%d", time.Now().UnixNano())
	_, err = pool.Exec(ctx, "create schema "+schema)
	require.NoError(t, err)
	t.Cleanup(func() { _, _ = pool.Exec(ctx, "drop schema "+schema+" cascade") })
	config := pool.Config()
	config.ConnConfig.RuntimeParams["search_path"] = schema
	p, err := pgxpool.NewWithConfig(ctx, config)
	require.NoError(t, err)
	t.Cleanup(p.Close)
	migrations, err := fs.Sub(beachapi.MigrationsFS, "migrations")
	require.NoError(t, err)
	require.NoError(t, database.RunMigrations(p, migrations))
	return p
}

func TestHistoryAndReplay(t *testing.T) {
	p := testDB(t)
	ctx := context.Background()
	at := time.Now().Add(-time.Hour).UTC().Truncate(time.Second)
	for _, offset := range []int{-30, -3, 1} {
		i := predict.SurfIssue{IssuedAt: at.Add(time.Duration(offset) * time.Minute), Station: "41113", Report: &predict.SurfReport{Line: fmt.Sprintf("call %d", offset)}}
		i.Inputs.Wave = &models.WaveSample{Time: at.Add(-time.Hour), HeightFt: 2.5}
		require.NoError(t, record(ctx, p, i))
		_, err := p.Exec(ctx, "insert into beach_conditions (recorded_at,tide_predicted_ft) values ($1,$2)", i.IssuedAt, float64(offset))
		require.NoError(t, err)
	}
	e := echo.New()
	Register(e, p, testKey)
	path := Prefix + "/" + testID
	body := fmt.Sprintf(`{"revision":1,"observedAt":"%s","spot":"Flagler Avenue","source":"siri","original":"Clean","note":"Clean"}`, at.Format(time.RFC3339))
	put := func(s string) *httptest.ResponseRecorder { return call(e, "PUT", path, testKey, s) }
	response := put(body)
	require.Equal(t, 200, response.Code)
	require.Contains(t, response.Body.String(), `"call -3"`)
	require.Contains(t, response.Body.String(), `"tideFt": -3`)
	require.Contains(t, response.Body.String(), `"waveFt": 2.5`)
	require.Equal(t, response.Body.String(), put(body).Body.String())
	edit := strings.ReplaceAll(strings.Replace(body, "revision\":1", "revision\":2", 1), `"note":"Clean"`, `"note":"Choppy"`)
	require.Equal(t, 200, put(edit).Code)
	require.Equal(t, 409, put(body).Code)
	read := call(e, "GET", path, testKey, "")
	require.Contains(t, read.Body.String(), "Choppy")
	require.Equal(t, "no-store", read.Header().Get("Cache-Control"))
	for range 2 {
		require.Equal(t, 204, call(e, "DELETE", path, testKey, "").Code)
	}
	require.Equal(t, 409, put(edit).Code)
	require.Equal(t, 404, call(e, "GET", path, testKey, "").Code)
	path = Prefix + "/2e191b73-71fe-479d-9ed8-86abc0e2705d"
	old := put(strings.Replace(body, at.Format(time.RFC3339), at.Add(-24*time.Hour).Format(time.RFC3339), 1))
	require.Equal(t, "{}", old.Body.String())
}

// Opt-in cross-language contract test. Both endpoints exist only for this
// test, use disposable credentials and listen on random loopback ports.
func TestPhoneToStudio(t *testing.T) {
	if os.Getenv("FIELD_REPORT_E2E") != "1" {
		t.Skip("requires Swift on macOS")
	}
	p := testDB(t)
	now := time.Now()
	i := predict.SurfIssue{IssuedAt: now.Add(-time.Minute), Station: "41113", Report: &predict.SurfReport{Line: "Synthetic regional call"}}
	require.NoError(t, record(context.Background(), p, i))
	e := echo.New()
	Register(e, p, testKey)
	server := httptest.NewServer(e)
	defer server.Close()
	dir := t.TempDir()
	studio := httptest.NewServer(&Archive{Root: dir, Key: testKey + "-studio"})
	defer studio.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Minute)
	defer cancel()
	cmd := exec.CommandContext(ctx, "swift", "test", "--scratch-path", filepath.Join(t.TempDir(), "package"), "--filter", "FieldReportTests.testLocalRoundTrip")
	cmd.Dir = "../../../apple/BeachRamp/BeachStatus"
	cmd.Env = append(os.Environ(), "FIELD_TEST_URL="+server.URL+Prefix, "FIELD_TEST_STUDIO="+studio.URL+"/field-archive", "FIELD_TEST_KEY="+testKey)
	output, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("Swift integration: %s %v", output, err)
	}
	var deleted int
	require.NoError(t, p.QueryRow(ctx, "select count(*) from field_reports where deleted_at is not null and observation is null").Scan(&deleted))
	require.Equal(t, 2, deleted)
	items, err := os.ReadDir(dir)
	require.NoError(t, err)
	require.Len(t, items, 2) // initial upload and the interrupted/resumed fixture
	for _, item := range items {
		require.Equal(t, ".deleted", filepath.Ext(item.Name()))
	}
}

func TestVoiceLabels(t *testing.T) {
	p := testDB(t)
	e := echo.New()
	Register(e, p, testKey)
	read := func() *httptest.ResponseRecorder { return call(e, "GET", Prefix+"/labels", testKey, "") }
	require.Equal(t, 401, call(e, "GET", Prefix+"/labels", "wrong", "").Code)
	require.JSONEq(t, `{"reports":[],"limited":false}`, read().Body.String())
	at := time.Now().Add(-time.Minute).UTC()
	issue := predict.SurfIssue{IssuedAt: at.Add(-time.Second), Station: "41113", Report: &predict.SurfReport{Line: "fixture", Surface: "Choppy", ModelVersion: predict.FlaglerSurface}}
	issue.Inputs.Baseline = &predict.SurfReport{Line: "old regional"}
	require.NoError(t, record(context.Background(), p, issue))
	put := func(id, source, surface string, revision int) {
		body := fmt.Sprintf(`{"observedAt":%q,"original":"private words","note":"private edit","confirmed":true,"labels":{"surface":%q},"source":%q,"spot":"Flagler Avenue","revision":%d}`, at.Format(time.RFC3339Nano), surface, source, revision)
		require.Equal(t, 200, call(e, "PUT", Prefix+"/"+id, testKey, body).Code)
	}
	put(testID, "siri", "Clean", 1)
	put(testID, "siri", "Choppy", 2)
	put("2e191b73-71fe-479d-9ed8-86abc0e2705d", "video", "Textured", 1)
	put("3e191b73-71fe-479d-9ed8-86abc0e2705d", "note", "Glassy", 1)
	r := read()
	require.Equal(t, 200, r.Code)
	require.Equal(t, "no-store", r.Header().Get("Cache-Control"))
	for _, part := range []string{"fixture", "Glassy", "Choppy", "siri", "issuedAt", "baselineLine", "old regional", predict.FlaglerSurface} {
		require.Contains(t, r.Body.String(), part)
	}
	for _, part := range []string{"video", "Textured", "Clean", "private", "original", testID} {
		require.NotContains(t, r.Body.String(), part)
	}
	require.Equal(t, 204, call(e, "DELETE", Prefix+"/"+testID, testKey, "").Code)
	require.NotContains(t, read().Body.String(), "siri")
}
