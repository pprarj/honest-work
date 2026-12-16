// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

// The panel's first payload carries the pool size the quest has and, per task,
// the source count of every hold - not a fixed 4 and a Whiterun-only count.

#include "UI/InitPayload.h"

#include <cstdio>
#include <string>
#include <vector>

namespace IP = HonestWork::UI::InitPayload;

namespace
{
	int g_initFailed = 0;

	void Expect(bool a_ok, const char* a_what)
	{
		if (!a_ok) {
			++g_initFailed;
			std::printf("FAIL init payload: %s\n", a_what);
		}
	}
}

int RunInitPayloadTests()
{
	// Pool size: the quest's alias count as read, never a fixed number.
	Expect(IP::WorkerPoolSize(6) == 6u, "six aliases give six slots");
	Expect(IP::WorkerPoolSize(4) == 4u, "four aliases give four slots");
	Expect(IP::WorkerPoolSize(0) == 0u, "no alias gives no slot");
	Expect(IP::WorkerPoolSize(-1) == 0u, "an unresolved quest gives 0, as WorkerPoolCount does");

	Expect(IP::HoldKey("The Pale") == "the pale", "hold key is lowercased");
	Expect(IP::HoldKey("WHITERUN") == "whiterun", "hold key ignores case");

	// Source count per hold: each hold gets its own count, read with the
	// hold's name as written in the data.
	const std::vector<std::string> holds{ "Falkreath", "Hjaalmarch", "The Pale", "Whiterun" };
	std::vector<std::string> asked;
	const auto byHold = IP::HoldSourcesByHold(holds, [&](const std::string& h) {
		asked.push_back(h);
		if (h == "Whiterun") {
			return 3;
		}
		if (h == "The Pale") {
			return 2;
		}
		return 0;
	});
	Expect(asked == holds, "every hold is asked, by its own name");
	Expect(byHold.size() == 4, "one entry per hold");
	Expect(byHold.value("whiterun", -1) == 3, "Whiterun count");
	Expect(byHold.value("the pale", -1) == 2, "The Pale count is its own, not Whiterun's");
	Expect(byHold.value("falkreath", -1) == 0, "a hold with no source says 0");
	Expect(!byHold.contains("Whiterun"), "keys are lowercased");

	const auto none = IP::HoldSourcesByHold({}, [](const std::string&) { return 1; });
	Expect(none.is_object() && none.empty(), "no hold gives an empty object, not null");

	std::printf("HonestWork init payload tests: %d failed\n", g_initFailed);
	return g_initFailed;
}
