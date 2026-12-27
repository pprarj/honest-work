// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import test from "node:test";
import assert from "node:assert/strict";
import { build } from "esbuild";
import { fileURLToPath } from "node:url";

// Render the real Overview, activeTask, ContractImage and LiveText with a small
// JSX tree adapter. Browser geometry and the embedded host are separate checks.
const bundle = await build({
  entryPoints: [fileURLToPath(new URL("../src/views/Overview.tsx", import.meta.url))],
  bundle: true, write: false, format: "esm", platform: "node", jsx: "automatic",
  plugins: [{ name: "overview-tree", setup(builder) {
    builder.onResolve({ filter: /^react\/jsx-runtime$/ }, () => ({ path: "jsx", namespace: "overview-test" }));
    builder.onLoad({ filter: /.*/, namespace: "overview-test" }, () => ({ contents:
      "export const jsx = (type, props, key) => ({ type, props, key }); export const jsxs = jsx;"
    }));
  } }],
});
const { Overview } = await import("data:text/javascript;base64," + Buffer.from(bundle.outputFiles[0].text).toString("base64"));
const task = (id, label, profession) => ({ id, label, profession, hours: 1 });
const config = { tasks: [task("labor_firewood", "Firewood", "laborer"),
  task("herb_common", "Common flowers", "herbalist"), task("iron", "Iron ore", "miner")], tiers: [] };
const belrand = { slot: 2, name: "Belrand", profession: "laborer", state: "Preparing to cut", canIssue: false, hoursLeft: -1, tier: "apprentice" };
const jenassa = { ...belrand, slot: 0, name: "Jenassa", profession: "herbalist", state: "Returning" };
const miner = { ...belrand, slot: 3, name: "A worker with a long name", profession: "miner", state: "At work", hoursLeft: 2 };
const history = { goldSpent: 230, valueDelivered: 500, active: 3, contractsDone: 8, journal: [
  "10|ISSUED|Belrand|labor_firewood|0|50", "10|ISSUED|Jenassa|herb_common|0|60", "10|ISSUED|A worker with a long name|iron|0|120",
] };

function expand(node) {
  if (Array.isArray(node)) return node.map(expand);
  if (!node || typeof node !== "object") return node;
  if (typeof node.type === "function") return expand(node.type(node.props));
  return { ...node, props: { ...node.props, children: expand(node.props.children) } };
}
function nodes(tree, predicate) {
  if (Array.isArray(tree)) return tree.flatMap(node => nodes(node, predicate));
  if (!tree || typeof tree !== "object") return [];
  return [...(predicate(tree) ? [tree] : []), ...nodes(tree.props.children, predicate)];
}
function text(tree) {
  if (Array.isArray(tree)) return tree.map(text).join("");
  if (tree === null || tree === undefined || typeof tree === "boolean") return "";
  return typeof tree === "object" ? text(tree.props.children) : String(tree);
}
const hasClass = (node, cls) => node.props.className?.split(" ").includes(cls);
const cards = tree => nodes(tree, n => hasClass(n, "hw-active-contract"));
const image = card => nodes(card, n => n.type === "img").map(n => n.props.src);
const heading = card => text(nodes(card, n => n.type === "h2"));
const state = card => text(nodes(card, n => hasClass(n, "hw-state")));
function render(workers, statement = history) {
  const opened = [];
  const tree = expand(Overview({ workers, config, history: statement, onOpenWorker: slot => opened.push(slot) }));
  return { tree, opened, cards: cards(tree) };
}

test("zero, one, two and three active workers render in host order with slot keys/actions", () => {
  for (const workers of [null, [], [belrand], [belrand, jenassa], [miner, belrand, jenassa]]) {
    const panel = render(workers);
    assert.equal(panel.cards.length, workers?.length ?? 0);
    assert.deepEqual(panel.cards.map(card => card.key), workers?.map(w => w.slot) ?? []);
    panel.cards.forEach((card, i) => {
      assert.match(text(card), new RegExp(workers[i].name));
      nodes(card, n => n.type === "button")[0].props.onClick();
    });
    assert.deepEqual(panel.opened, workers?.map(w => w.slot) ?? []);
    assert.equal(nodes(panel.tree, n => hasClass(n, "hw-active-contracts")).length, workers?.length ? 1 : 0);
  }
});

test("Belrand and Jenassa keep different tasks, images and states from the statement", () => {
  const panel = render([belrand, jenassa]);
  assert.deepEqual(panel.cards.map(heading), ["Firewood", "Common flowers"]);
  assert.deepEqual(panel.cards.map(image), [["./images/firewood.jpg"], ["./images/herb-common.jpg"]]);
  assert.deepEqual(panel.cards.map(state), ["Preparing to cut, deadline unavailable", "Returning, deadline unavailable"]);
  const figures = nodes(panel.tree, n => hasClass(n, "hw-figure-value"));
  assert.deepEqual(figures.map(text), ["230", "500 gold", "3"]);
  const roster = nodes(panel.tree, n => hasClass(n, "hw-overview-workers"))[0];
  assert.equal(nodes(roster, n => n.type === "li").length, 2);
  assert.match(text(panel.tree), /Belrand sent out: Firewood/);
  assert.match(text(panel.tree), /Jenassa sent out: Common flowers/);
});

