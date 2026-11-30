"use strict";

const { createApp, log } = require("./app");
const { createDynamoStore } = require("./store");

const port = Number(process.env.PORT || 3000);
const tableName = process.env.TABLE_NAME;

if (!tableName) {
  log("error", "missing TABLE_NAME");
  process.exit(1);
}

// PROVIDER_API_KEY is injected by ECS from Secrets Manager at task start.
// The app only checks that it is present. It is never logged.
if (process.env.REQUIRE_PROVIDER_API_KEY === "true" && !process.env.PROVIDER_API_KEY) {
  log("error", "missing PROVIDER_API_KEY");
  process.exit(1);
}

const store = createDynamoStore({
  tableName,
  region: process.env.AWS_REGION || "us-east-1",
  endpoint: process.env.DYNAMODB_ENDPOINT || undefined, // LocalStack for local runs
});

const server = createApp({ store }).listen(port, () => {
  log("info", "listening", { port, tableName });
});

// ECS sends SIGTERM on deploys and scale-in. Stop accepting new connections,
// let in-flight payments finish, then exit. ECS waits stopTimeout (30s) first.
function shutdown(signal) {
  log("info", "shutting_down", { signal });
  server.close(() => process.exit(0));
  setTimeout(() => process.exit(1), 25_000).unref();
}
process.on("SIGTERM", () => shutdown("SIGTERM"));
process.on("SIGINT", () => shutdown("SIGINT"));
