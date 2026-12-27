// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import assert from "node:assert/strict";
import test from "node:test";
import { fileURLToPath } from "node:url";
import { build } from "esbuild";

// Dispatch on the real window.hw* entry points and exercise App's handlers.
// JSX is inspected as a tree, independently of either game's renderer.
globalThis.window = new EventTarget();
const bundle = await build({
  entryPoints: [fileURLToPath(new URL("../src/App.tsx", import.meta.url))],
  bundle: true, write: false, format: "esm", platform: "node", jsx: "automatic",
  plugins: [{ name: "deterministic-hooks", setup(builder) {
    builder.onResolve({ filter: /^react(\/jsx-runtime)?$/ }, args => ({ path: args.path, namespace: "hooks" }));
    builder.onLoad({ filter: /.*/, namespace: "hooks" }, args => ({ contents: args.path === "react"
      ? `export const useState = (...a) => globalThis.hwHooks.state(...a);
         export const useRef = initial => useState({current: initial})[0];
         export const useCallback = fn => fn;
         export const useEffect = (...a) => globalThis.hwHooks.effect(...a);`
      : "export const Fragment = Symbol.for('fragment'); export const jsx = (type, props) => ({type, props}); export const jsxs = jsx;" }));
  } }],
});
const { default: App } = await import("data:text/javascript;base64," + Buffer.from(bundle.outputFiles[0].text).toString("base64"));

function nodes(tree, predicate) {
  if (Array.isArray(tree)) return tree.flatMap(child => nodes(child, predicate));
  if (!tree || typeof tree !== "object") return [];
  return [...(predicate(tree) ? [tree] : []), ...nodes(tree.props.children, predicate)];
}
function text(tree) {
  if (Array.isArray(tree)) return tree.map(text).join("");
  return tree?.props ? text(tree.props.children) : String(tree ?? "");
}
function mount() {
  let cursor = 0, queue = [], updated = false, tree;
  const state = [], effects = [], timers = [];
  window.setTimeout = fn => timers.push(fn);
  globalThis.hwHooks = {
    state(initial) {
      const i = cursor++;
      if (!(i in state)) state[i] = initial;
      return [state[i], next => {
        const value = typeof next === "function" ? next(state[i]) : next;
        if (!Object.is(value, state[i])) updated = true;
        state[i] = value;
      }];
    },
    effect(effect, deps) {
      const i = cursor++;
      if (!effects[i] || deps.some((dep, index) => !Object.is(dep, effects[i].deps[index]))) {
        queue.push(() => {
          effects[i]?.cleanup?.();
          effects[i] = { deps, cleanup: effect() };
        });
      }
    },
  };
  function render() {
    for (let attempt = 0; attempt < 10; attempt++) {
      cursor = 0;
      updated = false;
      tree = App();
      const work = queue;
      queue = [];
      work.forEach(effect => effect());
      if (!updated) return;
    }
    assert.fail("App did not settle");
  }
  render();
  return {
    render,
    view: name => nodes(tree, n => n.type?.name === name)[0]?.props,
    section: className => text(nodes(tree, n => n.props.className?.split(" ").includes(className))[0]),
    tab(name) {
      nodes(tree, n => n.props.role === "tab" && text(n).endsWith(name))[0].props.onClick();
      render();
    },
    selectedTab: () => text(nodes(tree, n => n.props.role === "tab" && n.props["aria-selected"])[0]).slice(1),
    timeout() { timers.splice(0).forEach(fn => fn()); render(); },
    close() { window.hwPanelHidden(); effects.forEach(effect => effect?.cleanup?.()); },
  };
}

const whiterun = { slot: 0, name: "Asmund", profession: "laborer", tier: "apprentice", hold: "Whiterun",
  canIssue: true, state: "Awaiting work", hoursLeft: -1 };
const pale = { ...whiterun, slot: 5, name: "Liv", hold: "The Pale" };
const candidate = { spot: 7, name: "Magnus", profession: "hunter", tier: "apprentice", place: "Windpeak Inn", price: 1500 };
const recruit = { hold: "The Pale", cap: 2, hired: 1, canHire: true, candidates: [candidate], message: "" };

