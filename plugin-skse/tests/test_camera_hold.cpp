// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

// The camera hold's own rules: what is refused, in which slot, and that a table
// is only trusted when its type name says so.

#include "UI/CameraHoldRules.h"

#include <iostream>
#include <string>
#include <vector>

namespace R = HonestWork::UI::CameraHoldRules;

namespace
{
	int g_checks = 0;
	int g_failures = 0;

	void Check(bool a_ok, const char* a_what)
	{
		++g_checks;
		if (!a_ok) {
			++g_failures;
			std::cerr << "camera hold: " << a_what << '\n';
		}
	}

	// A little image with one table: locator pointer at 0x40, table at 0x48,
	// locator at 0x80, type descriptor at 0xC0.
	struct Image
	{
		alignas(8) std::uint8_t bytes[0x200]{};

		Image(const char* a_name, std::uint32_t a_offset)
		{
			const std::uintptr_t locator = Base() + 0x80;
			const std::uint32_t  fields[6]{ 1, a_offset, 0, 0xC0, 0, 0x80 };
			std::memcpy(bytes + 0x40, &locator, sizeof(locator));
			std::memcpy(bytes + 0x80, fields, sizeof(fields));
			std::memcpy(bytes + 0xD0, a_name, std::strlen(a_name) + 1);
		}
		[[nodiscard]] std::uintptr_t Base() const { return reinterpret_cast<std::uintptr_t>(bytes); }
		[[nodiscard]] bool Is(const char* a_name, std::uint32_t a_offset, std::uintptr_t a_table) const
		{
			return R::IsVtableOf(Base(), sizeof(bytes), a_table, a_name, a_offset);
		}
	};
}

int RunCameraHoldTests()
{
	constexpr std::uint32_t kKeyboard = 0, kMouse = 1, kGamepad = 2, kStick = 3, kSixaxis = 6;

	Check(R::SlotsFor(false).mouseMove == 3 && R::SlotsFor(false).button == 4, "slots before 1.7.99");
	Check(R::SlotsFor(true).mouseMove == 5 && R::SlotsFor(true).button == 6 && R::SlotsFor(true).thumbstick == 4, "slots from 1.7.99");
	Check(R::SlotsFor(false).canProcess == 1 && R::SlotsFor(true).canProcess == 1, "CanProcess never moves");

	Check(R::Refuses(true, R::kTypeMouseMove, kMouse, 10), "mouse move does not turn");
	Check(R::Refuses(true, kStick, kGamepad, 12), "right stick does not turn");
	Check(R::Refuses(true, kSixaxis, kGamepad, 0), "motion does not turn");
	Check(R::Refuses(false, R::kTypeButton, kMouse, R::kWheelUp), "wheel up does not zoom");
	Check(R::Refuses(false, R::kTypeButton, kMouse, R::kWheelDown), "wheel down does not zoom");
	Check(!R::Refuses(false, R::kTypeButton, kKeyboard, 0x21), "the view key is left alone");
	Check(!R::Refuses(false, R::kTypeButton, kKeyboard, R::kWheelUp), "a keyboard key numbered 8 is not the wheel");
	Check(!R::Refuses(false, R::kTypeButton, kMouse, 0), "the left button is not the wheel");

	const Image third(".?AVThirdPersonState@@", 0x20);
	const auto  table = third.Base() + 0x48;
	Check(third.Is(".?AVThirdPersonState@@", 0x20, table), "the right table is accepted");
	Check(!third.Is(".?AVThirdPersonState@@", 0, table), "another base of the same class is refused");
	Check(!third.Is(".?AVHorseCameraState@@", 0x20, table), "another class is refused");
	Check(!third.Is(".?AVThirdPersonState@@", 0x20, table + 8), "an address inside the table is refused");
	Check(!third.Is(".?AVThirdPersonState@@", 0x20, 0), "null is refused");
	Check(!third.Is(".?AVThirdPersonState@@", 0x20, third.Base() + sizeof(third.bytes)), "past the image is refused");
	Image astray(".?AVThirdPersonState@@", 0x20);
	const std::uintptr_t outside = astray.Base() + 0x10000;
	std::memcpy(astray.bytes + 0x40, &outside, sizeof(outside));
	Check(!astray.Is(".?AVThirdPersonState@@", 0x20, astray.Base() + 0x48), "a locator outside the image is not followed");

	R::Pose from;
	from.state = 9;
	from.heading = 6.28f;
	R::Pose to = from;
	Check(R::FirstChange(from, to) == nullptr, "nothing moved");
	to.heading = 0.0f;
	Check(R::FirstChange(from, to) == nullptr, "heading across zero is not a turn");
	to.heading = 0.2f;
	Check(std::string(R::FirstChange(from, to)) == "heading", "a turn is seen");
	to = from;
	to.zoom = 0.1f;
	Check(std::string(R::FirstChange(from, to)) == "zoom", "a zoom is seen");
	to.state = 0;
	Check(std::string(R::FirstChange(from, to)) == "camera state", "the state comes first");
	to = from;
	to.freeX = 0.05f;
	Check(std::string(R::FirstChange(from, to)) == "free rotation", "free rotation is seen");

	std::cout << "CameraHold: " << g_checks << " checks, " << g_failures << " failed\n";
	return g_failures;
}
