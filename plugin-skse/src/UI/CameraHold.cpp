// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

// CameraHold.cpp
// Honest Work - Workers of Skyrim
//
// How the engine gets here. Before an input batch is dispatched the control map
// writes a user event name on each event, or an empty one when the control
// group is switched off. PlayerControls then offers the event to each input
// handler: CanProcess, and Process* when it says yes. The look handler and the
// camera states compare that name and nothing else, so once anything switches
// the groups back on, a host that relied on them no longer holds the camera.
// Some camera mods also call the look handler's ProcessMouseMove directly,
// past CanProcess. Hence both are refused here, whatever the name says.

#include "UI/CameraHold.h"

#include "UI/CameraHoldRules.h"

#include "RE/B/BSInputDeviceManager.h"
#include "RE/B/ButtonEvent.h"
#include "RE/C/ControlMap.h"
#include "RE/I/InputEvent.h"
#include "RE/L/LookHandler.h"
#include "RE/M/MouseMoveEvent.h"
#include "RE/P/PlayerCamera.h"
#include "RE/P/PlayerCharacter.h"
#include "RE/P/PlayerControls.h"
#include "RE/T/ThirdPersonState.h"
#include "RE/F/FirstPersonState.h"

#include <array>
#include <cstdint>
#include <string>

namespace HonestWork::UI::CameraHold
{
	namespace
	{
		namespace Rules = CameraHoldRules;
		using Handler = RE::PlayerInputHandler;
		using CanProcessFn = bool (*)(Handler*, RE::InputEvent*);
		using ProcessFn = void (*)(Handler*, RE::InputEvent*, void*);

		constexpr int kMaxWheelLines = 3;

		FocusFn g_hasFocus = nullptr;
		bool    g_tried = false;
		int     g_installed = 0;

		struct Opening
		{
			bool        active = false;
			Rules::Pose start;
			int         wheelRefused = 0;
			int         lookRefused = 0;
			int         directRefused = 0;
			int         wheelSeen = 0;
			int         wheelNamed = 0;
			int         mouseSeen = 0;
			int         mouseNamed = 0;
			int         lookCleared = 0;
			bool        controlsWereOff = false;
			bool        controlsNoted = false;
			bool        changeNoted = false;
			std::string lastEvent = "none";
		};
		Opening g_open;

		bool Held()
		{
			return g_hasFocus && g_hasFocus();
		}

		std::uint32_t IdOf(const RE::InputEvent* a_event)
		{
			const auto* id = a_event->HasIDCode() ? a_event->AsIDEvent() : nullptr;
			return id ? id->GetIDCode() : 0;
		}

		bool Refuses(bool a_look, const RE::InputEvent* a_event)
		{
			return a_event && Rules::Refuses(a_look, static_cast<std::uint32_t>(a_event->GetEventType()),
								  static_cast<std::uint32_t>(a_event->GetDevice()), IdOf(a_event));
		}

		std::uint32_t EnabledControls()
		{
			auto* map = RE::ControlMap::GetSingleton();
			return map ? static_cast<std::uint32_t>(map->GetRuntimeData().enabledControls.underlying()) : 0;
		}

		Rules::Pose ReadPose()
		{
			Rules::Pose pose;
			if (auto* camera = RE::PlayerCamera::GetSingleton(); camera && camera->currentState) {
				auto* state = camera->currentState.get();
				pose.state = static_cast<std::uint32_t>(state->id);
				using States = RE::CameraStates::CameraState;
				if (pose.state == States::kThirdPerson || pose.state == States::kMount || pose.state == States::kBleedout ||
					pose.state == States::kDragon) {
					const auto* third = static_cast<const RE::ThirdPersonState*>(state);
					pose.zoom = third->targetZoomOffset;
					pose.freeX = third->freeRotation.x;
					pose.freeY = third->freeRotation.y;
				}
			}
			if (const auto* player = RE::PlayerCharacter::GetSingleton()) {
				pose.heading = player->data.angle.z;
				pose.pitch = player->data.angle.x;
			}
			return pose;
		}

		std::string Text(const Rules::Pose& a_pose)
		{
			return fmt::format("state {} zoom {:.3f} free ({:.3f}, {:.3f}) heading {:.3f} pitch {:.3f}",
				a_pose.state, a_pose.zoom, a_pose.freeX, a_pose.freeY, a_pose.heading, a_pose.pitch);
		}

