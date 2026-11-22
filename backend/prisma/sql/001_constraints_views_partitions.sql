-- =============================================================================
-- Applied right after the Prisma-generated migration (append to migration.sql or
-- run as a separate migration with `prisma migrate dev --create-only`).
-- =============================================================================

SET TIME ZONE 'UTC';

-- ---------------------------------------------------------------------------
-- 1. Human-readable sequential numbers (JOB-000001, ...). Gap-free is NOT
--    guaranteed (rolled back transactions consume values) — acceptable for
--    operations; invoices use a per-fiscal-year counter table instead.
-- ---------------------------------------------------------------------------
CREATE SEQUENCE IF NOT EXISTS seq_job_number START 1;
CREATE SEQUENCE IF NOT EXISTS seq_customer_number START 1;
CREATE SEQUENCE IF NOT EXISTS seq_appointment_number START 1;
CREATE SEQUENCE IF NOT EXISTS seq_quote_number START 1;
CREATE SEQUENCE IF NOT EXISTS seq_receipt_number START 1;
CREATE SEQUENCE IF NOT EXISTS seq_expense_number START 1;
CREATE SEQUENCE IF NOT EXISTS seq_claim_number START 1;
CREATE SEQUENCE IF NOT EXISTS seq_advance_number START 1;
CREATE SEQUENCE IF NOT EXISTS seq_employee_number START 1;

CREATE OR REPLACE FUNCTION next_doc_number(prefix text, seq regclass, width int DEFAULT 6)
RETURNS text LANGUAGE sql AS $$
  SELECT prefix || '-' || lpad(nextval(seq)::text, width, '0');
$$;

ALTER TABLE moving_jobs   ALTER COLUMN number SET DEFAULT next_doc_number('JOB', 'seq_job_number');
ALTER TABLE customers     ALTER COLUMN code   SET DEFAULT next_doc_number('CUS', 'seq_customer_number');
ALTER TABLE appointments  ALTER COLUMN number SET DEFAULT next_doc_number('APT', 'seq_appointment_number');
ALTER TABLE quotes        ALTER COLUMN number SET DEFAULT next_doc_number('QUO', 'seq_quote_number');
ALTER TABLE payments      ALTER COLUMN receipt_number SET DEFAULT next_doc_number('RCP', 'seq_receipt_number');
ALTER TABLE expenses      ALTER COLUMN number SET DEFAULT next_doc_number('EXP', 'seq_expense_number');
ALTER TABLE damage_claims ALTER COLUMN number SET DEFAULT next_doc_number('CLM', 'seq_claim_number');
ALTER TABLE cash_advances ALTER COLUMN number SET DEFAULT next_doc_number('ADV', 'seq_advance_number');
ALTER TABLE employees     ALTER COLUMN code   SET DEFAULT next_doc_number('EMP', 'seq_employee_number', 4);

-- Gap-free invoice counter per Ethiopian fiscal year (tax authority requirement).
CREATE TABLE IF NOT EXISTS invoice_counters (
  fiscal_year int PRIMARY KEY,
  last_value  int NOT NULL DEFAULT 0
);

-- ---------------------------------------------------------------------------
-- 2. CHECK constraints (money & data sanity)
-- ---------------------------------------------------------------------------
ALTER TABLE moving_jobs  ADD CONSTRAINT chk_job_price_nonneg      CHECK (agreed_price >= 0);
ALTER TABLE moving_jobs  ADD CONSTRAINT chk_job_window            CHECK (scheduled_end > scheduled_start);
ALTER TABLE moving_jobs  ADD CONSTRAINT chk_job_completed_has_ts  CHECK (status <> 'COMPLETED' OR completed_at IS NOT NULL);
ALTER TABLE moving_jobs  ADD CONSTRAINT chk_job_rating            CHECK (customer_rating IS NULL OR customer_rating BETWEEN 1 AND 5);
ALTER TABLE appointments ADD CONSTRAINT chk_appt_window           CHECK (scheduled_end > scheduled_start);
ALTER TABLE appointments ADD CONSTRAINT chk_appt_price            CHECK (estimated_price >= 0);
ALTER TABLE payments     ADD CONSTRAINT chk_payment_positive      CHECK (amount > 0);
ALTER TABLE payments     ADD CONSTRAINT chk_payment_target        CHECK (appointment_id IS NOT NULL OR job_id IS NOT NULL);
ALTER TABLE payment_allocations ADD CONSTRAINT chk_alloc_positive CHECK (amount > 0);
ALTER TABLE expenses     ADD CONSTRAINT chk_expense_positive      CHECK (amount > 0);
ALTER TABLE expenses     ADD CONSTRAINT chk_expense_period        CHECK (period_month BETWEEN 1 AND 12);
ALTER TABLE salary_records ADD CONSTRAINT chk_salary_amounts      CHECK (gross_salary >= 0 AND amount_paid >= 0 AND amount_paid <= net_payable);
ALTER TABLE salary_records ADD CONSTRAINT chk_salary_adjust_reason CHECK (adjustment_seq = 0 OR adjustment_reason IS NOT NULL);
ALTER TABLE cash_advances  ADD CONSTRAINT chk_advance_amounts     CHECK (amount_issued > 0 AND amount_returned >= 0);
ALTER TABLE fuel_logs    ADD CONSTRAINT chk_fuel_positive         CHECK (litres > 0 AND price_per_litre > 0);
ALTER TABLE gps_locations ADD CONSTRAINT chk_gps_lat              CHECK (latitude BETWEEN -90 AND 90);
ALTER TABLE gps_locations ADD CONSTRAINT chk_gps_lng              CHECK (longitude BETWEEN -180 AND 180);

