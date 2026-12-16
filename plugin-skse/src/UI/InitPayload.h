// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

// InitPayload.h
// Honest Work - Workers of Skyrim
//
// The pure parts of the panel's first payload (PrismaPanel::BuildInitPayload):
// no CommonLib, no SKSE, so plugin-skse/tests builds them alone.

#pragma once

#include <nlohmann/json.hpp>

#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace HonestWork::UI::InitPayload
{
	// The worker pool size is the alias count of the worker pool quest, the
	// number WOSK_ControllerScript.WorkerPoolCount() loops over. A quest that
	// does not resolve gives 0 there, and 0 here too (a_aliasCount < 0).
	inline std::uint32_t WorkerPoolSize(std::int64_t a_aliasCount)
	{
		return a_aliasCount > 0 ? static_cast<std::uint32_t>(a_aliasCount) : 0u;
	}

	// The key a hold goes by in the payload: lowercased, the way the registry
	// and the page both match holds (a Papyrus string can change case).
	inline std::string HoldKey(std::string_view a_hold)
	{
		std::string out(a_hold);
		for (auto& c : out) {
			if (c >= 'A' && c <= 'Z') {
				c = static_cast<char>(c - 'A' + 'a');
			}
		}
		return out;
	}

	// One task's source count in every hold the registry lists, keyed by
	// HoldKey. a_count(hold) is ProfessionsRegistry::CountHoldSources for
	// the task's resource type in the game, and a fake in the tests.
	template <class Count>
	nlohmann::json HoldSourcesByHold(const std::vector<std::string>& a_holds, Count&& a_count)
	{
		nlohmann::json out = nlohmann::json::object();
		for (const auto& hold : a_holds) {
			out[HoldKey(hold)] = static_cast<std::int32_t>(a_count(hold));
		}
		return out;
	}
}
