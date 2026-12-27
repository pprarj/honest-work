// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import test from "node:test";
import assert from "node:assert/strict";
import { build } from "esbuild";
import { fileURLToPath } from "node:url";

globalThis.window = { dispatchEvent() {} };
let selected = "";
globalThis.hwRecruitTestState = { get: () => selected, set: x => { selected = x; } };
const bundle = await build({
  entryPoints: [fileURLToPath(new URL("../src/views/RecruitView.tsx", import.meta.url))],
  bundle: true, write: false, format: "esm", platform: "node", jsx: "automatic",
  plugins: [{ name: "recruit-tree", setup(b) {
    b.onResolve({ filter: /^react(\/jsx-runtime)?$/ }, args => ({ path: args.path, namespace: "test-react" }));
    b.onLoad({ filter: /.*/, namespace: "test-react" }, args => ({ contents: args.path === "react" ?
      "export const useState = () => [globalThis.hwRecruitTestState.get(), globalThis.hwRecruitTestState.set];" :
      "export const jsx = (type, props, key) => ({type, props, key}); export const jsxs = jsx;" }));
  } }],
});
const { RecruitView } = await import("data:text/javascript;base64," + Buffer.from(bundle.outputFiles[0].text).toString("base64"));
function nodes(tree, predicate) {
  if (Array.isArray(tree)) return tree.flatMap(n => nodes(n, predicate));
  if (!tree || typeof tree !== "object") return [];
  return [...(predicate(tree) ? [tree] : []), ...nodes(tree.props.children, predicate)];
}
const candidates = [
  {spot: 7, name: "Miner Seven", profession: "Miner", tier: "apprentice", place: "Inn", price: 500},
  {spot: 3, name: "Hunter Three", profession: "hunter", tier: "veteran", place: "Huntsman", price: 4000},
  {spot: 9, name: "Miner Nine", profession: "miner", tier: "worker", place: "Inn", price: 1500},
];
const calls = [];
window.hwHireCandidate = text => calls.push(JSON.parse(text));
function render(list = candidates, canHire = true, employed = 0) {
  return RecruitView({ recruit: {cap: 3, candidates: list, canHire}, employed,
    sendOrder: (_, action, scope) => { calls.push(scope); action(); } });
}
const radios = tree => nodes(tree, n => n.type === "input" && n.props.type === "radio");
const hires = tree => nodes(tree, n => n.type === "button" && n.props["aria-label"]?.startsWith("Hire "));
test("Recruit radios preserve defaults, profession order, identity and hire payload", () => {
  selected = "";
  let tree = render();
  assert.equal(nodes(tree, n => n.type === "select").length, 0);
  assert.deepEqual(radios(tree).map(n => n.props.value), ["", "hunter", "miner"]);
  assert.equal(radios(tree)[0].props.checked, true);
  assert.equal(hires(tree).length, 3);
  const labels = nodes(tree, n => n.type === "label");
  assert.equal(labels.length, 3); // every native input is enclosed by its clickable label
  radios(tree)[2].props.onChange();
  tree = render();
  assert.deepEqual(hires(tree).map(n => n.props["aria-label"]), ["Hire Miner Seven", "Hire Miner Nine"]);
  hires(tree)[0].props.onClick();
  assert.deepEqual(calls, [{ action: "hire", spot: 7, name: "Miner Seven", hold: "" }, {spot: 7}]);
  tree = render(candidates.filter(c => c.spot !== 7));
  assert.equal(radios(tree)[2].props.checked, true);
  assert.deepEqual(hires(tree).map(n => n.props["aria-label"]), ["Hire Miner Nine"]);
  tree = render(candidates.filter(c => c.profession.toLowerCase() !== "miner"));
  assert.equal(hires(tree).length, 0); // existing active filter is not silently changed after hire
  radios(tree)[0].props.onChange();
  assert.equal(hires(render()).length, 3);
});
test("hotkey entry remains read-only; capacity and full filter remain enforced", () => {
  selected = "";
  assert.equal(hires(render(candidates, false)).length, 0);
  assert.ok(hires(render(candidates, true, 3)).every(n => n.props.disabled));
  assert.equal(radios(render([], false)).length, 1);
});
