// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

#include "Core/ChopSandboxGuard.h"

#include "RE/I/IProcedureTreeItem.h"
#include "REX/W32/KERNEL32.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <cstring>
#include <limits>

namespace HonestWork::Core::ChopSandboxGuard
{
	namespace
	{
		// RVAs and virtual slots verified against the Steam 1.6.1170 executable.
		// The SKSE DLL still supports the other runtimes for its existing features.
		constexpr std::uintptr_t kSandboxTable = 0x1855820;
		constexpr std::uintptr_t kSandboxStateTable = 0x1855990;
		constexpr std::uintptr_t kRadiusTable = 0x1849D68;
		constexpr std::uintptr_t kCustomPackageDataTable = 0x18B7720;

		constexpr std::uintptr_t kSandbox09 = 0x476140;
		constexpr std::uintptr_t kSandbox0A = 0x476570;
		constexpr std::uintptr_t kSandbox0B = 0x476430;
		constexpr std::uintptr_t kSandbox0C = 0x4766E0;
		constexpr std::uintptr_t kRadiusCell = 0x440F40;
		constexpr std::uintptr_t kRadiusWorldspace = 0x440FB0;
		constexpr std::uintptr_t kRadiusValid = 0x441250;
		constexpr std::uintptr_t kRestoreCustomData = 0x7A40B0;
		constexpr std::uintptr_t kLookupReference = 0x179710;
		constexpr std::uintptr_t kLookupAndClearInvalidHandle = 0x1795F0;
		constexpr std::uintptr_t kGetWorldspace = 0x2ED870;

		using ExecState = RE::IProcedureTreeItem::ExecStateContext;
		using SandboxMethod = void (*)(void*, ExecState*);
		using SandboxQuery = void (*)(void*, ExecState*, void*);
		using RefPointer = RE::NiPointer<RE::TESObjectREFR>;
		using Lookup = bool (*)(const RE::RefHandle&, RefPointer&);
		using LookupMutable = bool (*)(RE::RefHandle&, RefPointer&);
		using Worldspace = RE::TESWorldSpace* (*)(const RE::TESObjectREFR*);

		// ActorPackage's load pass constructs this pair after resolving its
		// TESPackage. The actor's currently running package can be a different one.
		struct PackageLoadArgs
		{
			RE::BGSLoadFormBuffer* buffer;
			RE::TESPackage* package;
		};
		static_assert(offsetof(PackageLoadArgs, package) == 0x8);
		using RestoreMethod = void (*)(void*, const PackageLoadArgs*);

		enum class Path
		{
			Unrelated,
			Sandbox,
			Restore
		};

		struct Context
		{
			Path path{};
			RE::Actor* actor{};
			const RE::TESObjectREFR* linkedTarget{};
		};

		std::uintptr_t gameBase{};
		const RE::TESPackage* chopPackage{};
		RE::BGSKeyword* linkCustom02{};
		std::atomic_bool installed{};
		std::atomic_uint reported{};
		thread_local Context context{};

		template <class Function>
		Function Engine(std::uintptr_t rva)
		{
			return reinterpret_cast<Function>(gameBase + rva);
		}

		RE::TESObjectCELL* AttachedCell(const RE::TESObjectREFR* reference)
		{
			auto* cell = reference ? reference->GetParentCell() : nullptr;
			return cell && cell->IsAttached() ? cell : nullptr;
		}

		bool HasVirtualTable(const void* object, std::uintptr_t table)
		{
			std::uintptr_t actual{};
			if (object) {
				std::memcpy(&actual, object, sizeof(actual));
			}
			return actual == gameBase + table;
		}

		class ContextScope
		{
		public:
			explicit ContextScope(const ExecState* state) : previous(context)
			{
				context = {};
				const auto* exec = installed.load(std::memory_order_acquire) && state ? state->context : nullptr;
				if (exec && exec->package && exec->package->package == chopPackage) {
					auto* actor = exec->actor;
					context = { Path::Sandbox, actor, AttachedCell(actor) ? actor->GetLinkedRef(linkCustom02) : nullptr };
				}
			}

			explicit ContextScope(const PackageLoadArgs* args) : previous(context)
			{
				context = installed.load(std::memory_order_acquire) && args && args->package == chopPackage ?
				              Context{ Path::Restore } :
				              Context{};
			}

			~ContextScope() { context = previous; }
			ContextScope(const ContextScope&) = delete;
			ContextScope& operator=(const ContextScope&) = delete;