		// One set of originals per class: two classes can share a function and
		// still have different hooks from other mods in their own tables.
		template <int I>
		struct Hook
		{
			static inline CanProcessFn canProcess = nullptr;
			static inline ProcessFn    thumbstick = nullptr;
			static inline ProcessFn    mouseMove = nullptr;
			static inline ProcessFn    button = nullptr;
			static constexpr bool      kLook = I == 0;

			static bool CanProcess(Handler* a_this, RE::InputEvent* a_event)
			{
				if (!canProcess(a_this, a_event)) {
					return false;
				}
				if (!Refuses(kLook, a_event) || !Held()) {
					return true;
				}
				++(kLook ? g_open.lookRefused : g_open.wheelRefused);
				return false;
			}

			static bool RefuseDirect(RE::InputEvent* a_event)
			{
				if (!Refuses(kLook, a_event) || !Held()) {
					return false;
				}
				++g_open.directRefused;
				return true;
			}

			static void Thumbstick(Handler* a_this, RE::InputEvent* a_event, void* a_data)
			{
				if (!RefuseDirect(a_event)) {
					thumbstick(a_this, a_event, a_data);
				}
			}

			static void MouseMove(Handler* a_this, RE::InputEvent* a_event, void* a_data)
			{
				if (!RefuseDirect(a_event)) {
					mouseMove(a_this, a_event, a_data);
				}
			}

			static void Button(Handler* a_this, RE::InputEvent* a_event, void* a_data)
			{
				if (!RefuseDirect(a_event)) {
					button(a_this, a_event, a_data);
				}
			}
		};

		template <class F>
		void Swap(std::uintptr_t a_table, std::size_t a_slot, F& a_original, F a_ours)
		{
			const auto at = a_table + a_slot * sizeof(std::uintptr_t);
			a_original = *reinterpret_cast<F*>(at);
			REL::safe_write(at, &a_ours, sizeof(a_ours));
		}

		// The table comes from the live object and is checked against its own
		// type name, so no address is looked up and a wrong one is refused.
		template <int I>
		void Install(const char* a_what, const char* a_type, Handler* a_handler, std::uint32_t a_offset)
		{
			if (!a_handler) {
				spdlog::warn("CameraHold: {} not found; it keeps hearing the mouse", a_what);
				return;
			}
			const auto  base = REL::Module::get().base();
			const auto* dos = reinterpret_cast<const std::uint8_t*>(base);
			// SizeOfImage: e_lfanew at 0x3C, then 0x50 into the PE32+ headers.
			const auto size = *reinterpret_cast<const std::uint32_t*>(dos + *reinterpret_cast<const std::uint32_t*>(dos + 0x3C) + 0x50);
			const auto table = *reinterpret_cast<const std::uintptr_t*>(a_handler);
			if (!Rules::IsVtableOf(base, size, table, a_type, a_offset)) {
				spdlog::warn("CameraHold: {} has an unexpected table; it keeps hearing the mouse", a_what);
				return;
			}
			const auto slots = Rules::SlotsFor(REL::Module::get().version() >= SKSE::RUNTIME_SSE_1_7_99);
			using H = Hook<I>;
			Swap<CanProcessFn>(table, slots.canProcess, H::canProcess, &H::CanProcess);
			if constexpr (H::kLook) {
				Swap<ProcessFn>(table, slots.thumbstick, H::thumbstick, &H::Thumbstick);
				Swap<ProcessFn>(table, slots.mouseMove, H::mouseMove, &H::MouseMove);
			} else {
				Swap<ProcessFn>(table, slots.button, H::button, &H::Button);
			}
			++g_installed;
		}

		template <class State>
		Handler* StateHandler(RE::CameraStates::CameraState a_id)
		{
			auto* camera = RE::PlayerCamera::GetSingleton();
			auto* state = camera ? camera->GetRuntimeData().cameraStates[a_id].get() : nullptr;
			return state ? static_cast<Handler*>(static_cast<State*>(state)) : nullptr;
		}

		void InstallOnce()
		{
			if (g_tried) {
				return;
			}
			g_tried = true;
			using States = RE::CameraStates::CameraState;
			auto* controls = RE::PlayerControls::GetSingleton();
			Install<0>("look handler", ".?AULookHandler@@", controls ? controls->lookHandler : nullptr, 0);
			Install<1>("third person", ".?AVThirdPersonState@@", StateHandler<RE::ThirdPersonState>(States::kThirdPerson), 0x20);
			Install<2>("mount", ".?AVHorseCameraState@@", StateHandler<RE::ThirdPersonState>(States::kMount), 0x20);
			Install<3>("dragon", ".?AVDragonCameraState@@", StateHandler<RE::ThirdPersonState>(States::kDragon), 0x20);
			Install<4>("bleedout", ".?AVBleedoutCameraState@@", StateHandler<RE::ThirdPersonState>(States::kBleedout), 0x20);
			Install<5>("first person", ".?AVFirstPersonState@@", StateHandler<RE::FirstPersonState>(States::kFirstPerson), 0x20);
			spdlog::info("CameraHold: {} of 6 camera inputs guarded on runtime {}", g_installed,
				REL::Module::get().version().string("."));
		}

