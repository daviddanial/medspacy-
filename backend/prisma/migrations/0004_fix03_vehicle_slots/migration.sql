-- CreateEnum
CREATE TYPE "SlotPart" AS ENUM ('MORNING', 'AFTERNOON');

-- CreateTable
CREATE TABLE "vehicle_slot_bookings" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "vehicle_id" UUID NOT NULL,
    "service_date" DATE NOT NULL,
    "part" "SlotPart" NOT NULL,
    "appointment_id" UUID NOT NULL,
    "job_id" UUID,
    "booked_by_id" UUID NOT NULL,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "released_at" TIMESTAMPTZ(6),
    "release_reason" TEXT,

    CONSTRAINT "vehicle_slot_bookings_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "vehicle_blocks" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "vehicle_id" UUID NOT NULL,
    "from_date" DATE NOT NULL,
    "to_date" DATE NOT NULL,
    "part" "SlotPart",
    "reason" TEXT NOT NULL,
    "created_by_id" UUID NOT NULL,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "removed_at" TIMESTAMPTZ(6),

    CONSTRAINT "vehicle_blocks_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "vehicle_slot_bookings_service_date_part_idx" ON "vehicle_slot_bookings"("service_date", "part");

-- CreateIndex
CREATE INDEX "vehicle_slot_bookings_appointment_id_idx" ON "vehicle_slot_bookings"("appointment_id");

-- CreateIndex
CREATE INDEX "vehicle_blocks_vehicle_id_from_date_idx" ON "vehicle_blocks"("vehicle_id", "from_date");

-- AddForeignKey
ALTER TABLE "vehicle_slot_bookings" ADD CONSTRAINT "vehicle_slot_bookings_vehicle_id_fkey" FOREIGN KEY ("vehicle_id") REFERENCES "vehicles"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "vehicle_slot_bookings" ADD CONSTRAINT "vehicle_slot_bookings_appointment_id_fkey" FOREIGN KEY ("appointment_id") REFERENCES "appointments"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "vehicle_blocks" ADD CONSTRAINT "vehicle_blocks_vehicle_id_fkey" FOREIGN KEY ("vehicle_id") REFERENCES "vehicles"("id") ON DELETE RESTRICT ON UPDATE CASCADE;


-- Fix 03: a vehicle half-day can be held by only ONE active booking (race-proof).
CREATE UNIQUE INDEX "uq_vehicle_slot_active" ON "vehicle_slot_bookings" ("vehicle_id", "service_date", "part") WHERE "released_at" IS NULL;
ALTER TABLE "vehicle_blocks" ADD CONSTRAINT "chk_block_range" CHECK ("to_date" >= "from_date");
-- Slot settings (Addis wall-clock). Editable in Settings → Booking.
INSERT INTO "application_settings" ("key", "value", "updated_at")
VALUES ('booking.slot_windows', '{"MORNING":{"start":"07:00","end":"12:30"},"AFTERNOON":{"start":"13:00","end":"18:30"}}', now())
ON CONFLICT ("key") DO NOTHING;
