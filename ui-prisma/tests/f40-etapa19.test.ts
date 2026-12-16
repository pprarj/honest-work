// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  emptyTierText, isPanelHotkey, offeredInHold, sourceTag, tierBands, type PanelHotkey,
} from "../src/model.ts";

const task = (id: string, minTier: string, counts?: Record<string, number>) => ({
  id, label: id, profession: "fisher", minTier, minTierLabel: minTier[0].toUpperCase() + minTier.slice(1),
  ...(counts ? { holdSourcesByHold: counts } : {}),
}) as any;

test("a task with no source in the hold is not offered there; an old DLL keeps every task", () => {
  const river = task("fish_river", "apprentice", { whiterun: 2, "the pale": 0 });
  assert.equal(offeredInHold(river, "Whiterun"), true);
  assert.equal(offeredInHold(river, "The Pale"), false);
  assert.equal(offeredInHold(river, "the pale"), false);
  assert.equal(offeredInHold(task("fish_river", "apprentice"), "The Pale"), true);
});

test("a tier the hold offers nothing at keeps its place and says so", () => {
  const tasks = [
    task("pale_salmon", "apprentice", { "the pale": 1 }),
    task("fish_river", "journeyman", { whiterun: 2, "the pale": 0 }),
    task("fish_cold", "journeyman", { whiterun: 1, "the pale": 0 }),
    task("fish_deep", "expert", { "the pale": 3 }),
  ];
  const bands = tierBands(tasks, "The Pale");
  assert.deepEqual(bands.map((b) => [b.label, b.offered.map((t) => t.id)]), [
    ["Apprentice", ["pale_salmon"]],
    ["Journeyman", []],
    ["Expert", ["fish_deep"]],
  ]);
  assert.equal(emptyTierText("The Pale"), "Nothing at this tier in The Pale");
  assert.equal(emptyTierText(""), "Nothing at this tier in this hold");
  assert.deepEqual(tierBands(tasks, "Whiterun").map((b) => b.offered.length), [0, 2, 0]);
});

test("the None here seal is gone; the momentary seals stay", () => {
  const none = { taskId: "fish_river", veins: 0, units: -1, reason: "NONE" } as any;
  assert.notEqual(sourceTag(none, false, true)?.label, "None here");
  const labels = ["DEPLETED", "OCCUPIED", "NOT_READY", "COLD_UNRESOLVED"].map((reason) =>
    sourceTag({ taskId: "x", veins: 0, units: 0, reason } as any, false, true)?.label);
  assert.deepEqual(labels, ["Worked out", "Held", "Not ready", "Out of sight"]);
  const src = ["model.ts", "views/ContractsView.tsx"].map((f) => readFileSync(new URL(`../src/${f}`, import.meta.url), "utf8"));
  for (const text of src) assert.ok(!/label: "None here"/.test(text));
  assert.match(src[1], /offeredInHold\(t, worker\.hold\)/);
  assert.match(src[1], /emptyTierText\(tierHold\)/);
});

const H: PanelHotkey = { scan: 0x23, vk: 0x48, key: "H", ctrl: false, shift: false, alt: false, pageCloses: true, host: "Magelight UI" };

test("the page closes on the panel key only where the host keeps it from the DLL", () => {
  assert.equal(isPanelHotkey({ keyCode: 0x48, key: "h" }, H), true);
  assert.equal(isPanelHotkey({ keyCode: 0, key: "H" }, H), true);
  assert.equal(isPanelHotkey({ keyCode: 0x48, key: "h", repeat: true }, H), false);
  assert.equal(isPanelHotkey({ keyCode: 0x47, key: "g" }, H), false);
  assert.equal(isPanelHotkey({ keyCode: 0x48, key: "h" }, { ...H, pageCloses: false, host: "Prisma UI" }), false);
  assert.equal(isPanelHotkey({ keyCode: 0x48, key: "h" }, null), false);
  // The configured modifiers must be held; others do not matter.
  const ctrlH = { ...H, ctrl: true };
  assert.equal(isPanelHotkey({ keyCode: 0x48, key: "h" }, ctrlH), false);
  assert.equal(isPanelHotkey({ keyCode: 0x48, key: "h", ctrlKey: true }, ctrlH), true);
  assert.equal(isPanelHotkey({ keyCode: 0x48, key: "H", shiftKey: true }, H), true);
  // A key with a long name matches by code only.
  const f5 = { ...H, scan: 0x3f, vk: 0x74, key: "F5" };
  assert.equal(isPanelHotkey({ keyCode: 0x74, key: "F5" }, f5), true);
  assert.equal(isPanelHotkey({ keyCode: 0, key: "F" }, f5), false);
});

test("the keydown handler closes on the key before the tab keys, after the typing guard", () => {
  const app = readFileSync(new URL("../src/App.tsx", import.meta.url), "utf8");
  const guard = app.indexOf("input, select, textarea");
  const close = app.indexOf('HostBridge.closePanel("hotkey")');
  const mods = app.indexOf("if (e.altKey || e.ctrlKey || e.metaKey) return;");
  assert.ok(guard > 0 && close > guard && mods > close);
  const bridge = readFileSync(new URL("../src/prisma-bridge.ts", import.meta.url), "utf8");
  assert.match(bridge, /window\.hwHotkey = \(payload/);
  assert.match(bridge, /closePanel\(how\?: "Esc" \| "hotkey"\)/);
});
