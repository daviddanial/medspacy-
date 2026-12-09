/**
 * Single source of truth for permission codes and the default role matrix.
 * Seeded into roles/permissions/role_permissions; admins can grant extra codes per user.
 */
export const P = {
  // dashboard & reports
  DASHBOARD_OPS: 'dashboard.ops.read', // operations counters (bookings, jobs, GPS) — office roles
  DASHBOARD_FINANCE: 'dashboard.finance.read', // money cards (expenses, income, profit/loss) — ADMIN only by default (Fix 01)
  FINANCE_REPORTS_READ: 'finance.reports.read',
  FINANCE_REPORTS_EXPORT: 'finance.reports.export',
  OPS_REPORTS_READ: 'ops.reports.read',
  // customers / sales
  CUSTOMERS_READ_ALL: 'customers.read.all',
  CUSTOMERS_WRITE: 'customers.write',
  QUOTES_WRITE: 'quotes.write',
  APPOINTMENTS_READ_ALL: 'appointments.read.all',
  APPOINTMENTS_WRITE: 'appointments.write',
  // jobs
  JOBS_READ_ALL: 'jobs.read.all',
  JOBS_READ_ASSIGNED: 'jobs.read.assigned',
  JOBS_WRITE: 'jobs.write',
  JOBS_ASSIGN: 'jobs.assign',
  JOBS_STATUS_UPDATE: 'jobs.status.update', // limited to assigned jobs unless JOBS_READ_ALL
  JOBS_COMPLETE_SUBMIT: 'jobs.complete.submit',
  JOBS_COMPLETE_APPROVE: 'jobs.complete.approve',
  JOBS_PRICE_READ: 'jobs.price.read',
  JOBS_ATTACHMENTS_WRITE: 'jobs.attachments.write',
  JOBS_TASKS_LOG: 'jobs.tasks.log', // Fix 05: optional crew task start/finish times
  // money in
  PAYMENTS_READ: 'payments.read',
  PAYMENTS_RECORD: 'payments.record',
  PAYMENTS_REVERSE: 'payments.reverse',
  INVOICES_WRITE: 'invoices.write',
  // money out
  EXPENSES_RECORD_JOB: 'expenses.record.job', // supervisor: own assigned jobs only
  EXPENSES_RECORD_ANY: 'expenses.record.any',
  EXPENSES_RECORD_VEHICLE: 'expenses.record.vehicle', // Fix 09: driver records fuel / oil / repair for the truck they drive
  EXPENSES_APPROVE: 'expenses.approve',
  EXPENSES_READ_ALL: 'expenses.read.all',
  SALARIES_READ: 'salaries.read',
  SALARIES_WRITE: 'salaries.write',
  CASH_ADVANCES_WRITE: 'cash_advances.write',
  PERIODS_CLOSE: 'periods.close',
  // fleet & gps
  VEHICLES_READ: 'vehicles.read',
  VEHICLES_WRITE: 'vehicles.write',
  GPS_LIVE_READ: 'gps.live.read',
  GPS_HISTORY_READ: 'gps.history.read',
  GPS_SELF_REPORT: 'gps.self.report',
  // inventory
  MATERIALS_WRITE: 'materials.write',
  MATERIALS_CONSUME: 'materials.consume',
  // people & admin
  EMPLOYEES_READ_ALL: 'employees.read.all',
  EMPLOYEES_WRITE: 'employees.write',
  USERS_MANAGE: 'users.manage',
  SETTINGS_MANAGE: 'settings.manage',
  AUDIT_READ: 'audit.read',
} as const;

export type PermissionCode = (typeof P)[keyof typeof P];

const ALL = Object.values(P);

export const ROLE_MATRIX: Record<string, PermissionCode[]> = {
  ADMIN: ALL,
  SUPERVISOR: [
    P.JOBS_READ_ASSIGNED, P.JOBS_STATUS_UPDATE, P.JOBS_COMPLETE_SUBMIT, P.JOBS_ATTACHMENTS_WRITE, P.JOBS_TASKS_LOG,
    P.EXPENSES_RECORD_JOB, P.EXPENSES_RECORD_VEHICLE, P.MATERIALS_CONSUME, P.GPS_SELF_REPORT, P.VEHICLES_READ,
    // Supervisors often collect the final balance on site; admin can revoke.
    P.PAYMENTS_RECORD, P.JOBS_PRICE_READ,
  ],
  DRIVER: [P.JOBS_READ_ASSIGNED, P.JOBS_STATUS_UPDATE, P.JOBS_COMPLETE_SUBMIT, P.JOBS_ATTACHMENTS_WRITE, P.GPS_SELF_REPORT, P.JOBS_TASKS_LOG, P.EXPENSES_RECORD_VEHICLE],
  PACKER: [P.JOBS_READ_ASSIGNED, P.JOBS_TASKS_LOG], // Fix 05: packers may (optionally) log task times
  ACCOUNTANT: [
    // Money on the dashboard is ADMIN-only by default; grant P.DASHBOARD_FINANCE per user if wanted.
    P.FINANCE_REPORTS_READ, P.FINANCE_REPORTS_EXPORT, P.PAYMENTS_READ, P.PAYMENTS_RECORD, P.INVOICES_WRITE,
    P.EXPENSES_READ_ALL, P.EXPENSES_RECORD_ANY, P.EXPENSES_APPROVE, P.SALARIES_READ, P.SALARIES_WRITE,
    P.JOBS_READ_ALL, P.JOBS_PRICE_READ, P.CUSTOMERS_READ_ALL, P.CASH_ADVANCES_WRITE,
  ],
  DISPATCHER: [
    P.DASHBOARD_OPS, P.JOBS_COMPLETE_APPROVE, // Fix 01: dispatcher confirms driver completions
    P.CUSTOMERS_READ_ALL, P.CUSTOMERS_WRITE, P.QUOTES_WRITE, P.APPOINTMENTS_READ_ALL, P.APPOINTMENTS_WRITE,
    P.JOBS_READ_ALL, P.JOBS_WRITE, P.JOBS_ASSIGN, P.VEHICLES_READ, P.GPS_LIVE_READ, P.EMPLOYEES_READ_ALL, P.OPS_REPORTS_READ,
  ],
};
