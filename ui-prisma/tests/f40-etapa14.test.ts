// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import test from "node:test";
import assert from "node:assert/strict";
import {
  FINISHING,
  coldPlaceLabel,
  headerHold,
  hoursLeftText,
  initialTabFor,
  priceShortfallText,
  recruitEmployed,
  recruitSignedOff,
  sourceTag,
  sourceText,
  stateLine,
} from "../src/model.ts";

test("E14-A the Recruit tab counts and names only the agent's hold (D442)", () => {
  const workers: any[] = [{ hold: "Whiterun" }, { hold: "Whiterun" }, { hold: "The Pale" }];
  assert.equal(recruitEmployed(workers, { hired: 3, hold: "The Pale" }), 1);
  assert.equal(recruitEmployed(workers, { hired: 3, hold: "Whiterun" }), 2);
  assert.equal(recruitEmployed(workers, { hired: 3, hold: "" }), 3);
  assert.equal(headerHold("recruit", { hold: "The Pale" }, "Whiterun"), "The Pale");
  assert.equal(headerHold("contracts", { hold: "The Pale" }, "Whiterun"), "Whiterun");
  const signed = recruitSignedOff({ canHire: true, message: "Pick one", candidates: [1] } as any);
  assert.equal(signed?.canHire, false);
  assert.deepEqual((signed as any).candidates, [1]);
});

test("E14-B every state counts down to the promise; past it, finishing (D444)", () => {
  assert.equal(hoursLeftText(FINISHING), "finishing");
  for (const state of ["Setting out", "Traveling out", "At work", "Returning"]) {
    assert.equal(stateLine({ state, hoursLeft: 3 } as any), `${state}, ~3 h left`);
    assert.equal(stateLine({ state, hoursLeft: FINISHING } as any), `${state}, finishing`);
  }
  const late: any = { slot: 2, hoursLeft: FINISHING, canIssue: false, state: "Returning" };
  assert.deepEqual(initialTabFor([{ slot: 0, hoursLeft: -1, canIssue: true } as any, late]), { tab: "worker", slot: 2 });
});

test("E14-G out of sight says where the source is (D449)", () => {
  const salmon: any = { taskId: "pale_salmon", veins: -2, units: 0, reason: "COLD_UNRESOLVED", place: "dawnstar_water" };
  assert.equal(sourceText(salmon, "The Pale"), "The water by Dawnstar cannot be checked from here - go near it");
  assert.equal(sourceTag(salmon)?.label, "Out of sight");
  const bare: any = { ...salmon, place: "" };
  assert.equal(sourceText(bare, "The Pale"), "the grounds in The Pale cannot be checked from here - go near them");
  assert.equal(coldPlaceLabel("angas_mill"), "Anga's Mill");
  assert.equal(coldPlaceLabel("heljarchen_hall"), "Heljarchen Hall");
  assert.equal(coldPlaceLabel("some_new_place"), "Some New Place");
});

test("E14-H the price help speaks of dishes, grounds or veins by the source (D449)", () => {
  assert.match(priceShortfallText({ veins: -2, units: 3, place: "heljarchen_hall" } as any), /kitchen has few dishes/);
  assert.match(priceShortfallText({ veins: -2, units: 3, place: "" } as any), /grounds have little left/);
  assert.match(priceShortfallText({ veins: 4, units: 12 } as any), /few veins left/);
  assert.doesNotMatch(priceShortfallText({ veins: -2, units: 3, place: "heljarchen_hall" } as any), /vein/);
});

test("E14-C a built kitchen with its pot unloaded reads as available, never 'None here' (D445)", () => {
  const kitchen: any = { taskId: "cook_stew", veins: -2, units: 5, reason: "", place: "heljarchen_hall" };
  assert.equal(sourceTag(kitchen)?.label, "Available");
  assert.equal(sourceText(kitchen, "The Pale"), "~5 dish(es) left in the Heljarchen Hall kitchen");
});