test("supplied hunting and cooking photos follow each active journal assignment", () => {
  for (const [id, profession, photo, workState] of [
    ["hunt_small", "hunter", "hunt-small", "At work"],
    ...["cook_simple", "cook_stew", "cook_fine", "cook_feast"].map(id => [id, "cook", "cooking", "Cooking at Breezehome"]),
  ]) {
    const worker = { ...belrand, profession, state: workState };
    const tree = expand(Overview({ config: { tasks: [task(id, id, profession)], tiers: [] }, workers: [worker],
      history: { ...history, journal: [`10|ISSUED|Belrand|${id}|0|50`] }, onOpenWorker() {} }));
    const card = cards(tree)[0];
    assert.equal(heading(card), id);
    assert.deepEqual(image(card), [`./images/${photo}.jpg`]);
  }
});

test("ambiguous names render generic cards while each action still selects its own slot", () => {
  const panel = render([belrand, { ...belrand, slot: 1, name: "belrand" }]);
  assert.deepEqual(panel.cards.map(heading), ["Contract under way", "Contract under way"]);
  assert.deepEqual(panel.cards.map(image), [[], []]);
  panel.cards.forEach(card => nodes(card, n => n.type === "button")[0].props.onClick());
  assert.deepEqual(panel.opened, [2, 1]);
});

test("missing, mismatched and ended assignments retain generic presentation", () => {
  for (const journal of [[], ["10|ISSUED|Belrand|unknown|0|50"],
    ["10|ISSUED|Belrand|herb_common|0|50"],
    ["10|ISSUED|Belrand|labor_firewood|0|50", "11|RETURNED|Belrand|labor_firewood|10|50"]]) {
    const card = render([belrand], { ...history, journal }).cards[0];
    assert.equal(heading(card), "Contract under way");
    assert.deepEqual(image(card), []);
  }
  assert.equal(heading(render([belrand], null).cards[0]), "Contract under way");
  const unknownPhoto = render([{ ...belrand, profession: "cook", state: "Cooking at Breezehome" }]).cards[0];
  assert.equal(heading(unknownPhoto), "Contract under way");
  assert.deepEqual(image(unknownPhoto), []);
});

test("available and pickup workers stay in Workers but outside active cards", () => {
  const panel = render([belrand, { ...jenassa, canIssue: true },
    { ...miner, state: "Awaiting pickup" }, { ...miner, slot: 1, state: "Awaiting pickup at Breezehome" }]);
  assert.deepEqual(panel.cards.map(c => c.key), [2]);
  const roster = nodes(panel.tree, n => hasClass(n, "hw-overview-workers"))[0];
  assert.equal(nodes(roster, n => n.type === "li").length, 4);
});

test("all existing away states remain active from setting out through returning", () => {
  for (const label of ["Setting out", "Traveling out", "At work", "Preparing to cut", "Finishing work", "Returning", "Cooking at Breezehome"]) {
    const card = render([{ ...belrand, state: label }]).cards[0];
    assert.ok(card, label);
    assert.equal(state(card), `${label}, deadline unavailable`);
  }
});

test("updating then completing one contract leaves the other card and slot intact", () => {
  const initial = render([belrand, jenassa]);
  const updated = render([{ ...belrand, state: "Returning" }, jenassa]);
  assert.equal(state(updated.cards[0]), "Returning, deadline unavailable");
  const identity = card => ({ key: card.key, text: text(card), image: image(card), state: state(card) });
  assert.deepEqual(identity(updated.cards[1]), identity(initial.cards[1]));
  nodes(updated.cards[1], n => n.type === "button")[0].props.onClick();
  assert.deepEqual(updated.opened, [0]);
  const completed = render([{ ...belrand, state: "Awaiting pickup" }, jenassa],
    { ...history, active: 1, journal: [...history.journal, "11|RETURNED|Belrand|labor_firewood|10|50"] });
  assert.equal(completed.cards.length, 1);
  assert.equal(completed.cards[0].key, 0);
  assert.equal(heading(completed.cards[0]), "Common flowers");
  assert.deepEqual(image(completed.cards[0]), ["./images/herb-common.jpg"]);
  assert.equal(state(completed.cards[0]), "Returning, deadline unavailable");
  nodes(completed.cards[0], n => n.type === "button")[0].props.onClick();
  assert.deepEqual(completed.opened, [0]);
});
