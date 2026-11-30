"use strict";

const crypto = require("node:crypto");

// Largest amount we accept: 10 billion major units in a 2 decimal currency.
// Well inside Number.MAX_SAFE_INTEGER so we never lose precision.
const MAX_AMOUNT_MINOR = 1_000_000_000_000;

const IDEMPOTENCY_KEY_RE = /^[\x21-\x7e]{1,128}$/; // printable ASCII, no spaces
const CURRENCY_RE = /^[A-Z]{3}$/;

/**
 * Validate the request body. Returns { ok: true, value } or { ok: false, errors }.
 * Amounts are whole minor units (cents, paisa...). 12.34 or "1200" are rejected.
 */
function validatePayment(body) {
  const errors = [];
  if (body === null || typeof body !== "object" || Array.isArray(body)) {
    return { ok: false, errors: ["body must be a JSON object"] };
  }

  const { amountMinor, currency } = body;

  if (typeof amountMinor !== "number" || !Number.isSafeInteger(amountMinor)) {
    errors.push("amountMinor must be an integer number of minor units");
  } else if (amountMinor <= 0) {
    errors.push("amountMinor must be greater than zero");
  } else if (amountMinor > MAX_AMOUNT_MINOR) {
    errors.push(`amountMinor must be at most ${MAX_AMOUNT_MINOR}`);
  }

  if (typeof currency !== "string" || !CURRENCY_RE.test(currency)) {
    errors.push("currency must be a 3 letter uppercase ISO 4217 code, e.g. USD");
  }

  if (errors.length > 0) return { ok: false, errors };
  return { ok: true, value: { amountMinor, currency } };
}

function validateIdempotencyKey(key) {
  return typeof key === "string" && IDEMPOTENCY_KEY_RE.test(key);
}

/**
 * Hash of the canonical request, so key order and whitespace in the JSON body
 * do not matter, but any change in amount or currency does.
 */
function hashRequest({ amountMinor, currency }) {
  return crypto
    .createHash("sha256")
    .update(JSON.stringify({ amountMinor, currency }))
    .digest("hex");
}

module.exports = {
  validatePayment,
  validateIdempotencyKey,
  hashRequest,
  MAX_AMOUNT_MINOR,
};
