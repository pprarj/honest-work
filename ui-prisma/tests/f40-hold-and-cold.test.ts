// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

// F40 etapa 3B: a source of The Pale that cannot be checked from where the player stands
// (COLD_UNRESOLVED) has words of its own, and a task's "None here" row comes from the count of
// the worker's own hold, not from the Whiterun count.
// Run: node --test tests/*.test.ts   (Node 22.18+ strips the types itself)
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  COLD_UNRESOLVED_TEXT, holdSourceCount, isKnownReason, rowFor, sourceIndex, sourceTag, sourceText, wordOutcome,
} from "../src/model.ts";

const row = (reason: string) =>
  ({ taskId: "pale_salmon", veins: -2, units: 0, reason, place: "", backInHours: 0 }) as never;
const task = (over: Record<string, unknown>) =>
  ({ id: "pale_salmon", profession: "fisher", label: "Salmon", minTier: "apprentice", hours: 4,
    batchMin: 1, batchMax: 3, incidentChance: 0, basePricePerUnit: 5, ...over }) as never;

test("F40C01 COLD_UNRESOLVED refusal has its own words, never the generic SOURCE line", () => {
  for (const c of ["COLD_UNRESOLVED", "Cold_Unresolved", "cold_unresolved"]) {
    const said = wordOutcome({ action: "issue", code: "SOURCE", arg: c, number: 0, slot: 0 } as never, "Una");
    console.log("MEDIDA F40C01", JSON.stringify(c), "->", said.text);
    assert.equal(said.text, COLD_UNRESOLVED_TEXT);
    assert.equal(said.ok, false);
    assert.notEqual(said.text, "There is nowhere in this hold to do this work.");
  }
  assert.match(COLD_UNRESOLVED_TEXT, /no gold was charged/);
});

test("F40C02 a COLD_UNRESOLVED source row is a known reason with a tag and a line", () => {
  const r = row("COLD_UNRESOLVED");
  assert.equal(isKnownReason(r), true);
  assert.deepEqual(sourceTag(r, false, true), { label: "Out of sight", tone: "unknown" });
  const line = sourceText(r, "The Pale", "fisher");
  console.log("MEDIDA F40C02", line);
  assert.equal(line, "the grounds in The Pale cannot be checked from here - go near them");
  assert.doesNotMatch(line, /COLD_UNRESOLVED/);
});

test("F40C03 the None here row uses the worker's hold count", () => {
  const t = task({ holdSourcesByHold: { whiterun: 0, "the pale": 2 } });
  const index = sourceIndex([]);
  assert.equal(holdSourceCount(t, "The Pale"), 2);
  assert.equal(rowFor(index, t, "The Pale"), undefined, "The Pale has sources: no None row invented");
  assert.equal(rowFor(index, t, "Whiterun")?.reason, "NONE");
  assert.equal(rowFor(index, t, "")?.reason, "NONE", "no hold reads Whiterun, as WorkerHold does");
  assert.equal(holdSourceCount(t, "Falkreath"), 0, "a hold the DLL did not list has no source");
  // An older DLL sends only the Whiterun count: it is used as before.
  assert.equal(holdSourceCount(task({ holdSources: 0 }), "The Pale"), 0);
  assert.equal(holdSourceCount(task({}), "The Pale"), undefined);
});

test("F40C04 the contracts view hands the worker's hold to rowFor", () => {
  const view = readFileSync(new URL("../src/views/ContractsView.tsx", import.meta.url), "utf8");
  assert.equal((view.match(/rowFor\(index, t\)/g) ?? []).length, 0);
  assert.equal((view.match(/rowFor\(index, t, worker\.hold\)/g) ?? []).length, 2);
});
