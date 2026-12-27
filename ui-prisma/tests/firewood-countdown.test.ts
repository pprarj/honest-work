// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import test from "node:test";
import assert from "node:assert/strict";
import { hoursLeftText, initialTabFor, stateLine, pickupBlock, ESTIMATE_EXCEEDED, ESTIMATE_UNAVAILABLE } from "../src/model.ts";

test("expired and legacy Firewood keep the real state and reopen on the active worker", () => {
  for (const code of [ESTIMATE_EXCEEDED, ESTIMATE_UNAVAILABLE]) {
    for (const state of ["Traveling out", "At work", "Returning"]) {
      const worker: any = { slot: 1, hoursLeft: code, canIssue: false, state, name: "Belrand" };
      const line = stateLine(worker);
      assert.equal(line, `${state}, deadline unavailable`);
      assert.equal(line.includes("min left"), false);
      assert.deepEqual(initialTabFor([{ slot: 0, hoursLeft: -1, canIssue: true } as any, worker]), { tab: "worker", slot: 1 });
      assert.equal(pickupBlock(worker), "");
    }
  }
});

test("valid countdown and all pickup codes word the phase and keep the active selection", () => {
  // F40 etapa 14 (D444): the travel states count down to the promised time too.
  for (const state of ["Setting out", "Traveling out", "Returning"]) {
    assert.equal(stateLine({ state, hoursLeft: 0.5 } as any), `${state}, ~30 min left`);
  }
  assert.equal(stateLine({ state: "At work", hoursLeft: 0.5 } as any), "At work, ~30 min left");
  assert.equal(hoursLeftText(0.5), "~30 min left");
  assert.equal(hoursLeftText(2), "~2 h left");
  assert.equal(hoursLeftText(-1), "");
  assert.equal(hoursLeftText(0), ""); // A zero value never becomes five minutes.
  for (const code of [-2, -3, -4]) {
    const worker: any = { slot: 1, hoursLeft: code, canIssue: false, state: "Awaiting pickup at Tundra Homestead", name: "Belrand" };
    assert.equal(stateLine(worker), `${worker.state} - ${{ [-2]: "batch ready", [-3]: "too far to collect", [-4]: "empty batch" }[code]}`);
    assert.deepEqual(initialTabFor([worker]), { tab: "worker", slot: 1 });
    assert.equal(Boolean(pickupBlock(worker)), code === -3);
  }
});
test("the same saved promise words active snapshots, expiry and a legacy load", () => {
  const snapshots = [
    ["Setting out", 6.4, "Setting out, ~6 h left"],
    ["Traveling out", 4, "Traveling out, ~4 h left"],
    ["At work", 1.6, "At work, ~2 h left"],
    ["Returning", 0.4, "Returning, ~25 min left"],
    ["Finishing work", -7, "Finishing work"],
    ["Returning", -7, "Returning, finishing"],
    ["At work", -6, "At work, deadline unavailable"],
    ["Returning", 0, "Returning, deadline unavailable"],
    ["Returning", NaN, "Returning, deadline unavailable"],
    ["Awaiting pickup at Windpeak Inn", -2, "Awaiting pickup at Windpeak Inn - batch ready"],
  ] as const;
  for (const [state, hoursLeft, expected] of snapshots) {
    const row = { state, hoursLeft, canIssue: false, slot: 5 } as any;
    assert.equal(stateLine(row), expected);
    assert.deepEqual(initialTabFor([row]), { tab: "worker", slot: 5 });
    console.log("F41E3", JSON.stringify(row), "=>", expected);
  }
});
