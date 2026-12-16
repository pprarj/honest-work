// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import test from "node:test";
import assert from "node:assert/strict";
import {
  defaultTask, durationText, firewoodTag, noneText, recruitSignOn, sourceTag, sourceText, wordOutcome,
  FIREWOOD_PENDING_TEXT, SOURCE_UNREACHABLE_TEXT,
} from "../src/model.ts";
import { contractPhoto } from "../src/contract-photos.ts";

test("with no firewood quote yet the seal waits with the button", () => {
  const available = { label: "Available", tone: "open" as const };
  assert.deepEqual(firewoodTag(available, null), { label: "Waiting", tone: "unknown" });
  assert.deepEqual(firewoodTag(available, undefined), { label: "Waiting", tone: "unknown" });
  const locked = { label: "Locked", tone: "none" as const };
  assert.deepEqual(firewoodTag(locked, null), locked);
  const none = { label: "None here", tone: "none" as const };
  assert.deepEqual(firewoodTag(none, null), none);
  assert.equal(durationText({ id: "labor_firewood" } as any, undefined), FIREWOOD_PENDING_TEXT);
});

test("an unreachable plant reads Unavailable, worded, and refuses in words", () => {
  const row = { taskId: "herb_common", veins: -2, units: 0, reason: "UNREACHABLE" } as any;
  assert.deepEqual(sourceTag(row, false, true), { label: "Unavailable", tone: "none" });
  assert.match(sourceText(row, "The Pale", "herbalist"), /within a worker's reach/);
  const said = wordOutcome({ action: "issue", code: "SOURCE", arg: "UNREACHABLE", number: 0, slot: 0 } as any, "Thora");
  assert.equal(said.ok, false);
  assert.ok(said.text.includes(SOURCE_UNREACHABLE_TEXT));
});

test("the none sentence names the work beside an open source of the same trade", () => {
  assert.equal(noneText("fisher", "The Pale", true), "nothing to fish in The Pale");
  assert.equal(noneText("fisher", "The Pale", true, "River fish"), "no river fish in The Pale");
  const none = { taskId: "fish_river", veins: 0, units: -1, reason: "NONE" } as any;
  assert.equal(sourceText(none, "The Pale", "fisher", "River fish"), "no river fish in The Pale");
});

test("the default task has a source before one with none", () => {
  const tasks = [{ id: "fish_river", none: true }, { id: "pale_salmon", none: false }];
  assert.equal(defaultTask(tasks, () => false, (t) => t.none)?.id, "pale_salmon");
  assert.equal(defaultTask(tasks, (t) => t.id === "pale_salmon", (t) => t.none)?.id, "fish_river");
  assert.equal(defaultTask([] as typeof tasks, () => false, () => false), undefined);
});

test("only the agent's opening moves to Recruit; the lists of a hire do not", () => {
  let signedOn = false;
  const step = (d: { canHire?: boolean } | null) => {
    const r = recruitSignOn(signedOn, d);
    signedOn = r.signedOn;
    return r.open;
  };
  assert.equal(step({ canHire: true }), true);    // the agent opens the panel
  assert.equal(step({ canHire: true }), false);   // hire: first list
  assert.equal(step({ canHire: true }), false);   // hire: second list
  assert.equal(step({ canHire: false }), false);  // hotkey opening (sign taken off)
  assert.equal(step({ canHire: true }), true);    // the agent again
  assert.equal(step(null), false);
  assert.equal(step({ canHire: true }), true);
  // The panel hiding (hwPanelHidden) resets the sign-on in App.tsx; the next agent list opens.
  signedOn = false;
  assert.equal(step({ canHire: true }), true);
});

test("stone and clay left the catalog; its picture entry too", () => {
  assert.equal(contractPhoto("pale_stone_clay"), undefined);
  assert.equal(contractPhoto("pale_clay"), contractPhoto("labor_clay_deposit"));
});