		private:
			Context previous;
		};

		void ReportDeferred()
		{
			const auto bit = context.path == Path::Restore ? 1u : 2u;
			if (!(reported.fetch_or(bit, std::memory_order_relaxed) & bit)) {
				spdlog::info("F37E4: chop Sandbox deferred during {} (cell or reference unavailable).",
					context.path == Path::Restore ? "save restore" : "AI update");
			}
		}

		RE::TESWorldSpace* AttachedWorldspace(const RE::TESObjectCELL* cell)
		{
			// An attached interior has a valid cell and no worldspace.
			return cell && cell->IsExteriorCell() ? cell->GetRuntimeData().worldSpace : nullptr;
		}

		bool WorkerReady()
		{
			return context.path != Path::Sandbox || AttachedCell(context.actor);
		}

		RefPointer ResolveRadiusReference(const void* location)
		{
			// BGSAIWorldLocationRefRadius stores the actual reference handle at +8.
			// Resolve and pin it before inspecting its cell. This runs only on its vtable.
			RE::RefHandle handle{};
			std::memcpy(&handle, static_cast<const std::byte*>(location) + 0x8, sizeof(handle));
			return RE::TESObjectREFR::LookupByHandle(handle);
		}

		RE::TESObjectCELL* CheckedRadiusCell(const void* location)
		{
			const auto reference = ResolveRadiusReference(location);
			const bool matchesLink = context.path == Path::Restore || reference.get() == context.linkedTarget;
			auto* cell = matchesLink && WorkerReady() ? AttachedCell(reference.get()) : nullptr;
			if (!cell) {
				ReportDeferred();
			}
			return cell;
		}

		RE::TESObjectCELL* RadiusCell(const void* location)
		{
			if (context.path == Path::Unrelated) {
				return Engine<decltype(&RadiusCell)>(kRadiusCell)(location);
			}
			return CheckedRadiusCell(location);
		}

		RE::TESWorldSpace* RadiusWorldspace(const void* location)
		{
			if (context.path == Path::Unrelated) {
				return Engine<decltype(&RadiusWorldspace)>(kRadiusWorldspace)(location);
			}
			return AttachedWorldspace(CheckedRadiusCell(location));
		}

		bool RadiusValid(const void* location)
		{
			if (context.path == Path::Unrelated) {
				return Engine<decltype(&RadiusValid)>(kRadiusValid)(location);
			}
			// The original tests for a resolvable worldspace OR parent cell.
			// For the chop package, require that cell to be attached.
			return CheckedRadiusCell(location) != nullptr;
		}

		template <std::uintptr_t Original>
		void SandboxWithContext(void* sandbox, ExecState* state)
		{
			const ContextScope scope(state);
			Engine<SandboxMethod>(Original)(sandbox, state);
		}

		void SandboxQueryWithContext(void* sandbox, ExecState* state, void* output)
		{
			const ContextScope scope(state);
			Engine<SandboxQuery>(kSandbox0A)(sandbox, state, output);
		}

		void SandboxUpdate(void* sandbox, ExecState* state)
		{
			const ContextScope scope(state);
			if (context.path == Path::Sandbox) {
				if (!WorkerReady() || !context.linkedTarget) {
					// Leave the procedure pending while its actor or link is unavailable.
					ReportDeferred();
					return;
				}
				const auto* node = state->nodeState;
				if (HasVirtualTable(node, kSandboxStateTable)) {
					const void* location{};
					std::memcpy(&location, reinterpret_cast<const std::byte*>(node) + 0x28, sizeof(location));
					if (HasVirtualTable(location, kRadiusTable)) {
						const auto anchor = ResolveRadiusReference(location);
						if (anchor.get() == context.linkedTarget && !AttachedCell(anchor.get())) {
							ReportDeferred();
							return;
						}
					}
				}
			}
			Engine<SandboxMethod>(kSandbox0C)(sandbox, state);
		}

		void RestoreCustomData(void* packageData, const PackageLoadArgs* args)
		{
			const ContextScope scope(args);
			// The state finalizer tries RadiusWorldspace and RadiusCell directly.
			// Two nulls select its own cleanup of an unavailable cached location.
			Engine<RestoreMethod>(kRestoreCustomData)(packageData, args);
		}

		bool FilterLookup(bool found, RefPointer& reference)
		{
			if (context.path != Path::Unrelated && found &&
				(!WorkerReady() || !AttachedCell(reference.get()))) {
				// Keep the serialized handle. Let the caller follow its no-reference path
				// with an empty smart pointer rather than use this ref's cell and position.
				reference.reset();
				ReportDeferred();
				return false;
			}
			return found;
		}

