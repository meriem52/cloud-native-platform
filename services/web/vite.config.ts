/// <reference types="vitest/config" />
import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";

// En développement, /api est relayé vers le gateway (tilt up ou docker compose : localhost:8080).
// En production, la console et l'API partagent l'origine du Gateway (HTTPRoute / et /api).
export default defineConfig({
  plugins: [react()],
  server: {
    proxy: { "/api": process.env.SHOPFLOW_API ?? "http://localhost:8080" },
  },
  test: {
    environment: "jsdom",
    globals: true,
    setupFiles: ["./src/test/setup.ts"],
    coverage: {
      provider: "v8",
      include: ["src/**/*.{ts,tsx}"],
      exclude: ["src/main.tsx", "src/test/**"],
      thresholds: { lines: 85, functions: 85, branches: 75, statements: 85 },
    },
  },
});
