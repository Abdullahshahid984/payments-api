"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const { createApp } = require("../src/app");
const { createDynamoStore } = require("../src/store");
const { validatePayment } = require("../src/validate");

// A tiny in-memory fake that behaves like DynamoDB's conditional PutItem, so the
// real store code (including its error handling) is what the tests exercise.
function fakeDocClient() {
  const items = new Map();
  return {
    items,
    async send(command) {
      const name = command.constructor.name;
      const input = command.input;
      if (name === "PutCommand") {
        const key = input.Item.idempotencyKey;
        if (input.ConditionExpression && items.has(key)) {
          const err = new Error("conditional check failed");
          err.name = "ConditionalCheckFailedException";
          // Real DynamoDB returns the old item in wire format.
          err.Item = Object.fromEntries(
            Object.entries(items.get(key)).map(([k, v]) => [k, typeof v === "number" ? { N: String(v) } : { S: v }]),
          );
          throw err;
        }
        items.set(key, { ...input.Item });
        return {};
      }
      if (name === "GetCommand") {
        return { Item: items.get(input.Key.idempotencyKey) };
      }
      throw new Error(`unexpected command ${name}`);
    },
  };
}

async function withServer(fn) {
  const client = fakeDocClient();
  const store = createDynamoStore({ tableName: "t", client });
  const server = createApp({ store }).listen(0);
  const base = `http://127.0.0.1:${server.address().port}`;
  try {
    await fn({ base, client });
  } finally {
    await new Promise((r) => server.close(r));
  }
}

function post(base, body, key = "key-1", raw = false) {
  return fetch(`${base}/payments`, {
    method: "POST",
    headers: { "content-type": "application/json", ...(key ? { "Idempotency-Key": key } : {}) },
    body: raw ? body : JSON.stringify(body),
  });
}

test("GET /health returns ok", async () => {
  await withServer(async ({ base }) => {
    const res = await fetch(`${base}/health`);
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { status: "ok" });
  });
});

test("creates a payment", async () => {
  await withServer(async ({ base, client }) => {
    const res = await post(base, { amountMinor: 1250, currency: "USD" });
    assert.equal(res.status, 201);
    const body = await res.json();
    assert.match(body.id, /^pay_/);
    assert.equal(body.amountMinor, 1250);
    assert.equal(body.currency, "USD");
    assert.equal(client.items.size, 1);
  });
});

test("same key and same body returns the first answer, stores once", async () => {
  await withServer(async ({ base, client }) => {
    const first = await post(base, { amountMinor: 500, currency: "EUR" });
    // different key order and whitespace must still count as the same body
    const second = await post(base, '{ "currency": "EUR",   "amountMinor": 500 }', "key-1", true);
    assert.equal(first.status, 201);
    assert.equal(second.status, 201);
    assert.equal(second.headers.get("idempotent-replayed"), "true");
    assert.deepEqual(await second.json(), await first.json());
    assert.equal(client.items.size, 1);
  });
});

test("same key with a different body is rejected with 422", async () => {
  await withServer(async ({ base }) => {
    await post(base, { amountMinor: 500, currency: "EUR" });
    const res = await post(base, { amountMinor: 501, currency: "EUR" });
    assert.equal(res.status, 422);
    assert.equal((await res.json()).error, "idempotency_key_reused");
  });
});

test("concurrent requests with one key create exactly one payment", async () => {
  await withServer(async ({ base, client }) => {
    const results = await Promise.all(
      Array.from({ length: 10 }, () => post(base, { amountMinor: 700, currency: "GBP" }, "race-key")),
    );
    const bodies = await Promise.all(results.map((r) => r.json()));
    assert.ok(results.every((r) => r.status === 201));
    assert.equal(new Set(bodies.map((b) => b.id)).size, 1);
    assert.equal(client.items.size, 1);
  });
});

test("requires an Idempotency-Key", async () => {
  await withServer(async ({ base }) => {
    const res = await post(base, { amountMinor: 100, currency: "USD" }, null);
    assert.equal(res.status, 400);
    assert.equal((await res.json()).error, "invalid_idempotency_key");
  });
});

test("rejects bad amounts and currencies", async () => {
  await withServer(async ({ base }) => {
    const bad = [
      { amountMinor: 12.34, currency: "USD" }, // not whole minor units
      { amountMinor: "1200", currency: "USD" }, // string
      { amountMinor: 0, currency: "USD" },
      { amountMinor: -5, currency: "USD" },
      { amountMinor: 1e15, currency: "USD" },
      { amountMinor: 100, currency: "usd" },
      { amountMinor: 100, currency: "US" },
      { amountMinor: 100 },
      {},
      [],
    ];
    for (const [i, body] of bad.entries()) {
      const res = await post(base, body, `bad-${i}`);
      assert.equal(res.status, 400, `expected 400 for ${JSON.stringify(body)}`);
    }
  });
});

test("rejects malformed JSON with 400, not 500", async () => {
  await withServer(async ({ base }) => {
    const res = await post(base, "{not json", "k", true);
    assert.equal(res.status, 400);
  });
});

test("validatePayment accepts a valid body", () => {
  assert.deepEqual(validatePayment({ amountMinor: 1, currency: "JPY" }), {
    ok: true,
    value: { amountMinor: 1, currency: "JPY" },
  });
});
