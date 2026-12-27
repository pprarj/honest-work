// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import test from "node:test";
import assert from "node:assert/strict";
import { build } from "esbuild";
import { fileURLToPath } from "node:url";
import { readFileSync } from "node:fs";
import { createHash } from "node:crypto";

const bundle = await build({
  entryPoints: [fileURLToPath(new URL("../src/views/ContractsView.tsx", import.meta.url))],
  bundle: true, write: false, format: "esm", platform: "node", jsx: "automatic",
  plugins: [{ name: "photo-tree", setup(b) {
    b.onResolve({ filter: /^(react|react\/jsx-runtime)$/ }, args => ({ path: args.path, namespace: "photo-test" }));
    b.onLoad({ filter: /.*/, namespace: "photo-test" }, args => ({ contents: args.path === "react" ?
      "export const useState = initial => [typeof initial === 'function' ? initial() : initial, () => {}]; export const useEffect = () => {};" :
      "export const Fragment = Symbol.for('fragment'); export const jsx = (type, props) => ({type, props}); export const jsxs = jsx;" }));
  } }],
});
globalThis.window = { dispatchEvent() {} };
const { ContractsView } = await import("data:text/javascript;base64," + Buffer.from(bundle.outputFiles[0].text).toString("base64"));
function expand(n) {
  if (Array.isArray(n)) return n.map(expand);
  if (!n || typeof n !== "object") return n;
  if (typeof n.type === "function") return expand(n.type(n.props));
  return {...n, props: {...n.props, children: expand(n.props.children)}};
}
function nodes(tree, predicate) {
  if (Array.isArray(tree)) return tree.flatMap(n => nodes(n, predicate));
  if (!tree || typeof tree !== "object") return [];
  return [...(predicate(tree) ? [tree] : []), ...nodes(tree.props.children, predicate)];
}
const hasClass = (n, cls) => n.props.className?.split(" ").includes(cls);
test("original hunting, cooking and fishing images appear in both Contracts placements", () => {
  for (const [id, profession, photo] of [["hunt_small", "hunter", "hunt-small"],
    ...["cook_simple", "cook_stew", "cook_fine", "cook_feast"].map(id => [id, "cook", "cooking"]),
    ...["fish_river", "fish_cold", "pale_salmon"].map(id => [id, "fisher", "fishing"])]) {
    const task = { id, profession, label: id, minTier: "apprentice", hours: 1, batchMin: 1, batchMax: 2,
      incidentChance: 0, basePricePerUnit: 10, priceMultiplier: 1 };
    const worker = {slot: 0, name: "Fixture", profession, tier: "master", hold: id.startsWith("pale_") ? "The Pale" : "Whiterun", canIssue: true, state: "Idle"};
    const tree = expand(ContractsView({config: {tasks: [task], tiers: []}, worker, sources: null, sendOrder() {}}));
    const imagePaths = scope => nodes(scope, n => n.type === "img").map(n => n.props.src);
    const thumbnail = nodes(tree, n => n.type === "button" && n.props["aria-pressed"] !== undefined);
    const feature = nodes(tree, n => hasClass(n, "hw-contract-picture"));
    assert.deepEqual(imagePaths(thumbnail), [`./images/${photo}.jpg`], id);
    assert.deepEqual(imagePaths(feature), [`./images/${photo}.jpg`], id);
  }
});
test("photographs remain the exact confirmed originals", () => {
  for (const [name, hash] of [["hunt-small", "c95b87284e354e698e094e3d2f353abc63dd3e41ad70699f99fb167f57a6850d"],
    ["cooking", "36eda0383c235d25151bd5395d121411ce6961ac6ac516e6b1f1ca31c53a411e"],
    ["fishing", "4a66e518e812fc33da337a839c43764ffdb09d6d2119a570e2181396dadef35a"]]) {
    const bytes = readFileSync(new URL(`../public/images/${name}.jpg`, import.meta.url));
    assert.equal(createHash("sha256").update(bytes).digest("hex"), hash);
  }
});
