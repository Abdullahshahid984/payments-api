#!/usr/bin/env node
"use strict";

/**
 * Checks a restored payments table before anyone points the app at it.
 *
 *   node scripts/verify-restore.js --table <restored-table> \
 *        [--source <source-table> --cutoff <ISO time used for the restore>]
 *
 * 1. Every item is internally consistent (schema, positive whole minor units,
 *    currency format, requestHash really is the hash of amount+currency).
 * 2. With --source and --cutoff: the restored table equals the source as it was
 *    at the cutoff. Nothing created before the cutoff is missing or changed, and
 *    nothing created after the cutoff leaked in.
 *
 * Read only. Exits 1 when any check fails.
 */

const { DynamoDBClient } = require("@aws-sdk/client-dynamodb");
const { DynamoDBDocumentClient, ScanCommand } = require("@aws-sdk/lib-dynamodb");
const { hashRequest } = require("../src/validate");

function arg(name) {
  const i = process.argv.indexOf(`--${name}`);
  return i > -1 ? process.argv[i + 1] : undefined;
}

const table = arg("table");
const source = arg("source");
const cutoff = arg("cutoff");
if (!table || (source && !cutoff)) {
  console.error("usage: verify-restore.js --table <restored> [--source <table> --cutoff <ISO time>]");
  process.exit(2);
}

const doc = DynamoDBDocumentClient.from(new DynamoDBClient({ region: process.env.AWS_REGION || "us-east-1" }));

async function scanAll(TableName) {
  const items = [];
  let ExclusiveStartKey;
  do {
    // ConsistentRead so we see exactly what is in the table, not a stale replica.
    const page = await doc.send(new ScanCommand({ TableName, ExclusiveStartKey, ConsistentRead: true }));
    items.push(...page.Items);
    ExclusiveStartKey = page.LastEvaluatedKey;
  } while (ExclusiveStartKey);
  return items;
}

function checkItem(item) {
  const problems = [];
  if (typeof item.idempotencyKey !== "string" || !item.idempotencyKey) problems.push("missing idempotencyKey");
  if (!/^pay_[0-9a-f-]{36}$/.test(item.paymentId || "")) problems.push("bad paymentId");
  if (!Number.isSafeInteger(item.amountMinor) || item.amountMinor <= 0) problems.push("amountMinor is not a positive whole number");
  if (!/^[A-Z]{3}$/.test(item.currency || "")) problems.push("bad currency");
  if (item.status !== "created") problems.push(`unexpected status ${item.status}`);
  if (Number.isNaN(Date.parse(item.createdAt))) problems.push("bad createdAt");
  if (Number.isSafeInteger(item.amountMinor) && item.requestHash !== hashRequest(item)) {
    problems.push("requestHash does not match amountMinor+currency (data was altered or corrupted)");
  }
  return problems;
}

(async () => {
  let failures = 0;
  const fail = (msg) => {
    failures += 1;
    console.log(`FAIL  ${msg}`);
  };

  const restored = await scanAll(table);
  console.log(`restored table ${table}: ${restored.length} items`);

  for (const item of restored) {
    const problems = checkItem(item);
    if (problems.length) fail(`${item.idempotencyKey}: ${problems.join("; ")}`);
  }
  if (failures === 0) console.log("ok    every item passes the integrity checks");

  if (source) {
    const cut = Date.parse(cutoff);
    const src = (await scanAll(source)).filter((i) => Date.parse(i.createdAt) <= cut);
    const srcByKey = new Map(src.map((i) => [i.idempotencyKey, i]));
    const resByKey = new Map(restored.map((i) => [i.idempotencyKey, i]));
    console.log(`source ${source} up to ${cutoff}: ${src.length} items`);

    for (const [k, s] of srcByKey) {
      const r = resByKey.get(k);
      if (!r) fail(`${k}: in source before cutoff but missing from restore`);
      else if (JSON.stringify(sortKeys(r)) !== JSON.stringify(sortKeys(s))) fail(`${k}: differs between source and restore`);
    }
    for (const [k, r] of resByKey) {
      if (Date.parse(r.createdAt) > cut) fail(`${k}: created after the cutoff but present in the restore`);
      if (!srcByKey.has(k)) fail(`${k}: in restore but not in source before cutoff`);
    }
    if (failures === 0) console.log("ok    restored table matches the source as of the cutoff");
  }

  console.log(failures === 0 ? "RESULT: restore verified" : `RESULT: ${failures} problem(s), do not use this table`);
  process.exit(failures === 0 ? 0 : 1);
})().catch((err) => {
  console.error(err);
  process.exit(2);
});

function sortKeys(o) {
  return Object.fromEntries(Object.entries(o).sort(([a], [b]) => a.localeCompare(b)));
}
