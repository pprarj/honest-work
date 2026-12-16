// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

// ConfigFile.h
// Honest Work - Workers of Skyrim
//
// Fase 19: the TOML side of AppConfig, with no logger and no game API, so
// plugin-skse/tests/ checks the round trip (old file without the new keys,
// new file with them, write and read back) outside the game.

#pragma once

#include "Core/AppConfig.h"

#include <filesystem>
#include <string>
#include <string_view>
#include <vector>

namespace HonestWork::Core::ConfigFile
{
	// Fills a_out from the file at a_path. Keys that are missing keep the
	// value a_out already had (the caller passes Config{} for the defaults).
	// Returns false when the file cannot be read or parsed; a_error says why,
	// and the two causes read differently: "could not open" (missing or not
	// readable at that path) and "could not parse" (followed by the parser's
	// own message on one line, with the line and column it stopped at).
	// a_warnings receives one line per value that was present but unusable
	// (unknown palette, unknown modifier word, incident chance out of range).
	bool Read(const std::filesystem::path& a_path, AppConfig::Config& a_out, std::string& a_error,
		std::vector<std::string>& a_warnings);

	// Writes a_config to a_path. Keys of the existing file that this plugin
	// does not own are kept; the ones it owns are replaced. Returns false
	// when the file cannot be written; a_error says why.
	bool Write(const std::filesystem::path& a_path, const AppConfig::Config& a_config, std::string& a_error);

	// The config path beside the running executable: a_relative joined to the
	// folder of a_executable. The game's working directory is not always its
	// install folder (it depends on how the game was launched), so a path
	// relative to the working directory can miss a file that is there; the
	// executable's folder is the one the Data folder sits in.
	std::filesystem::path BesideExecutable(const std::filesystem::path& a_executable, std::string_view a_relative);

	// UTF-8 text of a path, for log lines and error messages.
	std::string PathText(const std::filesystem::path& a_path);
}
