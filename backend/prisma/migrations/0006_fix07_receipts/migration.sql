-- CreateEnum
CREATE TYPE "ReceiptOwner" AS ENUM ('PAYMENT', 'EXPENSE', 'SALARY_PAYMENT');

-- CreateTable
CREATE TABLE "receipt_images" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "owner_type" "ReceiptOwner" NOT NULL,
    "owner_id" UUID NOT NULL,
    "storage_key" TEXT NOT NULL,
    "mime_type" TEXT NOT NULL,
    "size_bytes" INTEGER NOT NULL,
    "sha256" TEXT NOT NULL,
    "uploaded_by_id" UUID NOT NULL,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "removed_at" TIMESTAMPTZ(6),
    "removed_by_id" UUID,

    CONSTRAINT "receipt_images_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "receipt_images_storage_key_key" ON "receipt_images"("storage_key");

-- CreateIndex
CREATE INDEX "receipt_images_owner_type_owner_id_idx" ON "receipt_images"("owner_type", "owner_id");