test("recruit receipt owns only its spot and hold across blank, stale and refusal lists", () => {
  const panel = mount();
  window.hwInit({ tasks: [], tiers: [] });
  window.hwWorkers({ workers: [whiterun, pale] });
  window.hwRecruit(recruit);
  panel.render();
  assert.equal(panel.selectedTab(), "Recruit");
  assert.match(panel.section("hw-recruit-cap"), /1 \/ 2/);
  const scope = { action: "hire", hold: recruit.hold, name: candidate.name, spot: candidate.spot };
  panel.view("RecruitView").sendOrder("Hire Magnus.", () => {}, scope);
  window.hwRecruit(recruit);
  panel.render();
  assert.equal(panel.view("RecruitView").recruit.candidates.length, 0);
  panel.tab("Contracts");
  panel.view("HoldBar").onHold("Whiterun");
  window.hwOutcome({ action: "hire", slot: 9, code: "REFUSED", arg: "Other candidate.", number: 0 });
  window.hwRecruit({ ...recruit, message: "Not enough gold." });
  window.hwOutcome({ action: "hire", slot: 7, code: "REFUSED", arg: "Not enough gold.", number: 0 });
  panel.render();
  assert.equal(panel.selectedTab(), "Contracts");
  assert.equal(panel.view("ContractsView").worker.name, "Asmund");
  assert.equal(panel.section("hw-answer"), "");
  panel.tab("Recruit");
  assert.match(panel.section("hw-answer"), /Not enough gold/);
  assert.equal(panel.view("RecruitView").recruit.candidates[0].name, "Magnus");
  panel.view("RecruitView").sendOrder("Hire Magnus.", () => {}, scope);
  window.hwRecruit({ ...recruit, hired: 2, candidates: [], message: "Magnus hired for 1500 gold." });
  window.hwOutcome({ action: "hire", slot: 7, code: "HIRED", arg: "Magnus", number: 1500 });
  window.hwRecruit(recruit);
  window.hwWorkers({ workers: [pale, whiterun] });
  panel.render();
  assert.match(panel.section("hw-answer"), /Magnus hired for 1,500 gold/);
  assert.match(panel.section("hw-recruit-cap"), /2 \/ 2/);
  assert.equal(panel.view("RecruitView").recruit.candidates.length, 0);
  panel.close();
});

test("issue waits for both the receipt and the worker row and survives a hold switch", () => {
  const panel = mount();
  window.hwRecruit(null);
  window.hwWorkers({ workers: [pale, whiterun] });
  panel.render();
  panel.tab("Contracts");
  panel.view("HoldBar").onHold("Whiterun");
  panel.render();
  const issue = () => panel.view("ContractsView").sendOrder("Contract for Asmund.", () => {},
    { action: "issue", worker: whiterun });
  issue();
  panel.render();
  assert.equal(panel.view("ContractsView").issuing, true);
  panel.view("HoldBar").onHold("The Pale");
  panel.render();
  assert.equal(panel.view("ContractsView").issuing, false);
  window.hwOutcome({ action: "issue", slot: 0, code: "SOURCE", arg: "NOT_READY", number: 0 });
  panel.render();
  assert.equal(panel.section("hw-answer"), "");
  panel.view("HoldBar").onHold("Whiterun");
  panel.render();
  assert.match(panel.section("hw-answer"), /no gold was charged/);
  assert.equal(panel.view("ContractsView").issuing, false);
  issue();
  panel.timeout();
  assert.equal(panel.view("ContractsView").issuing, true);
  window.hwOutcome({ action: "issue", slot: 0, code: "ISSUED", arg: "", number: 1500 });
  panel.render();
  assert.equal(panel.view("ContractsView").issuing, true);
  window.hwWorkers({ workers: [pale, { ...whiterun, state: "Setting out", canIssue: false, hoursLeft: 6.4 }] });
  panel.render();
  assert.equal(panel.view("ContractsView").issuing, false);
  assert.equal(panel.view("ContractsView").worker.state, "Setting out");
  assert.match(panel.section("hw-answer"), /Contract issued for 1,500 gold. Asmund/);
  panel.close();
});
