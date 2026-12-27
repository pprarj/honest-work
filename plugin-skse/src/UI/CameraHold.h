// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

// CameraHold.h
// Honest Work - Workers of Skyrim

#pragma once

namespace RE
{
	class InputEvent;
}

// While our page has focus the wheel must not zoom and the mouse must not turn
// the camera. The refusal happens where the camera takes its input, and it is
// asked again for every event: nothing is switched off, so nothing has to be
// given back when the panel closes, loses focus or its host dies.
// Main thread only.
namespace HonestWork::UI::CameraHold
{
	using FocusFn = bool (*)();

	void SetFocusTest(FocusFn a_hasFocus);

	// The panel was shown / went away. Opening installs the refusal the first
	// time, after every other mod has put its own hooks in.
	void Opened(const char* a_how, const char* a_host);
	void Closed(const char* a_how);

	// Ahead of the engine's input sinks: notes the events as they arrive.
	void BeforeEngine(RE::InputEvent* a_events);

	// After them: clears a look value that still got through and notes the
	// first change of the camera.
	void AfterEngine();
}
