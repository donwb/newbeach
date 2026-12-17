-- One regional nowcast per issuance. No private data belongs in this table.
CREATE TABLE surf_calls (
    id BIGSERIAL PRIMARY KEY,
    issued_at TIMESTAMPTZ NOT NULL,
    valid_until TIMESTAMPTZ NOT NULL,
    scope TEXT NOT NULL,
    model_version TEXT NOT NULL,
    station_id TEXT NOT NULL,
    inputs JSONB NOT NULL,
    report JSONB NOT NULL,
    UNIQUE (scope, issued_at)
);

-- A deleted row retains only an opaque ID and deletion time. This prevents
-- an offline client replaying a queued PUT after a successful delete.
CREATE TABLE field_reports (
    id UUID PRIMARY KEY,
    received_at TIMESTAMPTZ,
    observed_at TIMESTAMPTZ,
    revision BIGINT,
    observation JSONB,
    call_id BIGINT REFERENCES surf_calls(id),
    evidence JSONB,
    deleted_at TIMESTAMPTZ
);
CREATE INDEX field_reports_observed ON field_reports (observed_at) WHERE deleted_at IS NULL;
