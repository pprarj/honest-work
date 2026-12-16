// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import test from "node:test";
import assert from "node:assert/strict";
import {
  firewoodTag, holdGroups, keepSelection, pickForHold, stepHold, stepWorkerInHold,
  visibleTasks, workersInHold, holdMemoryKey,
} from "../src/model.ts";
import { contractPhoto } from "../src/contract-photos.ts";

const row = (slot: number, name: string, hold: string, extra: Record<string, unknown> = {}) => ({
  slot, name, hold, profession: "laborer", tier: "worker", canIssue: true, state: "Idle", ...extra,
}) as any;

// Hired in this order: Whiterun, The Pale, Whiterun, Falkreath.
const mixed = [
  row(0, "Asmund", "Whiterun"),
  row(1, "Thorvald", "The Pale", { canIssue: false, state: "Working" }),
  row(2, "Ragnar", "Whiterun"),
  row(3, "Hilde", "Falkreath"),
  row(4, "Brina", "The Pale"),
];

test("the hold bar follows the order of the first worker hired in each hold", () => {
  assert.deepEqual(holdGroups(mixed).map(g => [g.hold, g.workers.map(w => w.slot)]),
    [["Whiterun", [0, 2]], ["The Pale", [1, 4]], ["Falkreath", [3]]]);
});

test("the strip holds only the chosen hold's workers", () => {
  assert.deepEqual(workersInHold(mixed, "The Pale").map(w => w.name), ["Thorvald", "Brina"]);
  assert.deepEqual(workersInHold(mixed, "the pale").map(w => w.slot), [1, 4]);
  assert.deepEqual(workersInHold(mixed, null), []);
});

test("switching hold returns to the worker last chosen there, else the first", () => {
  const remembered = { [holdMemoryKey("The Pale")]: 4 };
  assert.equal(pickForHold(mixed, "The Pale", remembered, "worker"), 4);
  assert.equal(pickForHold(mixed, "Whiterun", remembered, "worker"), 0);
  // A remembered worker who left the hold no longer counts.
  assert.equal(pickForHold(mixed, "Whiterun", { whiterun: 9 }, "worker"), 0);
  // Contracts: the first who can take a contract.
  assert.equal(pickForHold(mixed, "The Pale", {}, "contracts"), 4);
  assert.equal(pickForHold(mixed, "The Pale", {}, "worker"), 1);
  assert.equal(pickForHold(mixed, "Hjaalmarch", {}, "worker"), null);
});

test("left and right change hold around the ends; up and down stay inside the hold", () => {
  assert.equal(stepHold(mixed, "Whiterun", 1), "The Pale");
  assert.equal(stepHold(mixed, "Falkreath", 1), "Whiterun");
  assert.equal(stepHold(mixed, "Whiterun", -1), "Falkreath");
  assert.equal(stepWorkerInHold(mixed, 1, 1), 4);
  assert.equal(stepWorkerInHold(mixed, 4, 1), 1);
  assert.equal(stepWorkerInHold(mixed, 0, -1), 2);
  assert.equal(stepWorkerInHold(mixed, 3, 1), 3);
});

test("a worker who leaves gives the selection to another of his hold", () => {
  const without = mixed.filter(w => w.slot !== 4);
  assert.equal(keepSelection(without, 4, "the pale"), 1);
  assert.equal(keepSelection(without, 2, "whiterun"), 2);
  assert.equal(keepSelection([], 2, "whiterun"), null);
});