-- Expense scope must match its category scope; employee required where category demands it.
CREATE OR REPLACE FUNCTION trg_expense_validate() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE c expense_categories%ROWTYPE;
BEGIN
  SELECT * INTO c FROM expense_categories WHERE id = NEW.category_id;
  IF c.scope <> NEW.scope THEN
    RAISE EXCEPTION 'Expense scope % does not match category % scope %', NEW.scope, c.code, c.scope;
  END IF;
  IF c.requires_employee AND NEW.employee_id IS NULL THEN
    RAISE EXCEPTION 'Category % requires an employee (bonuses/wages must be attributable)', c.code;
  END IF;
  IF c.requires_job AND NEW.job_id IS NULL THEN
    RAISE EXCEPTION 'Category % requires a job', c.code;
  END IF;
  IF c.requires_vehicle AND NEW.vehicle_id IS NULL THEN
    RAISE EXCEPTION 'Category % requires a vehicle', c.code;
  END IF;
  NEW.period_year  := EXTRACT(YEAR  FROM NEW.expense_date);
  NEW.period_month := EXTRACT(MONTH FROM NEW.expense_date);
  RETURN NEW;
END $$;
CREATE TRIGGER expense_validate BEFORE INSERT OR UPDATE ON expenses
  FOR EACH ROW EXECUTE FUNCTION trg_expense_validate();

-- ---------------------------------------------------------------------------
-- 3. Scheduling conflicts enforced by the DATABASE (not just the UI):
--    an employee / vehicle cannot hold two overlapping active assignments.
-- ---------------------------------------------------------------------------
ALTER TABLE job_assignments ADD CONSTRAINT excl_employee_overlap
  EXCLUDE USING gist (
    employee_id WITH =,
    tstzrange(window_start, window_end, '[)') WITH &&
  ) WHERE (status NOT IN ('DECLINED', 'REMOVED'));

ALTER TABLE moving_jobs ADD CONSTRAINT excl_vehicle_overlap
  EXCLUDE USING gist (
    vehicle_id WITH =,
    tstzrange(scheduled_start, scheduled_end, '[)') WITH &&
  ) WHERE (vehicle_id IS NOT NULL AND status NOT IN ('CANCELLED', 'COMPLETED') AND deleted_at IS NULL);

-- ---------------------------------------------------------------------------
-- 4. Immutability of approved financial rows + period lock
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_financial_immutable() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION '% rows are never deleted; create a reversal instead', TG_TABLE_NAME;
  END IF;
  IF OLD.status = 'APPROVED' AND NEW.status NOT IN ('APPROVED', 'VOIDED') THEN
    RAISE EXCEPTION 'Approved % cannot change status to %', TG_TABLE_NAME, NEW.status;
  END IF;
  IF OLD.status = 'APPROVED' AND NEW.amount <> OLD.amount THEN
    RAISE EXCEPTION 'Approved % amount is immutable; post an adjustment', TG_TABLE_NAME;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER expenses_immutable BEFORE UPDATE OR DELETE ON expenses FOR EACH ROW EXECUTE FUNCTION trg_financial_immutable();
CREATE TRIGGER payments_immutable BEFORE UPDATE OR DELETE ON payments FOR EACH ROW EXECUTE FUNCTION trg_financial_immutable();

