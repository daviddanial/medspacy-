-- AlterEnum
ALTER TYPE "NotificationType" ADD VALUE 'AUTO_CLOSED';

-- AlterTable
ALTER TABLE "appointments" ADD COLUMN     "auto_close_kind" TEXT,
ADD COLUMN     "auto_closed_at" TIMESTAMPTZ(6);

-- AlterTable
ALTER TABLE "moving_jobs" ADD COLUMN     "auto_close_from_status" TEXT,
ADD COLUMN     "auto_close_kind" TEXT,
ADD COLUMN     "auto_closed_at" TIMESTAMPTZ(6);

-- CreateTable
CREATE TABLE "live_shares" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "token_hash" TEXT NOT NULL,
    "vehicle_id" UUID NOT NULL,
    "job_id" UUID,
    "until_job_ends" BOOLEAN NOT NULL DEFAULT false,
    "expires_at" TIMESTAMPTZ(6) NOT NULL,
    "revoked_at" TIMESTAMPTZ(6),
    "created_by_id" UUID NOT NULL,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "last_viewed_at" TIMESTAMPTZ(6),
    "view_count" INTEGER NOT NULL DEFAULT 0,

    CONSTRAINT "live_shares_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "live_shares_token_hash_key" ON "live_shares"("token_hash");

-- CreateIndex
CREATE INDEX "live_shares_vehicle_id_idx" ON "live_shares"("vehicle_id");

-- CreateIndex
CREATE INDEX "live_shares_expires_at_idx" ON "live_shares"("expires_at");

