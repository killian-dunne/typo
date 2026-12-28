import {DatabaseSync} from "node:sqlite";
import {readFileSync} from "node:fs";
import assert from "node:assert/strict";
import worker from "./worker.mjs";

const db = new DatabaseSync(":memory:");
db.exec(readFileSync(new URL("schema.sql", import.meta.url), "utf8"));
const DB = {prepare: sql => ({bind: value => ({run: () => db.prepare(sql).run(value)})})};
async function send(path, options = {}) {
  const request = new Request("https://example.org/" + path, {
    method: "POST", headers: {"User-Agent": "Typo"}, ...options
  });
  return (await worker.fetch(request, {DB})).status;
}
assert.equal(await send("first"), 204);
assert.equal(await send("weekly", {body: ""}), 204);
assert.equal(await send("weekly", {body: "unexpected"}), 400);
assert.equal(await send("weekly?text=unexpected"), 400);
assert.equal(await send("first", {method: "GET"}), 405);
assert.equal(await send("totals"), 404);
assert.equal(await send("first", {headers: {}}), 400);
const rows = db.prepare("SELECT * FROM weekly").all();
assert.equal(rows.length, 1);
assert.equal(rows[0].installs, 1);
assert.equal(rows[0].active, 2);
assert.equal(new Date(rows[0].monday).getUTCDay(), 1);
console.log("Weekly totals passed");