		bool LookupTarget(const RE::RefHandle& handle, RefPointer& reference)
		{
			return FilterLookup(Engine<Lookup>(kLookupReference)(handle, reference), reference);
		}

		bool LookupTargetMutable(RE::RefHandle& handle, RefPointer& reference)
		{
			// Preserve the engine helper's normal handling of genuinely invalid handles.
			return FilterLookup(Engine<LookupMutable>(kLookupAndClearInvalidHandle)(handle, reference), reference);
		}

		RE::TESWorldSpace* QueryWorldspace(const RE::TESObjectREFR* reference)
		{
			if (context.path == Path::Unrelated) {
				return Engine<Worldspace>(kGetWorldspace)(reference);
			}
			auto* cell = AttachedCell(reference);
			if (!cell) {
				ReportDeferred();
			}
			// Do not re-enter GetWorldspace after the check. It can fall back to
			// GetSaveParentCell if the reference loses its live cell.
			return AttachedWorldspace(cell);
		}

		struct Patch
		{
			std::uintptr_t address{};
			std::array<std::uint8_t, 8> original{};
			std::array<std::uint8_t, 8> replacement{};
			std::size_t size{};
		};

		template <class Function>
		Patch VirtualSlot(std::uintptr_t table, std::size_t index, std::uintptr_t original, Function replacement)
		{
			Patch patch{ gameBase + table + index * sizeof(std::uintptr_t) };
			const auto oldAddress = gameBase + original;
			const auto newAddress = reinterpret_cast<std::uintptr_t>(replacement);
			patch.size = sizeof(oldAddress);
			std::memcpy(patch.original.data(), &oldAddress, patch.size);
			std::memcpy(patch.replacement.data(), &newAddress, patch.size);
			return patch;
		}

		bool EncodeCall(std::array<std::uint8_t, 8>& bytes, std::uintptr_t site, std::uintptr_t target)
		{
			const auto displacement = static_cast<std::int64_t>(target) - static_cast<std::int64_t>(site + 5);
			if (displacement < (std::numeric_limits<std::int32_t>::min)() ||
				displacement > (std::numeric_limits<std::int32_t>::max)()) {
				return false;
			}
			const auto rel32 = static_cast<std::int32_t>(displacement);
			bytes[0] = 0xE8;
			std::memcpy(bytes.data() + 1, &rel32, sizeof(rel32));
			return true;
		}

		struct CallSite
		{
			std::uintptr_t site;
			std::uintptr_t original;
			std::size_t thunk;
		};

		constexpr std::array kCalls{
			CallSite{ 0x476E8D, kLookupReference, 0 },
			CallSite{ 0x477473, kLookupReference, 0 },
			CallSite{ 0x477B21, kLookupReference, 0 },
			CallSite{ 0x4786A3, kLookupAndClearInvalidHandle, 1 },
			CallSite{ 0x476F71, kGetWorldspace, 2 },
			CallSite{ 0x477118, kGetWorldspace, 2 },
			CallSite{ 0x477506, kGetWorldspace, 2 },
			CallSite{ 0x477B58, kGetWorldspace, 2 },
			CallSite{ 0x4786BD, kGetWorldspace, 2 },
			CallSite{ 0x4786DA, kGetWorldspace, 2 }
		};

		template <std::size_t N>
		bool Apply(const std::array<Patch, N>& patches)
		{
			for (const auto& patch : patches) {
				if (!REL::verify_code(patch.address, patch.original.data(), patch.size)) {
					spdlog::warn("F37E4: unexpected engine code or virtual slot at RVA {:X}; guard disabled.",
						patch.address - gameBase);
					return false;
				}
			}

			std::size_t written = 0;
			bool complete = true;
			for (const auto& patch : patches) {
				if (!REL::safe_write(patch.address, patch.replacement.data(), patch.size,
						patch.original.data(), patch.size)) {
					complete = false;
					break;
				}
				++written;
				const auto* address = reinterpret_cast<const void*>(patch.address);
				if (!REL::verify_code(patch.address, patch.replacement.data(), patch.size) ||
					!REX::W32::FlushInstructionCache(REX::W32::GetCurrentProcess(), address, patch.size)) {
					complete = false;
					break;
				}
			}
			if (complete) {
				return true;
			}

			// Until activation all thunks forward to the verified original entry points,
			// including if a competing patch prevents a rollback.
			while (written > 0) {
				const auto& patch = patches[--written];
				if (REL::safe_write(patch.address, patch.original.data(), patch.size,
						patch.replacement.data(), patch.size)) {
					REX::W32::FlushInstructionCache(REX::W32::GetCurrentProcess(),
						reinterpret_cast<const void*>(patch.address), patch.size);
				}
			}
			spdlog::error("F37E4: could not install the complete chop Sandbox guard.");
			return false;
		}

