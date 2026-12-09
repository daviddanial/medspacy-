import { Router } from 'express';

/**
 * Fix 05 (A) — the app asks the server which features it has. If the APK is newer than the server
 * (e.g. the APK was updated but the backend was not deployed), screens show
 * "The server needs the v1.7 update" instead of a raw 404.
 */
export const API_VERSION = '1.14.0';
export const FEATURES = ['dashboard_roles', 'completion', 'map_pins', 'booking_slots', 'report_periods', 'pnl_periods', 'ledger', 'task_logs', 'calendar_cards', 'ledger_forms', 'receipts', 'reports_breakdown', 'auto_close', 'geo_resolve', 'live_shares', 'driver_start_any', 'vehicle_expenses', 'pnl_breakdown', 'truck_selection', 'vehicle_required', 'geo_route', 'live_polling', 'driver_map', 'gps_tracking_token', 'tracking_resume', 'without_gps', 'one_phone_users', 'driver_offers', 'same_day_offers', 'edit_booking', 'delete_booking'] as const;

export const metaRouter = Router();
metaRouter.get('/meta', (_req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  res.json({ apiVersion: API_VERSION, features: FEATURES, minAppVersion: '1.7.0' });
});
