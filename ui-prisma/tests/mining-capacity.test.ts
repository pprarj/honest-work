// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import test from "node:test";
import assert from "node:assert/strict";
import { miningQuoteFor, quoteCostText } from "../src/model.ts";
import type { HwTaskInfo, HwTierInfo } from "../src/prisma-bridge.ts";

const task: HwTaskInfo = { id: "orichalcum", profession: "miner", label: "Orichalcum",
  minTier: "veteran", minTierLabel: "Veteran", hours: 72, batchMin: 10, batchMax: 16,
  incidentChance: .15, basePricePerUnit: 54, priceMultiplier: 2.2 };
const tier: HwTierInfo = { id: "veteran", profession: "miner", label: "Veteran", minContracts: 15, yieldMultiplier: 1.3 };
const quote = (minSlots: number, maxSlots = minSlots) => miningQuoteFor(task, tier, { minSlots, maxSlots, unitsPerSlot: 4 });

test("one vein: four units and 476 gold; a second one-vein source adds no capacity", () => {
  assert.deepEqual(quote(1), { units: [4, 4], cost: [476, 476] });
  assert.equal(quoteCostText(quote(1)!.cost), "Contract: ~476 gold");
});
test("full and mixed source capacities cover exactly the choices issuance can make", () => {
  assert.deepEqual(quote(5), { units: [13, 20], cost: [1545, 1545] });
  assert.deepEqual(quote(1, 5), { units: [4, 20], cost: [476, 1545] });
  assert.deepEqual(quote(99), quote(5));
});
test("exhaustion, missing quote and malformed source data never restore nominal quote", () => {
  assert.equal(quote(0), null);
  assert.equal(quote(5, 1), null);
  assert.equal(quote(1.5), null);
  assert.equal(miningQuoteFor(task, tier, undefined), null);
  assert.equal(miningQuoteFor(task, tier, { minSlots: 1, maxSlots: 1, unitsPerSlot: NaN }), null);
});
test("bodyguard fee applies to the capped charge", () => {
  assert.equal(quoteCostText(quote(1)!.cost, { rate: .25, min: 40 }), "With bodyguard: ~595 gold");
});
test("fresh availability changes the quote, leaving emission responsible for rechecking", () => {
  assert.deepEqual(quote(1), { units: [4, 4], cost: [476, 476] });
  assert.equal(quote(0), null);
  assert.deepEqual(quote(2), { units: [8, 8], cost: [951, 951] });
});
