package fieldreports

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"regexp"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/labstack/echo/v4"
)

const Prefix = "/api/v2/field-reports"

var validID = regexp.MustCompile("^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$")

func authorized(r *http.Request, key string) bool {
	return len(key) >= 32 && subtle.ConstantTimeCompare([]byte(r.Header.Get("Authorization")), []byte("Bearer "+key)) == 1
}

type observation struct {
	ObservedAt time.Time `json:"observedAt"`
	Original   string    `json:"original"`
	Note       string    `json:"note"`
	Source     string    `json:"source"`
	Spot       string    `json:"spot"`
	Labels     struct {
		Size         string `json:"size,omitempty"`
		Surface      string `json:"surface,omitempty"`
		Organization string `json:"organization,omitempty"`
		Rides        string `json:"rides,omitempty"`
	} `json:"labels"`
	Confirmed bool  `json:"confirmed"`
	Revision  int64 `json:"revision"`
}

func (o observation) valid() bool {
	if o.Revision < 1 || o.ObservedAt.IsZero() || o.ObservedAt.After(time.Now()) || len(o.Note) > 8192 || len(o.Original) > 8192 {
		return false
	}
	switch o.Source {
	case "note", "siri":
		if strings.TrimSpace(o.Note) == "" {
			return false
		}
	case "video":
	default:
		return false
	}
	switch o.Spot {
	case "Flagler Avenue", "NSB Inlet", "Ponce Inlet", "South NSB", "Ormond Beach":
	default:
		return false
	}
	labels := o.Labels
	return len(labels.Size) <= 40 && len(labels.Surface) <= 40 && len(labels.Organization) <= 40 && len(labels.Rides) <= 40
}

// Register never lists identifiers, transcripts or media.
// Dedicated single-owner credential. An absent key leaves no routes.
func Register(e *echo.Echo, pool *pgxpool.Pool, key string) {
	if len(key) < 32 {
		return
	}
	g := e.Group(Prefix, func(next echo.HandlerFunc) echo.HandlerFunc {
		return func(c echo.Context) error {
			c.Response().Header().Set("Cache-Control", "no-store")
			if !authorized(c.Request(), key) {
				return c.NoContent(http.StatusUnauthorized)
			}
			if id := c.Param("id"); id != "" && !validID.MatchString(id) {
				return c.NoContent(http.StatusBadRequest)
			}
			return next(c)
		}
	})
	g.GET("/check", func(c echo.Context) error { return c.String(http.StatusOK, "field-reports-v1") })
	// A bounded, replace-on-sync view for the Studio. The phone API has
	// no way to notify the video receiver of a voice-only observation.
	// Do not expose report IDs, free text or arbitrary JSON fields here.
	g.GET("/labels", func(c echo.Context) error {
		ctx, cancel := context.WithTimeout(c.Request().Context(), 5*time.Second)
		defer cancel()
		var data []byte
		err := pool.QueryRow(ctx, `SELECT jsonb_build_object(
 'limited',count(*)>1000,
 'reports',COALESCE(jsonb_agg(jsonb_build_object(
   'report',jsonb_build_object(
     'source',o->'source','spot',o->'spot','observedAt',o->'observedAt',
     'revision',o->'revision','confirmed',o->'confirmed','labels',o->'labels'),
   'evidence',jsonb_build_object('issuedAt',e->'issuedAt','line',e->'line',
     'modelVersion',e->'modelVersion','surface',e->'surface','baselineLine',e->'baselineLine')
 ) ORDER BY n) FILTER (WHERE n<=1000),'[]'::jsonb))
 FROM (SELECT observation AS o,evidence AS e,
       row_number() OVER (ORDER BY observed_at DESC,id) AS n
       FROM field_reports WHERE deleted_at IS NULL
       AND observation->>'source' IN ('note','siri')
       ORDER BY observed_at DESC,id LIMIT 1001) recent`).Scan(&data)
		return reply(c, data, err, http.StatusNotFound)
	})
	g.PUT("/:id", func(c echo.Context) error {
		r := c.Request()
		var o observation
		dec := json.NewDecoder(http.MaxBytesReader(c.Response(), r.Body, 65536))
		dec.DisallowUnknownFields()
		if dec.Decode(&o) != nil || dec.Decode(new(any)) != io.EOF || !o.valid() {
			return c.NoContent(http.StatusBadRequest)
		}
		ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
		defer cancel()
		data, err := save(ctx, pool, c.Param("id"), o)
		return reply(c, data, err, http.StatusConflict)
	})
	g.GET("/:id", func(c echo.Context) error {
		var data []byte
		err := pool.QueryRow(c.Request().Context(), `SELECT jsonb_build_object('report',observation,
   'evidence',evidence,'receivedAt',received_at) FROM field_reports WHERE id=$1 AND deleted_at IS NULL`, c.Param("id")).Scan(&data)
		return reply(c, data, err, http.StatusNotFound)
	})
	g.DELETE("/:id", func(c echo.Context) error {
		_, err := pool.Exec(c.Request().Context(), `INSERT INTO field_reports (id,deleted_at) VALUES ($1,now())
    ON CONFLICT (id) DO UPDATE SET observed_at=NULL, received_at=NULL, observation=NULL, evidence=NULL,
    revision=NULL,call_id=NULL,deleted_at=now()`, c.Param("id"))
		if err != nil {
			return c.NoContent(http.StatusServiceUnavailable)
		}
		return c.NoContent(http.StatusNoContent)
	})
}