		// Where the engine's own controls sit among the input sinks; -1 = absent.
		int PositionOfControls()
		{
			auto*       devices = RE::BSInputDeviceManager::GetSingleton();
			const auto* controls = reinterpret_cast<const void*>(RE::PlayerControls::GetSingleton());
			int         at = 0;
			if (devices) {
				for (const auto* sink : devices->sinks) {
					if (static_cast<const void*>(sink) == controls) {
						return at;
					}
					++at;
				}
			}
			return -1;
		}
	}

	void SetFocusTest(FocusFn a_hasFocus)
	{
		g_hasFocus = a_hasFocus;
	}

	void Opened(const char* a_how, const char* a_host)
	{
		InstallOnce();
		g_open = Opening{};
		g_open.active = true;
		g_open.start = ReadPose();
		spdlog::info("CameraHold: opened ({}) on {}: {}; controls 0x{:X}; engine sink at {}; {} of 6 guarded",
			a_how, a_host, Text(g_open.start), EnabledControls(), PositionOfControls(), g_installed);
	}

	void Closed(const char* a_how)
	{
		if (!g_open.active) {
			return;
		}
		g_open.active = false;
		spdlog::info("CameraHold: closed ({}): {}; refused wheel {} look {} direct {}; arrived wheel {} ({} named) "
					 "mouse {} ({} named); look value cleared {}; camera {}",
			a_how, Text(ReadPose()), g_open.wheelRefused, g_open.lookRefused, g_open.directRefused, g_open.wheelSeen,
			g_open.wheelNamed, g_open.mouseSeen, g_open.mouseNamed, g_open.lookCleared,
			g_open.changeNoted ? "MOVED" : "still");
	}

	void BeforeEngine(RE::InputEvent* a_events)
	{
		if (!g_open.active || !Held()) {
			return;
		}
		const auto controls = EnabledControls();
		using Flag = RE::ControlMap::UEFlag;
		const auto camera = static_cast<std::uint32_t>(Flag::kLooking) | static_cast<std::uint32_t>(Flag::kWheelZoom);
		if ((controls & camera) == 0) {
			g_open.controlsWereOff = true;
		} else if (g_open.controlsWereOff && !g_open.controlsNoted) {
			g_open.controlsNoted = true;
			spdlog::info("CameraHold: something switched the camera controls back on with the panel open (0x{:X})", controls);
		}
		for (auto* event = a_events; event; event = event->next) {
			const auto  type = static_cast<std::uint32_t>(event->GetEventType());
			const auto  device = static_cast<std::uint32_t>(event->GetDevice());
			const auto  id = IdOf(event);
			const char* name = event->QUserEvent().c_str();
			const bool  named = name && *name;
			g_open.lastEvent = fmt::format("type {} device {} id {} '{}'", type, device, id, named ? name : "");
			if (Rules::IsWheel(type, device, id)) {
				++g_open.wheelSeen;
				g_open.wheelNamed += named;
				if (g_open.wheelSeen <= kMaxWheelLines) {
					spdlog::info("CameraHold: wheel {} arrived as '{}', controls 0x{:X}", id, named ? name : "", controls);
				}
			} else if (type == Rules::kTypeMouseMove) {
				++g_open.mouseSeen;
				g_open.mouseNamed += named;
			}
		}
	}

	void AfterEngine()
	{
		if (!g_open.active || !Held()) {
			return;
		}
		if (auto* controls = RE::PlayerControls::GetSingleton(); controls && g_installed > 0) {
			auto& look = controls->data.lookInputVec;
			if (look.x != 0.0f || look.y != 0.0f) {
				look.x = 0.0f;
				look.y = 0.0f;
				++g_open.lookCleared;
			}
		}
		if (g_open.changeNoted) {
			return;
		}
		const auto now = ReadPose();
		if (const char* what = Rules::FirstChange(g_open.start, now)) {
			g_open.changeNoted = true;
			spdlog::warn("CameraHold: {} changed with the panel open: {} -> {}; last event {}; controls 0x{:X}", what,
				Text(g_open.start), Text(now), g_open.lastEvent, EnabledControls());
		}
	}
}
