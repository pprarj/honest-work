// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

// Fase 35 etapa 13 (D322): the quote with and without a bodyguard shown before the order. The fee is
// the one WOSK_Guards.ContractFee charges: a share of the contract cost rounded up, never under the floor.
// Run: node --test tests/*.test.ts   (Node 22.18+ strips the types itself)
import test from "node:test";
import assert from "node:assert/strict";
import { contractRange, durationText, firewoodQuoteMatches, firewoodRouteReady, guardFeeFor, guardedContractText } from "../src/model.ts";

const terms = { rate: 0.25, min: 40 };
const task = (over: Record<string, unknown> = {}) =>
  ({
    id: "mine_iron",
    profession: "miner",
    label: "Mine iron",
    minTier: "apprentice",
    minTierLabel: "Apprentice",
    hours: 6,
    batchMin: 2,
    batchMax: 4,
    incidentChance: 0.1,
    basePricePerUnit: 77.6219,
    ingredientCostPerUnit: 0,
    priceMultiplier: 1.0,
    ...over,
  }) as never;

test("GQ01 the fee is a quarter rounded up, with the floor of 40", () => {
  assert.equal(guardFeeFor(46, terms), 40); // 11.5 -> 12 -> floor
  assert.equal(guardFeeFor(160, terms), 40);
  assert.equal(guardFeeFor(161, terms), 41); // 40.25 -> 41
  assert.equal(guardFeeFor(400, terms), 100);
  console.log("MEDIDA GQ01 fee(46)=40 fee(161)=41 fee(400)=100");
});

test("GQ02 the guarded range is the contract range plus the fee at each end", () => {
  const t = task();
  const [lo, hi] = contractRange(t);
  const text = guardedContractText(t, terms);
  assert.equal(text, `With bodyguard: ~${lo + guardFeeFor(lo, terms)}-${hi + guardFeeFor(hi, terms)} gold`);
  console.log("MEDIDA GQ02", text);
});

test("GQ03 no terms, no price, or the firewood: no guarded line", () => {
  assert.equal(guardedContractText(task(), undefined), "");
  assert.equal(guardedContractText(task({ basePricePerUnit: 0 }), terms), "");
  assert.equal(guardedContractText(task({ id: "labor_firewood" }), terms), "");
});

test("GQ04 firewood never presents a legacy total as work; other tasks keep their duration", () => {
  const wood = task({ id: "LABOR_FIREWOOD", hours: 1 });
  assert.equal(durationText(wood, undefined), "unavailable work");
  assert.equal(durationText(wood, undefined, { number: 72 }), "unavailable work");
  assert.equal(durationText(wood, undefined, { number: 93 }), "unavailable work");
  assert.equal(durationText(wood, undefined, { number: 0 }), "unavailable work");
  assert.equal(durationText(task({ hours: 6 }), undefined, { number: 93 }), "6 h");
});

test("GQ05 a reopening accepts its own response and rejects a late response from the previous opening", () => {
  const quote = { action: "FirewoodQuote", slot: 1, code: "DEFERRED", arg: "7322|0.271|0.9|1.442|FW2|tundra_homestead|Skyrim.esm|0x000FE2AF|temporary_unavailable", number: 87 };
  assert.equal(firewoodQuoteMatches(quote, 1, "fw2"), true);
  assert.equal(firewoodQuoteMatches(quote, 1, "fw1"), false);
  assert.equal(firewoodQuoteMatches(quote, 0, "fw2"), false);
  assert.equal(firewoodQuoteMatches({ ...quote, action: "issue" }, 1, "fw2"), false);
  assert.equal(firewoodQuoteMatches(null, 1, "fw2"), false);
});

test("GQ06 a valid deferred route can issue while resource units and route validity remain independent", () => {
  const quote = { action: "firewoodquote", slot: 1, code: "DEFERRED", arg: "", number: 87 };
  assert.equal(firewoodRouteReady(quote), true);
  assert.equal(firewoodRouteReady({ ...quote, code: "READY" }), true);
  assert.equal(firewoodRouteReady({ ...quote, code: "NO_SELECTION" }), false);
  assert.equal(firewoodRouteReady({ ...quote, code: "UNAVAILABLE" }), false);
  assert.equal(firewoodRouteReady({ ...quote, number: 0 }), false);
  assert.equal(firewoodRouteReady(null), false);
});
