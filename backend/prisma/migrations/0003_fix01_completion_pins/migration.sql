-- CreateEnum
CREATE TYPE "PinSource" AS ENUM ('MAP_PIN', 'SEARCH_RESULT', 'DEVICE_GPS');

-- CreateEnum
CREATE TYPE "CompletionReviewStatus" AS ENUM ('PENDING', 'CONFIRMED', 'REJECTED');

-- AlterTable
ALTER TABLE "locations" ADD COLUMN     "landmark" TEXT,
ADD COLUMN     "pin_accuracy_m" DECIMAL(8,2),
ADD COLUMN     "pin_source" "PinSource",
ADD COLUMN     "pinned_by_id" UUID,
ALTER COLUMN "geofence_radius_m" SET DEFAULT 300;

-- CreateTable
CREATE TABLE "job_completions" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "job_id" UUID NOT NULL,
    "submitted_by_id" UUID NOT NULL,
    "submitted_at" TIMESTAMPTZ(6) NOT NULL,
    "pin_lat" DECIMAL(9,6) NOT NULL,
    "pin_lng" DECIMAL(9,6) NOT NULL,
    "pin_source" TEXT NOT NULL,
    "gps_lat" DECIMAL(9,6),
    "gps_lng" DECIMAL(9,6),
    "gps_accuracy_m" DECIMAL(8,2),
    "gps_recorded_at" TIMESTAMPTZ(6),
    "gps_is_mock" BOOLEAN NOT NULL DEFAULT false,
    "distance_to_destination_m" INTEGER,
    "pin_to_gps_m" INTEGER,
    "flags" TEXT[],
    "recipient_name" TEXT,
    "note" TEXT,
    "photo_keys" TEXT[],
    "status" "CompletionReviewStatus" NOT NULL DEFAULT 'PENDING',
    "reviewed_by_id" UUID,
    "reviewed_at" TIMESTAMPTZ(6),
    "confirmation_method" TEXT,
    "review_notes" TEXT,
    "called_number" TEXT,
    "operation_id" TEXT NOT NULL,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "job_completions_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "job_completions_operation_id_key" ON "job_completions"("operation_id");

-- CreateIndex
CREATE INDEX "job_completions_job_id_created_at_idx" ON "job_completions"("job_id", "created_at");

-- CreateIndex
CREATE INDEX "job_completions_status_idx" ON "job_completions"("status");

-- AddForeignKey
ALTER TABLE "job_completions" ADD CONSTRAINT "job_completions_job_id_fkey" FOREIGN KEY ("job_id") REFERENCES "moving_jobs"("id") ON DELETE RESTRICT ON UPDATE CASCADE;


-- Fix 01: the single admin dashboard permission is split into dashboard.ops.read / dashboard.finance.read.
-- Run `npm run seed` after this migration (idempotent) so roles receive the new permissions.
DELETE FROM "permissions" WHERE "code" = 'dashboard.admin.read';

-- Fix 01 backfill: jobs left in PENDING_APPROVAL by the old flow have no completion record, so the
-- dispatcher could not confirm them. Create one per job, flagged LEGACY_SUBMISSION, using the old
-- completion coordinates (or the destination pin). The flag forces a non-map verification method.
INSERT INTO "job_completions" ("job_id", "submitted_by_id", "submitted_at", "pin_lat", "pin_lng", "pin_source", "flags", "photo_keys", "note", "operation_id")
SELECT j."id", COALESCE(j."completed_by_id", j."created_by_id"), COALESCE(j."completed_at", j."updated_at"),
       COALESCE(j."completion_lat", d."latitude"), COALESCE(j."completion_lng", d."longitude"),
       'MANUAL_ADJUSTED', ARRAY['LEGACY_SUBMISSION'], ARRAY[]::text[], j."completion_notes", 'legacy-' || j."id"
FROM "moving_jobs" j JOIN "locations" d ON d."id" = j."destination_location_id"
WHERE j."status" = 'PENDING_APPROVAL'
  AND COALESCE(j."completion_lat", d."latitude") IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM "job_completions" c WHERE c."job_id" = j."id");
-- Legacy jobs with neither completion nor destination coordinates: send back so the driver finishes with a pin.
UPDATE "moving_jobs" j SET "status" = 'UNLOADING', "completed_at" = NULL
WHERE j."status" = 'PENDING_APPROVAL' AND NOT EXISTS (SELECT 1 FROM "job_completions" c WHERE c."job_id" = j."id");
