-- =============================================================================
-- Database-level business rule smoke test. Run against a DISPOSABLE database after
-- migrations + seed:   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f tests/sql/business-rules.smoke.sql
-- Everything runs in a transaction that is rolled back at the end.
-- =============================================================================
BEGIN;

CREATE OR REPLACE FUNCTION pg_temp.expect_error(sql text, fragment text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE sql;
  EXCEPTION WHEN OTHERS THEN
    IF position(fragment IN SQLERRM) = 0 THEN
      RAISE EXCEPTION 'Expected error containing "%", got "%"', fragment, SQLERRM;
    END IF;
    RAISE NOTICE 'OK (blocked): %', fragment;
    RETURN;
  END;
  RAISE EXCEPTION 'Expected failure containing "%" but statement succeeded: %', fragment, sql;
END $$;

CREATE OR REPLACE FUNCTION pg_temp.expect_eq(actual text, expected text, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF actual IS DISTINCT FROM expected THEN RAISE EXCEPTION '% : expected %, got %', label, expected, actual; END IF;
  RAISE NOTICE 'OK: % = %', label, actual;
END $$;

-- ---------- fixtures ----------
INSERT INTO users (id, username, password_hash, role_id, updated_at)
  SELECT '00000000-0000-0000-0000-0000000000a1', 'smoke_admin', 'x', id, now() FROM roles WHERE code = 'ADMIN';
INSERT INTO employees (id, full_name, phone, primary_role, updated_at) VALUES
  ('00000000-0000-0000-0000-0000000000e1', 'Driver One', '+251911000001', 'DRIVER', now()),
  ('00000000-0000-0000-0000-0000000000e2', 'Packer One', '+251911000002', 'PACKER', now());
INSERT INTO customers (id, full_name, primary_phone, customer_type, updated_at)
  VALUES ('00000000-0000-0000-0000-0000000000c1', 'Smoke Customer', '+251911000009', 'RESIDENTIAL', now());
INSERT INTO locations (id, address_text) VALUES
  ('00000000-0000-0000-0000-00000000001a', 'Bole'), ('00000000-0000-0000-0000-00000000001b', 'Piassa');
INSERT INTO vehicles (id, registration_number, name, type, updated_at)
  VALUES ('00000000-0000-0000-0000-0000000000f1', '3-A00001 AA', 'Truck 1', 'ISUZU_FSR', now());

-- Appointment with a 5,000 advance, then converted to a job agreed at 20,000.
INSERT INTO appointments (id, customer_id, scheduled_start, scheduled_end, pickup_location_id, destination_location_id, estimated_price, created_by_id, updated_at)
  VALUES ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000c1', '2026-11-20T05:00Z', '2026-11-20T11:00Z',
          '00000000-0000-0000-0000-00000000001a', '00000000-0000-0000-0000-00000000001b', 20000, '00000000-0000-0000-0000-0000000000a1', now());
INSERT INTO payments (customer_id, appointment_id, type, method, amount, received_at, received_by_id)
  VALUES ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000b1', 'ADVANCE', 'CASH', 5000, '2026-11-18T08:00Z', '00000000-0000-0000-0000-0000000000a1');
INSERT INTO moving_jobs (id, customer_id, appointment_id, scheduled_start, scheduled_end, pickup_location_id, destination_location_id, agreed_price, vehicle_id, created_by_id, updated_at)
  VALUES ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000b1', '2026-11-20T05:00Z', '2026-11-20T11:00Z',
          '00000000-0000-0000-0000-00000000001a', '00000000-0000-0000-0000-00000000001b', 20000, '00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000000a1', now());

SELECT pg_temp.expect_eq((SELECT (number ~ '^JOB-\d{6}$')::text FROM moving_jobs WHERE id = '00000000-0000-0000-0000-0000000000d1'), 'true', 'job number format');

-- ---------- money: revenue vs cash ----------
SELECT pg_temp.expect_eq((SELECT revenue::text FROM v_job_financials WHERE job_id = '00000000-0000-0000-0000-0000000000d1'), '20000.00', 'revenue');
SELECT pg_temp.expect_eq((SELECT cash_received::text FROM v_job_financials WHERE job_id = '00000000-0000-0000-0000-0000000000d1'), '5000.00', 'cash received (advance carried from appointment)');
SELECT pg_temp.expect_eq((SELECT outstanding::text FROM v_job_financials WHERE job_id = '00000000-0000-0000-0000-0000000000d1'), '15000.00', 'outstanding');

-- ---------- scheduling conflicts enforced by the database ----------
SELECT pg_temp.expect_error($$
  INSERT INTO moving_jobs (customer_id, scheduled_start, scheduled_end, pickup_location_id, destination_location_id, agreed_price, vehicle_id, created_by_id, updated_at)
  VALUES ('00000000-0000-0000-0000-0000000000c1', '2026-11-20T09:00Z', '2026-11-20T15:00Z', '00000000-0000-0000-0000-00000000001a', '00000000-0000-0000-0000-00000000001b',
          1000, '00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000000a1', now())$$, 'excl_vehicle_overlap');

