// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

#include "Core/ChopPermitState.h"
#include <cstdio>
#include <cstdlib>
#include <string_view>
using namespace HonestWork::Core::ChopPermit;
int failures{}, checks{};
#define CHECK(x) do { ++checks; if (!(x)) { ++failures; std::printf("FAIL line %d: %s\n", __LINE__, #x); } } while (false)
struct Engine {
    View view{true, true, false, 7, 7, 7, 81};
    int writes{};
    bool externalBeforeWrite{};
    View Read(const Entry&) { return view; }
    bool CompareAssign(const Entry&, std::uint32_t before, std::uint32_t after) {
        if (externalBeforeWrite) { view.direct = view.effective = 99; externalBeforeWrite = false; }
        if (view.effective != before || view.direct != before) return false;
        view.direct = view.effective = after; ++writes; return true;
    }
};
int RunChopPermitTests() {
    {
        State s; Engine e;
        const auto a = s.Reserve(88, 5);
        CHECK(a > 0); CHECK(!s.Begin(a));
        CHECK(s.Reserve(89, 5) == 0); // pending request excludes a second worker
        s.Pump(a, e); CHECK(e.writes == 1); CHECK(e.view.direct == 81);
        CHECK(s.Begin(a)); CHECK(!s.Begin(a)); // duplicated consumer cannot enter
        CHECK(s.Stop(88, a) == 0); // cancellation during package/link writes
        CHECK(s.Reserve(89, 5) == 0); CHECK(s.Reserve(88, 5) == 0);
        CHECK(!s.End(a)); CHECK(s.Reserve(89, 5) == 0);
        CHECK(s.Ack(a)); s.Pump(a, e); CHECK(e.view.direct == 7);
        const auto b = s.Reserve(89, 5); CHECK(b > a);
        s.Pump(b, e); CHECK(s.Begin(b)); CHECK(s.End(b));
        CHECK(s.Stop(88, a) == 0); CHECK(!s.Ack(a)); s.Pump(a, e);
        CHECK(e.view.direct == 81); // late/duplicate release cannot cancel B
        CHECK(s.Stop(89, b) == b); CHECK(s.Ack(b)); s.Pump(b, e);
        CHECK(e.view.direct == 7); CHECK(s.Reserve(88, 5) > b);
    }
    {
        State s; Engine e;
        auto a = s.Reserve(88, 5); s.Pump(a, e); CHECK(s.Begin(a)); CHECK(s.End(a));
        CHECK(s.Stop(88, a) == a); CHECK(s.Ack(a)); s.Pump(a, e);
        auto newer = s.Reserve(88, 5); CHECK(newer > a); s.Pump(newer, e);
        CHECK(s.Stop(88, a) == 0); CHECK(s.Stop(88, 0) == 0); CHECK(s.Begin(newer));
        CHECK(s.End(newer)); CHECK(e.view.direct == 81);
    }
    {
        State s; Engine e;
        const auto staleEmpty = s.Current(88); CHECK(staleEmpty == 0);
        const auto a = s.Reserve(88, 5); CHECK(s.Stop(88, staleEmpty) == 0);
        s.Pump(a, e); CHECK(s.Begin(a)); CHECK(s.End(a));
    }
    for (const auto reason : {"dismissal", "death", "target-switch", "alias-switch", "shutdown"}) {
        State s; Engine e; auto a = s.Reserve(88, 5); s.Pump(a, e);
        CHECK(s.Begin(a)); CHECK(s.End(a)); CHECK(s.Stop(88, a) == a);
        CHECK(s.Ack(a)); s.Pump(a, e); CHECK(e.view.direct == 7);
        CHECK(s.Reserve(89, 5) > a); std::printf("control %s\n", reason);
    }
    {
        State s; Engine e; const auto a = s.Reserve(88, 5);
        e.externalBeforeWrite = true; s.Pump(a, e);
        CHECK(!s.Begin(a)); CHECK(e.view.direct == 99); CHECK(e.writes == 0);
    }
    {
        State s; Engine e; const auto a = s.Reserve(88, 5); s.Pump(a, e);
        CHECK(s.Begin(a)); CHECK(s.End(a)); CHECK(s.Stop(88, a) == a); CHECK(s.Ack(a));
        e.externalBeforeWrite = true; s.Pump(a, e); CHECK(e.view.direct == 99);
        s.Pump(a, e); CHECK(!s.Find(a)); CHECK(e.writes == 1);
    }
    {
        State s; Engine e; const auto a = s.Reserve(88, 5); s.Pump(a, e);
        CHECK(s.Begin(a)); CHECK(s.End(a)); CHECK(s.Stop(88, a) == a); CHECK(s.Ack(a));
        e.view.available = false; s.Pump(a, e); CHECK(s.Find(a)); CHECK(s.Reserve(89, 5) == 0);
        // Same serialized journal in a new process: unavailable is not unowned.
        State loaded = s; e.view.available = true; loaded.Pump(a, e);
        CHECK(e.view.direct == 7); CHECK(!loaded.Find(a)); CHECK(loaded.Reserve(89, 5) > a);
    }
    for (auto phase : {Phase::Pending, Phase::Ready, Phase::Applying, Phase::Active, Phase::Cleaning, Phase::Restore}) {
        State s; Engine e; const auto a = s.Reserve(88, 5);
        if (phase != Phase::Pending) s.Pump(a, e);
        if (phase == Phase::Applying || phase == Phase::Active) { CHECK(s.Begin(a)); if (phase == Phase::Active) CHECK(s.End(a)); }
        if (phase == Phase::Cleaning || phase == Phase::Restore) { CHECK(s.Stop(88, a) == a); if (phase == Phase::Restore) CHECK(s.Ack(a)); }
        State loaded = s; CHECK(loaded.Find(a)->phase == phase);
        CHECK(loaded.Reserve(89, 5) == 0);
        if (phase == Phase::Applying) { CHECK(loaded.Stop(88, a) == 0); CHECK(!loaded.End(a)); CHECK(loaded.Ack(a)); }
        else if (phase != Phase::Restore) { if (phase != Phase::Cleaning) CHECK(loaded.Stop(88, a) == a); CHECK(loaded.Ack(a)); }
        loaded.Pump(a, e); CHECK(!loaded.Find(a)); CHECK(e.view.direct == 7);
    }
    for (const auto owner : {0u, 72u}) { // Battle-Born and Sigurd: never change owner
        State s; Engine e; e.view.direct = e.view.effective = owner;
        auto a = s.Reserve(88, 5); s.Pump(a, e); CHECK(s.Begin(a)); CHECK(s.End(a));
        CHECK(e.writes == 0); CHECK(s.Stop(88, a) == a); CHECK(s.Ack(a)); s.Pump(a, e);
        CHECK(e.view.direct == owner); CHECK(e.writes == 0);
    }
    for (const auto condition : {"occupied", "player-use", "wrong-base", "dead", "unavailable"}) {
        State s; Engine e; const std::string_view label(condition);
        if (label == "occupied" || label == "player-use") e.view.busy = true;
        else if (label == "unavailable") e.view.available = false;
        else e.view.valid = false;
        auto a = s.Reserve(88, 5); s.Pump(a, e); CHECK(!s.Begin(a)); CHECK(e.writes == 0);
    }
    std::printf("permit core: %d checks, %d failures\n", checks, failures);
    return failures ? EXIT_FAILURE : EXIT_SUCCESS;
}
