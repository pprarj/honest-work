// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import test from "node:test";
import assert from "node:assert/strict";
import { build } from "esbuild";
import { fileURLToPath } from "node:url";

// Execute the real component with deterministic hooks and host events. This
// measures wording, correlation and orders, not browser layout or game timing.
const bundle = await build({
  entryPoints: [fileURLToPath(new URL("../src/views/ContractsView.tsx", import.meta.url))],
  bundle: true, write: false, format: "esm", platform: "node", jsx: "automatic",
  plugins: [{ name: "panel-host", setup(builder) {
    builder.onResolve({ filter: /^(react|react\/jsx-runtime)$|^\.\.\/prisma-bridge$/ }, args => ({ path: args.path, namespace: "panel-test" }));
    builder.onLoad({ filter: /.*/, namespace: "panel-test" }, args => ({ contents:
      args.path === "react" ? "export const useState = (...a) => globalThis.__fwPanel.useState(...a); export const useEffect = (...a) => globalThis.__fwPanel.useEffect(...a);" :
      args.path === "react/jsx-runtime" ? "export const Fragment = Symbol.for('fragment'); export const jsx = (type, props) => ({ type, props }); export const jsxs = jsx;" :
      "export const HW_OUTCOME_EVENT = 'quote'; export const HostBridge = { note() {}, issueContract(...a) { globalThis.__fwPanel.orders.push(a); } };"
    }));
  } }],
});
const { ContractsView } = await import("data:text/javascript;base64," + Buffer.from(bundle.outputFiles[0].text).toString("base64"));
const captured = {
  action: "firewoodquote", slot: 0, code: "DEFERRED", number: 87,
  arg: "7321.993164|0.271185|0.900000|1.442370|fw1|tundra_homestead|Skyrim.esm|0x000FE2AF|temporary_unavailable|0.271185|work_route_v1",
};
const task = { id: "labor_firewood", label: "Firewood", profession: "laborer", minTier: "apprentice", minTierLabel: "Apprentice", hours: 1, batchMin: 10, batchMax: 20, incidentChance: 0, basePricePerUnit: 5 };
const worker = { slot: 0, name: "Belrand", profession: "laborer", tier: "apprentice", hold: "Whiterun", canIssue: true, state: "Idle", hoursLeft: -1 };

function mount(options = {}) {
  const values = [], effects = [], listeners = new Map();
  let cursor = 0, pending = [];
  const harness = {
    orders: [],
    useState(initial) {
      const index = cursor++;
      if (!(index in values)) values[index] = initial;
      return [values[index], value => { values[index] = value; }];
    },
    useEffect(effect, deps) {
      const index = cursor++, previous = effects[index];
      if (!previous || deps.some((dep, i) => !Object.is(dep, previous.deps[i]))) {
        pending.push(() => { previous?.cleanup?.(); effects[index] = { deps, cleanup: effect() }; });
      }
    },
    render(selected = worker) {
      globalThis.__fwPanel = harness;
      globalThis.window = {
        addEventListener: (name, fn) => listeners.set(name, fn),
        removeEventListener: (name, fn) => { if (listeners.get(name) === fn) listeners.delete(name); },
      };
      const props = { config: { tasks: [task], tiers: [] }, worker: selected, sources: { hold: "Whiterun", sources: [] }, sendOrder: (_label, run) => run(), ...options };
      cursor = 0;
      ContractsView(props);
      const work = pending; pending = []; work.forEach(effect => effect());
      cursor = 0;
      return expand(ContractsView(props));
    },
    receive(quote) { listeners.get("quote")?.({ detail: quote }); },
    close() { effects.forEach(effect => effect?.cleanup?.()); listeners.clear(); },
  };
  return harness;
}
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
const card = tree => nodes(tree, n => n.props.className?.split(" ").includes("hw-node"))[0];
const detail = tree => nodes(tree, n => n.props.className === "hw-contract-time")[0];
const token = harness => harness.orders.at(-1)[1].split(":").at(-1);
const forRequest = (harness, base = captured, slot = 0) => ({ ...base, slot, arg: base.arg.replace("|fw1|", `|${token(harness)}|`) });

test("real component renders the captured quote in card/detail and emits its token", () => {
  const panel = mount();
  panel.render();
  assert.equal(token(panel), "fw1");
  panel.receive(captured);
  const tree = panel.render();
  assert.match(text(card(tree)), /~87 game min \(54 work \+ 33 travel\)/);
  assert.match(text(detail(tree)), /~87 game min\(54 work \+ 33 travel\)/);
  assert.doesNotMatch(text(tree), /out ~17|back ~17|Estimated travel|\+ travel/);
  const issue = nodes(tree, n => n.type === "button" && text(n) === "Issue contract")[0];
  assert.ok(!issue.props.disabled);
  issue.props.onClick();
  assert.deepEqual(panel.orders.at(-1), [0, "labor_firewood:quote:fw1"]);
  panel.close();
});