CREATE OR REPLACE FUNCTION assert_period_open(d date) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM accounting_periods
             WHERE year = EXTRACT(YEAR FROM d) AND month = EXTRACT(MONTH FROM d) AND status = 'CLOSED') THEN
    RAISE EXCEPTION 'Accounting period %-% is closed', EXTRACT(YEAR FROM d), EXTRACT(MONTH FROM d)
      USING ERRCODE = 'P0001';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION trg_expense_period_lock() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN PERFORM assert_period_open(NEW.expense_date); RETURN NEW; END $$;
CREATE TRIGGER expenses_period_lock BEFORE INSERT OR UPDATE ON expenses
  FOR EACH ROW EXECUTE FUNCTION trg_expense_period_lock();

CREATE OR REPLACE FUNCTION trg_payment_period_lock() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN PERFORM assert_period_open((NEW.received_at AT TIME ZONE 'Africa/Addis_Ababa')::date); RETURN NEW; END $$;
CREATE TRIGGER payments_period_lock BEFORE INSERT ON payments
  FOR EACH ROW EXECUTE FUNCTION trg_payment_period_lock();

-- Audit log is append-only.
CREATE OR REPLACE FUNCTION trg_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION '% is append-only', TG_TABLE_NAME; END $$;
CREATE TRIGGER audit_logs_append_only BEFORE UPDATE OR DELETE ON audit_logs
  FOR EACH ROW EXECUTE FUNCTION trg_append_only();

-- ---------------------------------------------------------------------------
-- 5. Views required by the specification (daily_expenses / monthly_expenses)
--    projected from the single ledger => no double counting by construction.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW daily_expenses AS
  SELECT e.*, c.code AS category_code, c.name_en AS category_name_en, c.name_am AS category_name_am, c.kind
  FROM expenses e JOIN expense_categories c ON c.id = e.category_id
  WHERE e.scope = 'DAILY';

CREATE OR REPLACE VIEW monthly_expenses AS
  SELECT e.*, c.code AS category_code, c.name_en AS category_name_en, c.name_am AS category_name_am, c.kind
  FROM expenses e JOIN expense_categories c ON c.id = e.category_id
  WHERE e.scope = 'MONTHLY';

-- Net (reversal-aware) approved expenses. A VOIDED row and its reversal both drop out.
CREATE OR REPLACE VIEW v_expenses_effective AS
  SELECT e.*, c.code AS category_code, c.kind
  FROM expenses e JOIN expense_categories c ON c.id = e.category_id
  WHERE e.status = 'APPROVED' AND e.reversal_of_id IS NULL;

-- Customer cash per job (advance on appointment carries into the job).
CREATE OR REPLACE VIEW v_job_cash AS
  SELECT j.id AS job_id,
         COALESCE(SUM(CASE WHEN p.type = 'REFUND' THEN -p.amount ELSE p.amount END)
                  FILTER (WHERE p.status = 'APPROVED'), 0)::numeric(14,2) AS cash_received,
         COALESCE(SUM(p.amount) FILTER (WHERE p.status = 'APPROVED' AND p.type = 'ADVANCE'), 0)::numeric(14,2) AS advance_received
  FROM moving_jobs j
  LEFT JOIN payments p
    ON (p.job_id = j.id OR (p.job_id IS NULL AND p.appointment_id = j.appointment_id))
   AND NOT EXISTS (SELECT 1 FROM payment_allocations a WHERE a.payment_id = p.id)
  GROUP BY j.id
  UNION ALL
  SELECT a.job_id, SUM(a.amount)::numeric(14,2), 0::numeric(14,2)
  FROM payment_allocations a JOIN payments p ON p.id = a.payment_id AND p.status = 'APPROVED'
  GROUP BY a.job_id;

CREATE OR REPLACE VIEW v_job_financials AS
  SELECT j.id AS job_id, j.number, j.customer_id, j.status, j.completed_at,
         (j.completed_at AT TIME ZONE 'Africa/Addis_Ababa')::date AS completed_local_date,
         (j.agreed_price + j.price_adjustments_total)::numeric(14,2) AS revenue,
         COALESCE(SUM(c.cash_received), 0)::numeric(14,2)  AS cash_received,
         COALESCE(SUM(c.advance_received), 0)::numeric(14,2) AS advance_received,
         (j.agreed_price + j.price_adjustments_total - COALESCE(SUM(c.cash_received), 0))::numeric(14,2) AS outstanding
  FROM moving_jobs j LEFT JOIN v_job_cash c ON c.job_id = j.id
  WHERE j.deleted_at IS NULL
  GROUP BY j.id;

