"use strict";

const { DynamoDBClient } = require("@aws-sdk/client-dynamodb");
const { DynamoDBDocumentClient, PutCommand, GetCommand } = require("@aws-sdk/lib-dynamodb");

/**
 * Payment store backed by one DynamoDB table.
 *
 * Table design: partition key `idempotencyKey` (S). One item per payment.
 * The conditional put is what makes idempotency safe under concurrency: two
 * requests with the same key race on the same item, exactly one wins, the
 * other gets the winner's item back and decides between replay and conflict.
 */
function createDynamoStore({ tableName, endpoint, region, client }) {
  const doc =
    client ||
    DynamoDBDocumentClient.from(
      new DynamoDBClient({
        region,
        ...(endpoint ? { endpoint } : {}),
      }),
      { marshallOptions: { removeUndefinedValues: true } },
    );

  return {
    /**
     * Try to create the payment. Returns { created: true, item } when this call
     * wrote the item, or { created: false, item } with the existing item when the
     * idempotency key was already used.
     */
    async createIfAbsent(item) {
      try {
        await doc.send(
          new PutCommand({
            TableName: tableName,
            Item: item,
            ConditionExpression: "attribute_not_exists(idempotencyKey)",
            ReturnValuesOnConditionCheckFailure: "ALL_OLD",
          }),
        );
        return { created: true, item };
      } catch (err) {
        if (err && err.name === "ConditionalCheckFailedException") {
          // Prefer the item DynamoDB handed back, fall back to a consistent read.
          if (err.Item) {
            return { created: false, item: unmarshalItem(err.Item) };
          }
          const res = await doc.send(
            new GetCommand({
              TableName: tableName,
              Key: { idempotencyKey: item.idempotencyKey },
              ConsistentRead: true,
            }),
          );
          return { created: false, item: res.Item };
        }
        throw err;
      }
    },
  };
}

// err.Item comes back in DynamoDB wire format ({ S: "x" } / { N: "1" }).
function unmarshalItem(raw) {
  const out = {};
  for (const [k, v] of Object.entries(raw)) {
    if ("S" in v) out[k] = v.S;
    else if ("N" in v) out[k] = Number(v.N);
    else if ("BOOL" in v) out[k] = v.BOOL;
    else out[k] = v;
  }
  return out;
}

module.exports = { createDynamoStore };
