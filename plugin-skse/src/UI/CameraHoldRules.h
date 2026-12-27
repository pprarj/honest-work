// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

// CameraHoldRules.h
// Honest Work - Workers of Skyrim
//
// The pure half of the camera hold (UI/CameraHold.cpp): what to refuse, which
// vtable slot it lives in and how to prove a vtable belongs to the class we
// think it does. No CommonLib and no engine, so tests/test_camera_hold.cpp
// covers it alone.

#pragma once

#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>

namespace HonestWork::UI::CameraHoldRules
{
	// Values of the engine's INPUT_EVENT_TYPE / INPUT_DEVICE / mouse id codes.
	inline constexpr std::uint32_t kTypeButton = 0;
	inline constexpr std::uint32_t kTypeMouseMove = 1;
	inline constexpr std::uint32_t kDeviceMouse = 1;
	inline constexpr std::uint32_t kWheelUp = 8;
	inline constexpr std::uint32_t kWheelDown = 9;

	// Slots of the PlayerInputHandler table. CanProcess never moves; the
	// Process* ones moved by two on 1.7.99, which put two new ones ahead.
	struct Slots
	{
		std::size_t canProcess;
		std::size_t thumbstick;
		std::size_t mouseMove;
		std::size_t button;
	};

	[[nodiscard]] constexpr Slots SlotsFor(bool a_atLeast1799) noexcept
	{
		return a_atLeast1799 ? Slots{ 1, 4, 5, 6 } : Slots{ 1, 2, 3, 4 };
	}

	[[nodiscard]] constexpr bool IsWheel(std::uint32_t a_type, std::uint32_t a_device, std::uint32_t a_id) noexcept
	{
		return a_type == kTypeButton && a_device == kDeviceMouse && (a_id == kWheelUp || a_id == kWheelDown);
	}

	// The look handler does nothing but turn the camera, so everything it asks
	// for is refused. A camera state also hears the point-of-view key, whose
	// release it must not lose, so only the wheel is refused there.
	[[nodiscard]] constexpr bool Refuses(bool a_lookHandler, std::uint32_t a_type, std::uint32_t a_device, std::uint32_t a_id) noexcept
	{
		return a_lookHandler || IsWheel(a_type, a_device, a_id);
	}

	// True when a_vtable is a table of class a_name (decorated, ".?AV...@@") for
	// the base that sits a_offset bytes into the object. Reads only inside
	// [a_base, a_base + a_size), so a table another mod allocated is refused
	// instead of followed.
	[[nodiscard]] inline bool IsVtableOf(std::uintptr_t a_base, std::size_t a_size, std::uintptr_t a_vtable,
		const char* a_name, std::uint32_t a_offset) noexcept
	{
		const auto inside = [&](std::uintptr_t a_at, std::size_t a_count) {
			return a_at >= a_base && a_count <= a_size && a_at - a_base <= a_size - a_count;
		};
		if (a_vtable < sizeof(std::uintptr_t) || !inside(a_vtable - sizeof(std::uintptr_t), 2 * sizeof(std::uintptr_t))) {
			return false;
		}
		std::uintptr_t locator = 0;
		std::memcpy(&locator, reinterpret_cast<const void*>(a_vtable - sizeof(locator)), sizeof(locator));
		std::uint32_t fields[6]{};  // signature, offset, cdOffset, type, hierarchy, self
		if (!inside(locator, sizeof(fields))) {
			return false;
		}
		std::memcpy(fields, reinterpret_cast<const void*>(locator), sizeof(fields));
		if (fields[0] != 1 || fields[1] != a_offset || fields[5] != locator - a_base) {
			return false;
		}
		const auto        name = a_base + fields[3] + 0x10;
		const std::size_t length = std::strlen(a_name) + 1;
		return inside(name, length) && std::memcmp(reinterpret_cast<const void*>(name), a_name, length) == 0;
	}

	// What the camera looks like at one moment.
	struct Pose
	{
		std::uint32_t state = 0;
		float         zoom = 0.0f;
		float         freeX = 0.0f;
		float         freeY = 0.0f;
		float         heading = 0.0f;
		float         pitch = 0.0f;
	};

	// Name of the first thing that differs, or nullptr. Angles compare around
	// the circle, so a heading that crosses zero is not a change.
	[[nodiscard]] inline const char* FirstChange(const Pose& a_from, const Pose& a_to) noexcept
	{
		constexpr float kStep = 0.01f;
		const auto      turned = [](float a, float b) { return std::fabs(std::remainder(a - b, 6.2831853f)) > kStep; };
		if (a_from.state != a_to.state) {
			return "camera state";
		}
		if (std::fabs(a_from.zoom - a_to.zoom) > kStep) {
			return "zoom";
		}
		if (turned(a_from.freeX, a_to.freeX) || turned(a_from.freeY, a_to.freeY)) {
			return "free rotation";
		}
		if (turned(a_from.heading, a_to.heading)) {
			return "heading";
		}
		if (turned(a_from.pitch, a_to.pitch)) {
			return "pitch";
		}
		return nullptr;
	}
}
