// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

// AppConfig.cpp
// Honest Work - Workers of Skyrim

#include "AppConfig.h"

#include "Core/ConfigFile.h"

namespace HonestWork::Core::AppConfig
{
	namespace
	{
		Config g_config;

		// Deploy path: Data/SKSE/Plugins/HonestWork.toml ("SKSE\Plugins\"
		// plural, mirrors Data\). Resolved beside SkyrimSE.exe, not against the
		// working directory: every archived HonestWork.log up to F40 reads "could
		// not parse" for a file that parses, because the relative path was opened
		// from a working directory that is not the install folder (the cause is
		// inferred - the old message did not tell a missing file from a bad one).
		// Under MO2 the write lands in the overwrite folder, which is normal.
		constexpr auto kConfigRelative = "Data/SKSE/Plugins/HonestWork.toml";

		std::filesystem::path ConfigPath()
		{
			wchar_t executable[MAX_PATH]{};
			const auto length = ::GetModuleFileNameW(nullptr, executable, MAX_PATH);
			if (length == 0 || length >= MAX_PATH) {
				return std::filesystem::path(kConfigRelative);
			}
			return ConfigFile::BesideExecutable(executable, kConfigRelative);
		}
	}

	void Load()
	{
		Config config;
		std::string error;
		std::vector<std::string> warnings;
		const auto path = ConfigPath();
		if (!ConfigFile::Read(path, config, error, warnings)) {
			spdlog::warn("AppConfig: {} - using built-in defaults.", error);
			g_config = Config{};
			return;
		}
		spdlog::info("AppConfig: read '{}'.", ConfigFile::PathText(path));
		for (const auto& line : warnings) {
			spdlog::warn("AppConfig: {}", line);
		}
		g_config = config;
	}

	const Config& Get() { return g_config; }

	Config& GetMutable() { return g_config; }

	bool SaveToFile()
	{
		std::string error;
		if (!ConfigFile::Write(ConfigPath(), g_config, error)) {
			spdlog::error("AppConfig::SaveToFile: {}.", error);
			return false;
		}
		return true;
	}
}