-- Direct cost per job (for job profitability). Materials consumption uses avg cost and is
-- informational: it is NOT part of P&L because the purchase already is.
CREATE OR REPLACE VIEW v_job_profitability AS
  SELECT f.job_id, f.number, f.revenue, f.completed_local_date,
         COALESCE((SELECT SUM(amount) FROM v_expenses_effective e WHERE e.job_id = f.job_id), 0)::numeric(14,2) AS direct_expenses,
         COALESCE((SELECT SUM(-m.quantity * m.unit_cost) FROM stock_movements m
                   WHERE m.job_id = f.job_id AND m.type IN ('JOB_CONSUMPTION','RETURN_FROM_JOB')), 0)::numeric(14,2) AS materials_cost,
         (f.revenue
           - COALESCE((SELECT SUM(amount) FROM v_expenses_effective e WHERE e.job_id = f.job_id), 0)
           - COALESCE((SELECT SUM(-m.quantity * m.unit_cost) FROM stock_movements m
                       WHERE m.job_id = f.job_id AND m.type IN ('JOB_CONSUMPTION','RETURN_FROM_JOB')), 0)
         )::numeric(14,2) AS contribution_margin
  FROM v_job_financials f;

-- Receivables aging (completed jobs with balance), measured from completion date.
CREATE OR REPLACE VIEW v_ar_aging AS
  SELECT f.*, cu.full_name AS customer_name, cu.primary_phone,
         (now() AT TIME ZONE 'Africa/Addis_Ababa')::date - f.completed_local_date AS days_outstanding,
         CASE
           WHEN (now() AT TIME ZONE 'Africa/Addis_Ababa')::date - f.completed_local_date <= 30 THEN '0-30'
           WHEN (now() AT TIME ZONE 'Africa/Addis_Ababa')::date - f.completed_local_date <= 60 THEN '31-60'
           WHEN (now() AT TIME ZONE 'Africa/Addis_Ababa')::date - f.completed_local_date <= 90 THEN '61-90'
           ELSE '90+'
         END AS bucket
  FROM v_job_financials f JOIN customers cu ON cu.id = f.customer_id
  WHERE f.status = 'COMPLETED' AND f.outstanding > 0;

-- ---------------------------------------------------------------------------
-- 6. GPS partitioning (monthly) + latest position per vehicle
--    Prisma created gps_locations as a plain table; convert it on first deploy.
-- ---------------------------------------------------------------------------
ALTER TABLE gps_locations RENAME TO gps_locations_unpartitioned;
CREATE TABLE gps_locations (LIKE gps_locations_unpartitioned INCLUDING DEFAULTS INCLUDING CONSTRAINTS)
  PARTITION BY RANGE (recorded_at);
ALTER TABLE gps_locations ADD PRIMARY KEY (id, recorded_at);
CREATE UNIQUE INDEX gps_locations_dedupe ON gps_locations (session_id, client_point_id, recorded_at);
CREATE INDEX gps_locations_vehicle_time ON gps_locations (vehicle_id, recorded_at DESC);
CREATE INDEX gps_locations_job_time ON gps_locations (job_id, recorded_at);
ALTER SEQUENCE gps_locations_id_seq OWNED BY gps_locations.id; -- keep the id sequence alive
DROP TABLE gps_locations_unpartitioned;

CREATE OR REPLACE FUNCTION ensure_gps_partition(month_start date) RETURNS void LANGUAGE plpgsql AS $$
DECLARE part text := 'gps_locations_' || to_char(month_start, 'YYYY_MM');
BEGIN
  EXECUTE format('CREATE TABLE IF NOT EXISTS %I PARTITION OF gps_locations FOR VALUES FROM (%L) TO (%L)',
                 part, month_start, (month_start + interval '1 month')::date);
END $$;
-- Create current + next 2 months; the scheduler calls ensure_gps_partition monthly,
-- and drops partitions older than settings.gps.retention_months.
SELECT ensure_gps_partition(date_trunc('month', now())::date);
SELECT ensure_gps_partition((date_trunc('month', now()) + interval '1 month')::date);
SELECT ensure_gps_partition((date_trunc('month', now()) + interval '2 month')::date);

-- ---------------------------------------------------------------------------
-- 7. Reporting indexes
-- ---------------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_jobs_completed_local
  ON moving_jobs (((completed_at AT TIME ZONE 'Africa/Addis_Ababa')::date)) WHERE status = 'COMPLETED';
CREATE INDEX IF NOT EXISTS idx_payments_received_local
  ON payments (((received_at AT TIME ZONE 'Africa/Addis_Ababa')::date));