test("worker change and reopening reject late quotes and keep the current issue token", () => {
  const panel = mount();
  panel.render();
  const old = forRequest(panel);
  panel.receive(old);
  const otherWorker = { ...worker, slot: 1, name: "Another" };
  panel.render(otherWorker);
  panel.receive(old);
  assert.match(text(detail(panel.render(otherWorker))), /^quote pending$/);
  panel.receive(forRequest(panel, captured, 0)); // right token, wrong slot
  assert.match(text(detail(panel.render(otherWorker))), /^quote pending$/);
  const current = forRequest(panel, captured, 1);
  panel.receive(current);
  const tree = panel.render(otherWorker);
  assert.match(text(detail(tree)), /~87 game min\(54 work \+ 33 travel\)/);
  nodes(tree, n => n.type === "button" && text(n) === "Issue contract")[0].props.onClick();
  assert.deepEqual(panel.orders.at(-1), [1, `labor_firewood:quote:${current.arg.split("|")[4]}`]);
  panel.close();
  const reopened = mount();
  reopened.render(otherWorker);
  reopened.receive(current);
  assert.match(text(detail(reopened.render(otherWorker))), /^quote pending$/);
  reopened.receive(forRequest(reopened, captured, 1));
  assert.match(text(card(reopened.render(otherWorker))), /~87 game min \(54 work/);
  reopened.close();
});

test("component shows partial and legacy messages without a made-up duration", () => {
  for (const arg of [captured.arg.replace("|0.271185|", "||"), captured.arg.split("|").slice(0, -2).join("|")]) {
    const panel = mount(); panel.render();
    panel.receive(forRequest(panel, { ...captured, arg }));
    const tree = panel.render();
    if (arg.endsWith("work_route_v1")) {
      assert.match(text(card(tree)), /~87 game min \(54 work/);
      assert.match(text(detail(tree)), /~87 game min\(54 work \+ 33 travel\)/);
      assert.doesNotMatch(text(card(tree)), /out unavailable|back ~17/);
    } else {
      assert.match(text(card(tree)), /unavailable/);
      assert.match(text(detail(tree)), /^unavailable$/);
    }
    panel.close();
  }
});

test("Pale corundum uses the current slot and quote for the promised time and issue", () => {
  const selected = { ...worker, profession: "miner", hold: "The Pale", slot: 5 };
  const corundum = { ...task, id: "corundum", label: "Corundum ore", profession: "miner", hours: 12 };
  const panel = mount({
    config: { tasks: [corundum], tiers: [] },
    sources: { hold: "The Pale", sources: [{ taskId: "corundum", hold: "The Pale", veins: 2, units: 16, reason: "" }] },
    miningQuotes: { hold: "The Pale", quotes: [{ taskId: "corundum", minSlots: 1, maxSlots: 2, unitsPerSlot: 8 }] },
  });
  const button = tree => nodes(tree, n => n.type === "button" && text(n) === "Issue contract")[0];
  const closed = panel.render(selected);
  assert.match(text(card(closed)), /Quote pending/);
  assert.doesNotMatch(text(card(closed)), /Available|gold/);
  assert.match(panel.orders.at(-1)[1], /^quote:pale:corundum:pr[0-9]+$/);
  assert.equal(button(closed).props.disabled, true);
  const requested = token(panel);
  const terms = { action: "paleroutequote", slot: 5, code: "READY", number: 1272, arg: requested + "|corundum" };
  panel.receive({ ...terms, arg: "pr0|corundum" });
  assert.equal(button(panel.render(selected)).props.disabled, true);
  panel.receive(terms);
  const ready = panel.render(selected);
  assert.equal(text(detail(ready)), "~22 h");
  assert.match(text(card(ready)), /~22 hWork \+ travel/);
  assert.match(text(ready), /Total time includes work and travel\./);
  button(ready).props.onClick();
  assert.deepEqual(panel.orders.at(-1), [5, "corundum:pale:" + requested]);
  panel.close();
});

test("the hours of a long route are whole and never rounded down", () => {
  const selected = { ...worker, profession: "fisher", hold: "The Pale", slot: 5 };
  const river = { ...task, id: "fish_river", label: "River fish", profession: "fisher" };
  for (const [minutes, shown] of [[600, "~10 h"], [601, "~11 h"], [205, "~4 h"], [30, "~1 h"]]) {
    const panel = mount({ config: { tasks: [river], tiers: [] },
      sources: { hold: "The Pale", sources: [{ taskId: "fish_river", hold: "The Pale", veins: -1, units: 12, reason: "" }] } });
    panel.render(selected);
    panel.receive({ action: "paleroutequote", slot: 5, code: "READY", number: minutes, arg: token(panel) + "|fish_river" });
    assert.equal(text(detail(panel.render(selected))), shown);
    panel.close();
  }
});

test("issuing pins the open task, and the page comes back on it under contract", () => {
  const selected = { ...worker, profession: "miner", hold: "The Pale", slot: 5 };
  const iron = { ...task, id: "iron", label: "Iron ore", profession: "miner" };
  const corundum = { ...task, id: "corundum", label: "Corundum ore", profession: "miner" };
  const data = {
    config: { tasks: [iron, corundum], tiers: [] },
    sources: { hold: "The Pale", sources: ["iron", "corundum"].map(taskId => ({ taskId, hold: "The Pale", veins: 2, units: 16, reason: "" })) },
    miningQuotes: { hold: "The Pale", quotes: ["iron", "corundum"].map(taskId => ({ taskId, minSlots: 1, maxSlots: 2, unitsPerSlot: 8 })) },
  };
  let open = "corundum";
  const panel = mount({ ...data, openTask: open, onOpenTask: id => { open = id; } });
  panel.render(selected);
  panel.receive({ action: "paleroutequote", slot: 5, code: "READY", number: 600, arg: token(panel) + "|corundum" });
  open = "";
  nodes(panel.render(selected), n => n.type === "button" && text(n) === "Issue contract")[0].props.onClick();
  assert.equal(open, "corundum");
  panel.close();
  const back = mount({ ...data, openTask: open, onOpenTask: () => {} });
  const tree = back.render({ ...selected, canIssue: false, state: "Traveling", hoursLeft: 9 });
  assert.match(text(nodes(tree, n => n.props.className?.split(" ").includes("is-active") || n.props["aria-pressed"] === true)), /Corundum/);
  assert.match(text(detail(tree)), /^Under contract/);
  back.close();
});

test("Pale offer hides price and disables issuing on a route or source refusal", () => {
  const selected = { ...worker, profession: "miner", hold: "The Pale", slot: 5 };
  const corundum = { ...task, id: "corundum", label: "Corundum ore", profession: "miner" };
  for (const reason of ["", "NOT_READY"]) {
    const panel = mount({
      config: { tasks: [corundum], tiers: [] },
      sources: { hold: "The Pale", sources: [{ taskId: "corundum", veins: 2, units: 16, reason }] },
      miningQuotes: { hold: "The Pale", quotes: [{ taskId: "corundum", minSlots: 1, maxSlots: 2, unitsPerSlot: 8 }] },
    });
    panel.render(selected);
    panel.receive({ action: "paleroutequote", slot: 5, code: reason ? "READY" : "UNAVAILABLE",
      number: reason ? 1272 : 0, arg: token(panel) + "|corundum" });
    const view = panel.render(selected);
    assert.match(text(card(view)), reason ? /Not ready/ : /Route unavailable/);
    assert.doesNotMatch(text(card(view)), /Available|gold/);
    assert.ok(nodes(view, n => n.type === "button" && text(n) === "Issue contract")[0].props.disabled);
    panel.close();
  }
});

test("guarded price is shown only with an eligible guard and actual fee terms", () => {
  const selected = { ...worker, profession: "hunter" };
  const hunting = { ...task, id: "hunt_small", label: "Small game", profession: "hunter" };
  const guard = { refused: "GUARD", place: "Waits at Whiterun" };
  for (const [followers, guardFee, expected, enabled] of [
    [[guard], { rate: 0.25, min: 40 }, /With bodyguard: ~90-140 gold/, true],
    [[guard], { rate: 0, min: 0 }, /bodyguard included at no extra charge/i, true],
    [[guard], undefined, /No bodyguard quote/, false],
    [[{ ...guard, place: "Escorting Liv" }], { rate: 0.25, min: 40 }, /No bodyguard is free/, false],
  ]) {
    const panel = mount({ config: { tasks: [hunting], tiers: [], guardFee }, followers: { followers } });
    const view = panel.render(selected);
    assert.match(text(view), expected);
    const button = nodes(view, n => n.type === "button" && text(n) === "With bodyguard")[0];
    assert.equal(button.props.disabled, !enabled);
    if (!enabled) assert.doesNotMatch(text(view), /With bodyguard: ~/);
    panel.close();
  }
});