// Worst case (break-ui): nine workers in three holds, a very long name, and an empty hold
// field, which is Whiterun.
test("worst case: nine workers in three holds, long name, empty hold is Whiterun", () => {
  const long = "Gunnhildr-Ysgramor-Stormcloak-Battle-Born-of-the-Northern-Wastes-Beyond-Winterhold";
  const nine = [
    row(0, long, ""), row(1, "A", "The Pale"), row(2, "B", "Falkreath"),
    row(3, "C", "Whiterun"), row(4, "D", "The Pale"), row(5, "E", "Falkreath"),
    row(6, "F", "  "), row(7, "G", "The Pale"), row(8, "H", "Falkreath"),
  ];
  const groups = holdGroups(nine);
  assert.deepEqual(groups.map(g => [g.hold, g.workers.length]), [["Whiterun", 3], ["The Pale", 3], ["Falkreath", 3]]);
  assert.ok(groups.every(g => g.workers.length <= 3));
  assert.equal(workersInHold(nine, "Whiterun")[0].name, long);
  assert.equal(pickForHold(nine, "Whiterun", {}, "worker"), 0);
  assert.equal(stepHold(nine, "Falkreath", 1), "Whiterun");
});

// The laborer catalog as the host lists it (00_core.json): id, label, minimum tier.
const laborer = [
  ["labor_firewood", "Firewood", "apprentice"],
  ["labor_stone", "Stone and clay", "worker"],
  ["labor_quarry_stone", "Quarry stone", "worker"],
  ["labor_clay_deposit", "Clay deposit", "worker"],
  ["labor_building_materials", "Building materials", "veteran"],
  ["labor_sawlog", "Sawlog", "master"],
  ["pale_stone", "Quarry stone", "worker"],
  ["pale_clay", "Clay deposit", "worker"],
].map(([id, label, minTier]) => ({ id, label, minTier, profession: "laborer" })) as any[];

const workerTier = (tasks: any[]) => tasks.filter(t => t.minTier === "worker").map(t => t.id);

test("The Pale, laborer level 2: one node per name, all regional", () => {
  // Before etapa 17 the level-2 band of The Pale listed five: the two split Whiterun tasks
  // and the three regional ones; etapa 18 (D468) took "Stone and clay" out of The Pale.
  const before = laborer.filter(t => !(t.id === "labor_stone"));
  assert.equal(workerTier(before).length, 4);
  const pale = visibleTasks(laborer, { profession: "laborer", hold: "The Pale" });
  assert.deepEqual(workerTier(pale), ["pale_stone", "pale_clay"]);
  const names = pale.map(t => t.label);
  assert.equal(new Set(names).size, names.length, "each name once per hold");
  // Whiterun keeps its own tasks and never sees the regional ones.
  const whiterun = visibleTasks(laborer, { profession: "laborer", hold: "Whiterun" });
  assert.deepEqual(workerTier(whiterun), ["labor_quarry_stone", "labor_clay_deposit"]);
});

test("every laborer node has a picture in every hold, the regional ones included", () => {
  for (const hold of ["Whiterun", "The Pale", "Falkreath"]) {
    for (const t of visibleTasks(laborer, { profession: "laborer", hold })) {
      assert.ok(contractPhoto(t.id), `${hold}: ${t.id} has no picture`);
    }
  }
  assert.equal(contractPhoto("pale_stone"), contractPhoto("labor_quarry_stone"));
  assert.equal(contractPhoto("pale_clay"), contractPhoto("labor_clay_deposit"));
});

test("the firewood seal follows the quote: a refusing quote never reads Available", () => {
  const available = { label: "Available", tone: "safe" as any };
  // Captured from boot 20261214-231755 (fw1): status NO_SELECTION, problem moved_destination.
  const refused = { action: "firewoodquote", slot: 1, code: "NO_SELECTION", number: 87,
    arg: "2190.328125|0.273089|0.900000|1.446178|fw1|windpeak_inn|Skyrim.esm|0x000876E1|moved_destination|0.273089|work_route_v1" };
  assert.deepEqual(firewoodTag(available, refused), { label: "Unavailable", tone: "none" });
  const deferred = { ...refused, code: "DEFERRED" };
  assert.deepEqual(firewoodTag(available, deferred), available);
  // F40 etapa 18 (D469): no quote yet waits with the button.
  assert.deepEqual(firewoodTag(available, null), { label: "Waiting", tone: "unknown" });
  const locked = { label: "Locked", tone: "muted" as any };
  assert.deepEqual(firewoodTag(locked, refused), locked);
});