func reply(c echo.Context, data []byte, err error, absent int) error {
	if errors.Is(err, pgx.ErrNoRows) {
		return c.NoContent(absent)
	}
	if err != nil {
		return c.NoContent(http.StatusServiceUnavailable)
	}
	return c.JSONBlob(http.StatusOK, data)
}

// Freeze both evidence and issue time on first receipt. An edit changes the
// observer's annotations only. The pilot has one shared regional forecast.
// Use the recorded-at time of snapshots, never a later buoy backfill.
func save(ctx context.Context, pool *pgxpool.Pool, id string, o observation) ([]byte, error) {
	body, err := json.Marshal(o)
	if err != nil {
		return nil, err
	}
	var evidence []byte
	err = pool.QueryRow(ctx, `
 WITH prior AS (
   SELECT * FROM surf_calls WHERE scope='regional' AND issued_at < $2 AND valid_until > $2
   ORDER BY issued_at DESC LIMIT 1
 ), snapshot AS (
   SELECT * FROM beach_conditions WHERE recorded_at <= $2 AND recorded_at >= $2::timestamptz - interval '45 minutes'
   ORDER BY recorded_at DESC LIMIT 1
 )
 INSERT INTO field_reports AS f(id,observed_at,received_at,revision,observation,call_id,evidence)
 SELECT $1,$2,now(),$3,$4::jsonb,p.id,
   jsonb_strip_nulls(jsonb_build_object('line',p.report->>'line','issuedAt',p.issued_at,
    'modelVersion',p.model_version,'surface',p.report->>'surface',
    'baselineLine',p.inputs->'baseline'->>'line','station',p.station_id,'waveFt',p.inputs->'wave'->'wvht_ft','periodS',p.inputs->'wave'->'dpd_s',
    'windMph',s.wind_speed_mph,'windDir',s.wind_dir,'gustMph',s.wind_gust_mph,
    'snapshotAt',s.recorded_at,'tideFt',s.tide_predicted_ft,'peakAt',s.next_peak_at,'peakFt',s.next_peak_ft,
    'snapshotWaveFt',s.wave_height_ft,'snapshotPeriodS',s.dominant_period_s))
 FROM (VALUES (1)) AS anchor(dummy) LEFT JOIN prior p ON true LEFT JOIN snapshot s ON true
 ON CONFLICT (id) DO UPDATE SET revision=EXCLUDED.revision,observation=EXCLUDED.observation
 WHERE f.deleted_at IS NULL AND f.observed_at=EXCLUDED.observed_at
   AND f.observation->>'original'=EXCLUDED.observation->>'original'
   AND f.observation->>'source'=EXCLUDED.observation->>'source'
   AND (f.revision<EXCLUDED.revision OR (f.revision=EXCLUDED.revision AND f.observation=EXCLUDED.observation))
 RETURNING evidence`, id, o.ObservedAt, o.Revision, body).Scan(&evidence)
	return evidence, err
}
