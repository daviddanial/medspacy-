-- CreateEnum
CREATE TYPE "CrewTask" AS ENUM ('PACKING', 'LOADING', 'UNLOADING', 'UNPACKING', 'ASSEMBLY', 'OTHER');

-- CreateTable
CREATE TABLE "job_task_logs" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "job_id" UUID NOT NULL,
    "employee_id" UUID NOT NULL,
    "task" "CrewTask" NOT NULL,
    "started_at" TIMESTAMPTZ(6) NOT NULL,
    "ended_at" TIMESTAMPTZ(6),
    "start_source" TEXT NOT NULL,
    "note" TEXT,
    "latitude" DECIMAL(9,6),
    "longitude" DECIMAL(9,6),
    "recorded_by_id" UUID NOT NULL,
    "operation_id" TEXT NOT NULL,
    "voided_at" TIMESTAMPTZ(6),
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "job_task_logs_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "job_task_logs_operation_id_key" ON "job_task_logs"("operation_id");

-- CreateIndex
CREATE INDEX "job_task_logs_job_id_started_at_idx" ON "job_task_logs"("job_id", "started_at");

-- CreateIndex
CREATE INDEX "job_task_logs_employee_id_started_at_idx" ON "job_task_logs"("employee_id", "started_at");

-- AddForeignKey
ALTER TABLE "job_task_logs" ADD CONSTRAINT "job_task_logs_job_id_fkey" FOREIGN KEY ("job_id") REFERENCES "moving_jobs"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

