// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import test from "node:test";
import assert from "node:assert/strict";
import { durationText, firewoodTimingText, firewoodQuoteMatches, readFirewoodTiming, hoursLeftText, initialTabFor, stateLine, stateTone } from "../src/model.ts";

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
  assert.equal(durationText({ id: "labor_firewood" } as any, undefined, capturedQuote), "~54 game min work");
  assert.equal(firewoodQuoteMatches(capturedQuote, 0, "fw1"), true);
});

test("version and structure fail independently from optional travel values", () => {
  for (const arg of [capturedQuote.arg.replace("work_route_v1", "work_route_v2"),
    capturedQuote.arg.split("|").slice(0, -2).join("|"),
    capturedQuote.arg.replace("|temporary_unavailable|", "|"),
    capturedQuote.arg.replace("|Skyrim.esm|", "|broken|"),
    capturedQuote.arg.replace("|fw1|", "||"), ""]) {
    assert.equal(readFirewoodTiming(arg), null);
    assert.equal(durationText({ id: "labor_firewood" } as any, undefined, { number: 87, arg }), "unavailable work");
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
  assert.equal(durationText({ id: "labor_firewood" } as any, undefined, quote()), "~54 game min work");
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
