// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

// F40 etapa 7: a hold's housecarl refused as a follower (HOUSECARL) and a source of The Pale that
// resolves but is not ready (NOT_READY) have words of their own, never the raw id or the generic
// "nowhere in this hold" refusal. The NOT_READY of a collect order keeps its own words.
// Run: node --test tests/*.test.ts   (Node 22.18+ strips the types itself)
import test from "node:test";
import assert from "node:assert/strict";
import {
  SOURCE_NOT_READY_TEXT, followerRefusalText, isKnownReason, sourceTag, sourceText, wordOutcome,
} from "../src/model.ts";

const row = (reason: string) =>
  ({ taskId: "pale_goat", veins: -2, units: 0, reason, place: "", backInHours: 0 }) as never;
const outcome = (action: string, code: string, arg: string) =>
  ({ action, code, arg, number: 0, slot: 0 }) as never;

test("F40E7T01 HOUSECARL refusal is worded, never the raw id", () => {
  for (const id of ["HOUSECARL", "Housecarl", "housecarl"]) {
    const text = followerRefusalText(id);
    console.log("MEDIDA F40E7T01", JSON.stringify(id), "->", text);
    assert.match(text, /housecarl/i);
    assert.match(text, /post/);
    assert.doesNotMatch(text, /Cannot be hired \(/);
  }
  assert.equal(followerRefusalText("SOMETHING_NEW"), "Cannot be hired (SOMETHING_NEW)");
});

test("F40E7T02 NOT_READY source refusal has its own words and says no gold was charged", () => {
  for (const c of ["NOT_READY", "Not_Ready", "not_ready"]) {
    const said = wordOutcome(outcome("issue", "SOURCE", c), "Una");
    console.log("MEDIDA F40E7T02", JSON.stringify(c), "->", said.text);
    assert.equal(said.text, SOURCE_NOT_READY_TEXT);
    assert.equal(said.ok, false);
    assert.notEqual(said.text, "There is nowhere in this hold to do this work.");
  }
  assert.match(SOURCE_NOT_READY_TEXT, /no gold was charged/);
});

test("F40E7T03 a NOT_READY source row is a known reason with its own tag and line", () => {
  const r = row("NOT_READY");
  assert.equal(isKnownReason(r), true);
  assert.deepEqual(sourceTag(r, false, true), { label: "Not ready", tone: "held" });
  const line = sourceText(r, "The Pale", "herbalist");
  console.log("MEDIDA F40E7T03", line);
  assert.equal(line, "the grounds in The Pale are not ready now - try again later");
  assert.doesNotMatch(line, /NOT_READY/);
});

test("F40E7T04 the NOT_READY of a collect order does not change", () => {
  assert.equal(wordOutcome(outcome("collect", "NOT_READY", "TRAVELING_TO"), "Una").text, "Una is still on the way to the source.");
  assert.equal(wordOutcome(outcome("collect", "NOT_READY", "WORKING"), "Una").text, "Una is still working at the source.");
  assert.equal(wordOutcome(outcome("collect", "NOT_READY", "TRAVELING_BACK"), "Una").text, "Una is still on the way back.");
  assert.equal(wordOutcome(outcome("collect", "NOT_READY", "IDLE"), "Una").text, "Una has no batch to collect.");
});
