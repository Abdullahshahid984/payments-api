"use strict";

const crypto = require("node:crypto");
const express = require("express");
const { validatePayment, validateIdempotencyKey, hashRequest } = require("./validate");

function log(level, msg, fields = {}) {
  // One JSON object per line so CloudWatch Logs Insights can query it.
  // Never log request bodies or secrets.
  process.stdout.write(JSON.stringify({ ts: new Date().toISOString(), level, msg, ...fields }) + "\n");
}

function paymentResponse(item) {
  return {
    id: item.paymentId,
    amountMinor: item.amountMinor,
    currency: item.currency,
    status: item.status,
    createdAt: item.createdAt,
  };
}

function createApp({ store }) {
  const app = express();
  app.disable("x-powered-by");
  app.use(express.json({ limit: "10kb" }));

  app.use((req, res, next) => {
    const start = process.hrtime.bigint();
    res.on("finish", () => {
      log("info", "request", {
        method: req.method,
        path: req.path,
        status: res.statusCode,
        ms: Number(process.hrtime.bigint() - start) / 1e6,
      });
    });
    next();
  });

  // Liveness only. It deliberately does not call DynamoDB: if the database has a
  // blip, we do not want the load balancer to mark every task unhealthy at once.
  app.get("/health", (_req, res) => {
    res.status(200).json({ status: "ok" });
  });

  app.post("/payments", async (req, res, next) => {
    try {
      const key = req.get("Idempotency-Key");
      if (!validateIdempotencyKey(key)) {
        return res.status(400).json({
          error: "invalid_idempotency_key",
          message: "Idempotency-Key header is required (1-128 printable characters, no spaces)",
        });
      }

      const parsed = validatePayment(req.body);
      if (!parsed.ok) {
        return res.status(400).json({ error: "invalid_request", details: parsed.errors });
      }

      const { amountMinor, currency } = parsed.value;
      const requestHash = hashRequest(parsed.value);

      const item = {
        idempotencyKey: key,
        requestHash,
        paymentId: `pay_${crypto.randomUUID()}`,
        amountMinor,
        currency,
        status: "created",
        createdAt: new Date().toISOString(),
      };

      const result = await store.createIfAbsent(item);

      if (result.created) {
        return res.status(201).json(paymentResponse(result.item));
      }

      if (result.item.requestHash !== requestHash) {
        return res.status(422).json({
          error: "idempotency_key_reused",
          message: "This Idempotency-Key was already used with a different request body",
        });
      }

      // Same key, same body: return the first answer unchanged.
      res.set("Idempotent-Replayed", "true");
      return res.status(201).json(paymentResponse(result.item));
    } catch (err) {
      next(err);
    }
  });

  // Malformed JSON and oversized bodies land here from express.json().
  // eslint-disable-next-line no-unused-vars
  app.use((err, _req, res, _next) => {
    if (err.type === "entity.parse.failed" || err.type === "entity.too.large") {
      return res.status(err.status || 400).json({ error: "invalid_request", message: err.message });
    }
    log("error", "unhandled_error", { name: err.name, message: err.message });
    return res.status(500).json({ error: "internal_error" });
  });

  return app;
}

module.exports = { createApp, log };
