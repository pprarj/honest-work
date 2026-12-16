// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import test from "node:test";
import assert from "node:assert/strict";
import { blockedText, contractOffersEnabled, taskUnavailableInVersion, durationText, firewoodQuoteText, firewoodTimingText, firewoodQuoteMatches, readFirewoodTiming, hoursLeftText, initialTabFor, stateLine, stateTone } from "../src/model.ts";

const quote = (out = "0.2", work = "0.9", back = "0.7") => ({
  action: "firewoodquote", slot: 1, code: "READY", number: 108,
  arg: `5400|${out}|${work}|1.8|fw7|home|Example.esp|0x123456||${back}|work_route_v1`,
});

// Captured outcome payload, 2026-11-13 17:44:25, token fw1 and slot 0.
export const capturedQuote = {
  action: "firewoodquote", slot: 0, code: "DEFERRED", number: 87,
  arg: "7321.993164|0.271185|0.900000|1.442370|fw1|tundra_homestead|Skyrim.esm|0x000FE2AF|temporary_unavailable|0.271185|work_route_v1",
};

test("captured DEFERRED outcome shows work and travel without using its legacy total", () => {
  assert.deepEqual(firewoodTimingText(capturedQuote), { work: "~54 game min", travel: "out ~17 game min; back ~17 game min" });
  assert.equal(readFirewoodTiming(capturedQuote.arg)?.destination, "Skyrim.esm|0x000FE2AF");
  assert.equal(durationText({ id: "labor_firewood" } as any, undefined, capturedQuote), "~87 game min (54 work + 33 travel)");
  assert.equal(firewoodQuoteMatches(capturedQuote, 0, "fw1"), true);
});

// Captured parts of run TS-20261210-221653-e9d3: Papyrus logged displayMinutes=78.
test("the quote shows the promised total with its work and travel parts", () => {
  const arg = "1643.283203|0.217371|0.850000|1.284743|fw1|breezehome|Skyrim.esm|0x000CDD7A||0.217371|work_route_v1";
  assert.deepEqual(firewoodQuoteText({ arg }), { total: "~78 game min", split: "(51 work + 27 travel)" });
  assert.equal(durationText({ id: "labor_firewood" } as any, undefined, { number: 78, arg }), "~78 game min (51 work + 27 travel)");
  assert.deepEqual(firewoodQuoteText({ arg: arg.replace("|1.284743|", "||") }), { total: "unavailable", split: "" });
  assert.deepEqual(firewoodQuoteText({ arg: arg.replace("|0.850000|", "||") }), { total: "~78 game min", split: "" });
  assert.deepEqual(firewoodQuoteText(null), { total: "unavailable", split: "" });
});

test("version and structure fail independently from optional travel values", () => {
  for (const arg of [capturedQuote.arg.replace("work_route_v1", "work_route_v2"),
    capturedQuote.arg.split("|").slice(0, -2).join("|"),
    capturedQuote.arg.replace("|temporary_unavailable|", "|"),
    capturedQuote.arg.replace("|Skyrim.esm|", "|broken|"),
    capturedQuote.arg.replace("|fw1|", "||"), ""]) {
    assert.equal(readFirewoodTiming(arg), null);
    assert.equal(durationText({ id: "labor_firewood" } as any, undefined, { number: 87, arg }), "unavailable");
  }
  for (const value of ["", "-1", "0", "NaN", "Infinity", "0x1", "1e309"]) {
    assert.deepEqual(firewoodTimingText(quote(value)), { work: "~54 game min", travel: "out unavailable; back ~42 game min" });
    assert.deepEqual(firewoodTimingText(quote("0.2", value)), { work: "unavailable", travel: "out ~12 game min; back ~42 game min" });
    assert.deepEqual(firewoodTimingText(quote("0.2", "0.9", value)), { work: "~54 game min", travel: "out ~12 game min; back unavailable" });
  }
});

test("destination and minutes vary without changing the protocol or the work budget", () => {
  const otherHome = { ...capturedQuote, arg: capturedQuote.arg.replace("tundra_homestead", "another_home").replace("Skyrim.esm|0x000FE2AF", "Another.esl|0x802").replaceAll("0.271185", "0.060862") };
  assert.deepEqual(firewoodTimingText(otherHome), { work: "~54 game min", travel: "out ~4 game min; back ~4 game min" });
  // The single-field versioned fixture remains readable too.
  assert.equal(firewoodTimingText({ arg: quote().arg.replace("Example.esp|0x123456", "block") }).work, "~54 game min");
});

test("separate game-time work and asymmetric travel use the versioned bridge fields", () => {
  assert.deepEqual(firewoodTimingText(quote()), { work: "~54 game min", travel: "out ~12 game min; back ~42 game min" });
  assert.equal(firewoodTimingText(quote("0.7")).work, firewoodTimingText(quote("0.2")).work);
  assert.equal(firewoodQuoteMatches(quote(), 1, "fw7"), true);
  assert.equal(firewoodQuoteMatches(quote(), 1, "fw6"), false);
  assert.equal(durationText({ id: "labor_firewood" } as any, undefined, quote()), "~108 game min (54 work + 54 travel)");
});

test("zero, absent, expired and malformed fields never manufacture five minutes", () => {
  for (const value of ["", "-1", "0", "NaN", "Infinity"])
    assert.equal(firewoodTimingText(quote(value)).travel.startsWith("out unavailable"), true);
  assert.deepEqual(firewoodTimingText(null), { work: "unavailable", travel: "unavailable" });
  assert.equal(hoursLeftText(0), "");
  assert.equal(hoursLeftText(NaN), "");
  assert.equal(hoursLeftText(Infinity), "");
});

test("preparing, finishing and expired returns remain selectable across reopening", () => {
  for (const state of ["Preparing to cut", "Finishing work", "Returning"])
    for (const hoursLeft of [-5, -6, 0]) {
      const row: any = { slot: 2, name: "Belrand", state, hoursLeft, canIssue: false };
      assert.equal(stateLine(row).startsWith(state), true);
      assert.equal(stateTone(state), "away");
      assert.deepEqual(initialTabFor([row]), { tab: "worker", slot: 2 });
      assert.equal(stateLine(row).includes("~5 min"), false);
    }
});

test("worker hold gates new orders and route quotes while saved rows stay selectable", () => {
  for (const hold of ["Hjaalmarch", "Falkreath"]) {
    assert.equal(contractOffersEnabled(hold), false);
    for (const task of ["iron", "herb_common", "labor_firewood", "labor_building_materials", "labor_sawlog"])
      assert.equal(taskUnavailableInVersion(task, hold), true);
    const saved = { slot: 5, name: "Saved worker", state: "Returning", hoursLeft: 0, hold, canIssue: false } as any;
    assert.deepEqual(initialTabFor([saved]), { tab: "worker", slot: 5 });
  }
  assert.equal(taskUnavailableInVersion("labor_firewood", "WHITERUN"), false);
  assert.equal(contractOffersEnabled("The Pale"), true);
  for (const task of ["iron", "herb_common", "labor_firewood", "labor_building_materials", "labor_sawlog"])
    assert.equal(taskUnavailableInVersion(task, "The Pale"), false);
  assert.equal(taskUnavailableInVersion("labor_building_materials", "Whiterun"), true);
  assert.equal(taskUnavailableInVersion("labor_sawlog", "Whiterun"), true);
});

test("regional hiring explains a missing source without offering a paid dead end", () => {
  assert.equal(blockedText({ blocked: "hold_source" }), "No verified work source is available for this trade in this hold yet.");
});
