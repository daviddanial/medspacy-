-- Fix 11: a GPS session carries its own upload token, so the truck's position keeps reaching the
-- server when the driver is logged out (or another user logs in on the same phone), until the job ends.
ALTER TABLE "gps_tracking_sessions" ADD COLUMN "upload_token_hash" TEXT,
ADD COLUMN "upload_token_expires_at" TIMESTAMPTZ(6);

CREATE UNIQUE INDEX "gps_tracking_sessions_upload_token_hash_key" ON "gps_tracking_sessions"("upload_token_hash");
