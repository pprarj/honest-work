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

function mount() {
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
      const props = { config: { tasks: [task], tiers: [] }, worker: selected, sources: { hold: "Whiterun", sources: [] }, sendOrder: (_label, run) => run() };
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
  assert.match(text(card(tree)), /~54 game min work/);
  assert.match(text(card(tree)), /~54 game min work \+ travel/);
  assert.match(text(detail(tree)), /~54 game min\+ travel/);
  assert.doesNotMatch(text(tree), /out ~17|back ~17|Estimated travel/);
  assert.doesNotMatch(text(tree), /~87 min/);
  const issue = nodes(tree, n => n.type === "button" && text(n) === "Issue contract")[0];
  assert.equal(issue.props.disabled, undefined);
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
  assert.match(text(detail(panel.render(otherWorker))), /unavailable\+ travel/);
  panel.receive(forRequest(panel, captured, 0)); // right token, wrong slot
  assert.match(text(detail(panel.render(otherWorker))), /unavailable\+ travel/);
  const current = forRequest(panel, captured, 1);
  panel.receive(current);
  const tree = panel.render(otherWorker);
  assert.match(text(detail(tree)), /~54 game min\+ travel/);
  nodes(tree, n => n.type === "button" && text(n) === "Issue contract")[0].props.onClick();
  assert.deepEqual(panel.orders.at(-1), [1, `labor_firewood:quote:${current.arg.split("|")[4]}`]);
  panel.close();
  const reopened = mount();
  reopened.render(otherWorker);
  reopened.receive(current);
  assert.match(text(detail(reopened.render(otherWorker))), /unavailable\+ travel/);
  reopened.receive(forRequest(reopened, captured, 1));
  assert.match(text(card(reopened.render(otherWorker))), /~54 game min work/);
  reopened.close();
});

test("component shows partial and legacy messages without presenting the total as work", () => {
  for (const arg of [captured.arg.replace("|0.271185|", "||"), captured.arg.split("|").slice(0, -2).join("|")]) {
    const panel = mount(); panel.render();
    panel.receive(forRequest(panel, { ...captured, arg }));
    const tree = panel.render();
    assert.doesNotMatch(text(tree), /~87 min/);
    if (arg.endsWith("work_route_v1")) {
      assert.match(text(card(tree)), /~54 game min work/);
      assert.match(text(detail(tree)), /~54 game min\+ travel/);
      assert.doesNotMatch(text(card(tree)), /out unavailable|back ~17/);
    } else {
      assert.match(text(card(tree)), /unavailable/);
      assert.match(text(detail(tree)), /unavailable\+ travel/);
    }
    panel.close();
  }
});
