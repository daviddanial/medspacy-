import { defineConfig } from 'vitest/config';
export default defineConfig({
  test: {
    environment: 'node',
    include: ['tests/**/*.test.ts'],
    fileParallelism: false,
    env: {
      // Test-only values. API tests additionally need DATABASE_URL to a DISPOSABLE migrated+seeded database.
      NODE_ENV: 'test',
      PUBLIC_BASE_URL: 'http://localhost:8080',
      JWT_ACCESS_SECRET: 'test-access-secret-test-access-secret-0123456789',
      JWT_REFRESH_SECRET: 'test-refresh-secret-test-refresh-secret-012345678',
      DATA_ENCRYPTION_KEY: 'dGVzdC1rZXktdGVzdC1rZXktdGVzdC1rZXktdGVzdC0=',
    },
  },
});
