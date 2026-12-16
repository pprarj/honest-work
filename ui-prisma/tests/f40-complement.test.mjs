// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import test from "node:test";
import assert from "node:assert/strict";
import { build } from "esbuild";
import { fileURLToPath } from "node:url";

const bundle = await build({
  entryPoints: [fileURLToPath(new URL("../src/views/ContractsView.tsx", import.meta.url))],
  bundle: true, write: false, format: "esm", platform: "node", jsx: "automatic",
  plugins: [{ name: "complement-tree", setup(builder) {
    builder.onResolve({ filter: /^(react|react\/jsx-runtime)$|^\.\.\/prisma-bridge$/ }, args => ({ path: args.path, namespace: "f40" }));
    builder.onLoad({ filter: /.*/, namespace: "f40" }, args => ({ contents:
      args.path === "react" ? "export const useState = value => [value, () => {}]; export const useEffect = () => {};" :
      args.path === "react/jsx-runtime" ? "export const Fragment = Symbol.for('fragment'); export const jsx = (type, props) => ({ type, props }); export const jsxs = jsx;" :
      "export const HW_OUTCOME_EVENT = 'quote'; export const HostBridge = { note() {}, issueContract() {} };"
    }));
  } }],
});
const { ContractsView } = await import("data:text/javascript;base64," + Buffer.from(bundle.outputFiles[0].text).toString("base64"));
function text(node) {
  if (Array.isArray(node)) return node.map(text).join("");
  if (node == null || typeof node === "boolean") return "";
  if (typeof node !== "object") return String(node);
  if (typeof node.type === "function") return text(node.type(node.props));
  return text(node.props.children);
}
function render(id, profession, hold, slots, quoteHold = hold) {
  const task = { id, profession, label: "Regional sample", minTier: "apprentice", minTierLabel: "Apprentice",
    hours: 10, batchMin: 6, batchMax: 10, incidentChance: .04, basePricePerUnit: 5, priceMultiplier: 1.9 };
  return text(ContractsView({ config: { tasks: [task], tiers: [] },
    worker: { slot: 0, hold, profession, tier: "apprentice", name: "Worker", state: "Available", canIssue: true },
    sources: { hold, sources: [{ taskId: id, veins: -2, units: slots, reason: slots > 0 ? "" : "DEPLETED" }] },
    miningQuotes: { hold: quoteHold, quotes: [{ taskId: id, minSlots: slots, maxSlots: slots, unitsPerSlot: 1 }] },
    sendOrder: () => {},
  }));
}
test("regional fish, goat and quarry quote the capped source rather than nominal stock", () => {
  for (const [id, profession] of [["pale_salmon","fisher"],["pale_goat","hunter"],["pale_stone","laborer"],["pale_clay","laborer"]]) {
    assert.match(render(id,profession,"The Pale",4), /Contract: ~38 gold/);
    assert.doesNotMatch(render(id,profession,"The Pale",0), /Contract: ~38 gold/);
    assert.doesNotMatch(render(id,profession,"The Pale",4,"Whiterun"), /Contract: ~38 gold/);
  }
});
test("new regional tasks do not change the legacy Whiterun task list", () => {
  assert.doesNotMatch(render("pale_salmon","fisher","Whiterun",4), /Regional sample/);
  assert.match(render("fish_river","fisher","Whiterun",4), /Regional sample/);
});