INSERT INTO job_assignments (job_id, employee_id, role, window_start, window_end, assigned_by_id)
  VALUES ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000e1', 'DRIVER', '2026-11-20T05:00Z', '2026-11-20T11:00Z', '00000000-0000-0000-0000-0000000000a1');
INSERT INTO moving_jobs (id, customer_id, scheduled_start, scheduled_end, pickup_location_id, destination_location_id, agreed_price, created_by_id, updated_at)
  VALUES ('00000000-0000-0000-0000-0000000000d2', '00000000-0000-0000-0000-0000000000c1', '2026-11-20T10:00Z', '2026-11-20T14:00Z',
          '00000000-0000-0000-0000-00000000001a', '00000000-0000-0000-0000-00000000001b', 3000, '00000000-0000-0000-0000-0000000000a1', now());
SELECT pg_temp.expect_error($$
  INSERT INTO job_assignments (job_id, employee_id, role, window_start, window_end, assigned_by_id)
  VALUES ('00000000-0000-0000-0000-0000000000d2', '00000000-0000-0000-0000-0000000000e1', 'DRIVER', '2026-11-20T10:00Z', '2026-11-20T14:00Z', '00000000-0000-0000-0000-0000000000a1')$$,
  'excl_employee_overlap');

-- ---------- expense ledger rules ----------
SELECT pg_temp.expect_error($$
  INSERT INTO expenses (scope, category_id, job_id, amount, expense_date, period_year, period_month, payment_method, recorded_by_id, updated_at)
  SELECT 'MONTHLY', id, '00000000-0000-0000-0000-0000000000d1', 100, '2026-11-20', 0, 1, 'CASH', '00000000-0000-0000-0000-0000000000a1', now()
  FROM expense_categories WHERE code = 'STAIRS'$$, 'does not match category');

SELECT pg_temp.expect_error($$
  INSERT INTO expenses (scope, category_id, job_id, amount, expense_date, period_year, period_month, payment_method, recorded_by_id, updated_at)
  SELECT 'DAILY', id, '00000000-0000-0000-0000-0000000000d1', 300, '2026-11-20', 0, 1, 'CASH', '00000000-0000-0000-0000-0000000000a1', now()
  FROM expense_categories WHERE code = 'BONUS_DRIVER'$$, 'requires an employee');

INSERT INTO expenses (id, scope, category_id, job_id, employee_id, amount, expense_date, period_year, period_month, payment_method, status, recorded_by_id, updated_at)
  SELECT '00000000-0000-0000-0000-0000000000cc', 'DAILY', id, '00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000e1',
         300, '2026-11-20', 0, 1, 'CASH', 'APPROVED', '00000000-0000-0000-0000-0000000000a1', now()
  FROM expense_categories WHERE code = 'BONUS_DRIVER';
SELECT pg_temp.expect_eq((SELECT period_month::text FROM expenses WHERE id = '00000000-0000-0000-0000-0000000000cc'), '11', 'period derived by trigger');
SELECT pg_temp.expect_eq((SELECT count(*)::text FROM daily_expenses WHERE id = '00000000-0000-0000-0000-0000000000cc'), '1', 'visible in daily_expenses view');
SELECT pg_temp.expect_eq((SELECT count(*)::text FROM monthly_expenses WHERE id = '00000000-0000-0000-0000-0000000000cc'), '0', 'NOT visible in monthly_expenses view');

SELECT pg_temp.expect_error($$UPDATE expenses SET amount = 999 WHERE id = '00000000-0000-0000-0000-0000000000cc'$$, 'immutable');
SELECT pg_temp.expect_error($$DELETE FROM expenses WHERE id = '00000000-0000-0000-0000-0000000000cc'$$, 'never deleted');
SELECT pg_temp.expect_eq((SELECT contribution_margin::text FROM v_job_profitability WHERE job_id = '00000000-0000-0000-0000-0000000000d1'), '19700.00', 'job contribution margin');

-- ---------- period lock ----------
INSERT INTO accounting_periods (year, month, status) VALUES (2026, 10, 'CLOSED');
SELECT pg_temp.expect_error($$
  INSERT INTO expenses (scope, category_id, amount, expense_date, period_year, period_month, payment_method, recorded_by_id, updated_at)
  SELECT 'MONTHLY', id, 15000, '2026-10-15', 0, 1, 'BANK_TRANSFER', '00000000-0000-0000-0000-0000000000a1', now()
  FROM expense_categories WHERE code = 'HOUSE_RENT'$$, 'is closed');

-- ---------- money sanity ----------
SELECT pg_temp.expect_error($$
  INSERT INTO payments (customer_id, job_id, type, method, amount, received_at, received_by_id)
  VALUES ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000d1', 'PARTIAL', 'CASH', -5, now(), '00000000-0000-0000-0000-0000000000a1')$$, 'chk_payment_positive');

-- ---------- audit log is append-only ----------
INSERT INTO audit_logs (action, entity_type) VALUES ('TEST', 'smoke');
SELECT pg_temp.expect_error($$DELETE FROM audit_logs WHERE entity_type = 'smoke'$$, 'append-only');

ROLLBACK;
\echo 'ALL BUSINESS RULE CHECKS PASSED'