		bool Install()
		{
			const std::array slots{
				VirtualSlot(kSandboxTable, 0x09, kSandbox09, &SandboxWithContext<kSandbox09>),
				VirtualSlot(kSandboxTable, 0x0A, kSandbox0A, &SandboxQueryWithContext),
				VirtualSlot(kSandboxTable, 0x0B, kSandbox0B, &SandboxWithContext<kSandbox0B>),
				VirtualSlot(kSandboxTable, 0x0C, kSandbox0C, &SandboxUpdate),
				VirtualSlot(kCustomPackageDataTable, 0x07, kRestoreCustomData, &RestoreCustomData),
				VirtualSlot(kRadiusTable, 0x08, kRadiusCell, &RadiusCell),
				VirtualSlot(kRadiusTable, 0x09, kRadiusWorldspace, &RadiusWorldspace),
				VirtualSlot(kRadiusTable, 0x12, kRadiusValid, &RadiusValid)
			};

			const std::array targets{
				reinterpret_cast<std::uintptr_t>(&LookupTarget),
				reinterpret_cast<std::uintptr_t>(&LookupTargetMutable),
				reinterpret_cast<std::uintptr_t>(&QueryWorldspace)
			};
			constexpr std::size_t stubSize = 16;
			const auto stubBytes = targets.size() * stubSize;
			SKSE::AllocTrampoline(stubBytes);
			auto* stubs = static_cast<std::uint8_t*>(SKSE::GetTrampoline().allocate(stubBytes));
			for (std::size_t i = 0; i < targets.size(); ++i) {
				// JMP [RIP+0] followed by its 64-bit target. A tail jump preserves
				// the original call's stack and Win64 argument registers.
				std::array<std::uint8_t, stubSize> stub{ 0xFF, 0x25 };
				std::memcpy(stub.data() + 6, &targets[i], sizeof(targets[i]));
				std::memcpy(stubs + i * stubSize, stub.data(), stub.size());
			}
			if (!REX::W32::FlushInstructionCache(REX::W32::GetCurrentProcess(), stubs, stubBytes)) {
				spdlog::error("F37E4: could not prepare the chop Sandbox guard trampoline.");
				return false;
			}

			std::array<Patch, slots.size() + kCalls.size()> patches{};
			std::copy(slots.begin(), slots.end(), patches.begin());
			for (std::size_t i = 0; i < kCalls.size(); ++i) {
				const auto& call = kCalls[i];
				auto& patch = patches[slots.size() + i];
				patch.address = gameBase + call.site;
				patch.size = 5;
				const auto thunk = reinterpret_cast<std::uintptr_t>(stubs + call.thunk * stubSize);
				if (!EncodeCall(patch.original, patch.address, gameBase + call.original) ||
					!EncodeCall(patch.replacement, patch.address, thunk)) {
					spdlog::error("F37E4: chop Sandbox call at RVA {:X} is out of trampoline range.", call.site);
					return false;
				}
			}
			return Apply(patches);
		}
	}

	void OnDataLoaded()
	{
		const auto& module = REL::Module::get();
		if (module.version() != SKSE::RUNTIME_SSE_1_6_1170) {
			spdlog::info("F37E4: chop Sandbox guard is available for Skyrim 1.6.1170.");
			return;
		}
		auto* data = RE::TESDataHandler::GetSingleton();
		chopPackage = data ? data->LookupForm<RE::TESPackage>(0x853, "HonestWork.esp") : nullptr;
		linkCustom02 = data ? data->LookupForm<RE::BGSKeyword>(0x5D5E7, "Skyrim.esm") : nullptr;
		if (!chopPackage || !linkCustom02) {
			spdlog::warn("F37E4: chop package or LinkCustom02 could not be resolved.");
			return;
		}
		gameBase = module.base();
		if (Install()) {
			installed.store(true, std::memory_order_release);
			spdlog::info("F37E4: chop Sandbox guard active for {:08X}.", chopPackage->GetFormID());
		}
	}
}

