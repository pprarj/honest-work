// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

#include "Core/ChopPermit.h"
#include "Core/ChopPermitState.h"
#include "RE/E/ExtraUsedMarkers.h"
#include <algorithm>
#include <mutex>

namespace HonestWork::Core::ChopPermit
{
    namespace
    {
        std::mutex mutex;
        State state;
        std::uint64_t epoch{};
        constexpr std::uint32_t kNamespace = 0x48574350; // HWCP
        constexpr std::uint32_t kJournal = 0x43504552; // CPER

        std::uint32_t ID(const RE::TESForm* form) { return form ? form->GetFormID() : 0; }

        class Engine
        {
        public:
            View Read(const Entry& e)
            {
                auto* block = RE::TESForm::LookupByID<RE::TESObjectREFR>(e.block);
                auto* worker = RE::TESForm::LookupByID<RE::Actor>(e.worker);
                if (!block || !block->GetParentCell() || !block->GetParentCell()->IsAttached() || !block->Is3DLoaded()) return {};
                auto* data = RE::TESDataHandler::GetSingleton();
                auto* base = data ? data->LookupForm(0x7022E, "Skyrim.esm") : nullptr;
                // TODO-VERIFY: 0A91BF (Skyrim.esm) - snowy chopping block base, read offline; not yet confirmed in game.
                auto* snowBase = data ? data->LookupForm(0xA91BF, "Skyrim.esm") : nullptr;
                auto* player = RE::PlayerCharacter::GetSingleton();
                const auto* markers = block->extraList.GetByType<RE::ExtraUsedMarkers>();
                // Conservatively refuse any marker, including reservations. Empty
                // markers alone do not prove absence: also inspect the player.
                const bool busy = (markers && !markers->usedMarkers.empty()) ||
                    (player && player->GetOccupiedFurniture().get().get() == block);
                return {true, worker && !worker->IsDead() && !block->IsDisabled() && !block->IsDeleted() &&
                    ((base && block->GetBaseObject() == base) || (snowBase && block->GetBaseObject() == snowBase)), busy, ID(block->GetOwner()),
                    ID(block->extraList.GetOwner()), player ? ID(player->GetActorBase()) : 0,
                    worker ? ID(worker->GetActorBase()) : 0};
            }

            bool CompareAssign(const Entry& e, std::uint32_t before, std::uint32_t after)
            {
                auto* block = RE::TESForm::LookupByID<RE::TESObjectREFR>(e.block);
                auto* owner = RE::TESForm::LookupByID(after);
                if (!block || !owner || ID(block->GetOwner()) != before || ID(block->extraList.GetOwner()) != before) return false;
                block->SetOwner(owner);
                const bool confirmed = ID(block->GetOwner()) == after && ID(block->extraList.GetOwner()) == after;
                spdlog::info("WOSK-PERMIT token={} worker={:08X} block={:08X} ownerBefore={:08X} ownerRequested={:08X} confirmed={}",
                    e.token, e.worker, e.block, before, after, confirmed);
                return confirmed;
            }
        };

        // Work carries a timeline epoch as well as a non-reused ticket. It never
        // relies on FIFO ordering of SKSE tasks or retains raw reference pointers.
        void Queue()
        {
            const auto* tasks = SKSE::GetTaskInterface();
            if (!tasks) return;
            std::uint64_t submitted;
            { std::scoped_lock lock(mutex); submitted = epoch; }
            tasks->AddTask([submitted]() {
                try {
                    std::scoped_lock lock(mutex);
                    if (submitted != epoch) return;
                    Engine engine;
                    for (const auto& e : state.entries) {
                        const auto token = e.token;
                        if (token) state.Pump(token, engine);
                    }
                } catch (...) { spdlog::error("WOSK-PERMIT: game task interrupted; journal retained"); }
            });
        }

        std::int32_t Request(RE::StaticFunctionTag*, RE::Actor* worker, RE::TESObjectREFR* block)
        {
            try {
                if (!worker || !block || !SKSE::GetTaskInterface()) return 0;
                std::int32_t token;
                { std::scoped_lock lock(mutex); token = state.Reserve(ID(worker), ID(block)); }
                Queue();
                return token; // request ID, never an acknowledgment of grant
            } catch (...) { return 0; }
        }

        std::int32_t Current(RE::StaticFunctionTag*, RE::Actor* worker)
        {
            std::scoped_lock lock(mutex); return worker ? state.Current(ID(worker)) : 0;
        }
        bool Begin(RE::StaticFunctionTag*, std::int32_t token)
        {
            std::scoped_lock lock(mutex); return state.Begin(token);
        }
        bool End(RE::StaticFunctionTag*, std::int32_t token)
        {
            std::scoped_lock lock(mutex); return state.End(token);
        }
        std::int32_t Stop(RE::StaticFunctionTag*, RE::Actor* worker, std::int32_t expected)
        {
            std::scoped_lock lock(mutex); return worker ? state.Stop(ID(worker), expected) : 0;
        }
        void Ack(RE::StaticFunctionTag*, std::int32_t token)
        {
            { std::scoped_lock lock(mutex); state.Ack(token); }
            Queue();
        }
        bool Active(RE::StaticFunctionTag*, RE::Actor* worker, RE::TESObjectREFR* block)
        {
            std::scoped_lock lock(mutex);
            const auto* e = worker ? state.Find(state.Current(ID(worker))) : nullptr;
            return e && !e->retired && e->block == ID(block) && e->phase == Phase::Active;
        }

        bool Bind(RE::BSScript::IVirtualMachine* vm)
        {
            if (!vm) return false;
            vm->RegisterFunction("RequestChopPermit", "WOSK_Native", Request);
            vm->RegisterFunction("CurrentChopPermit", "WOSK_Native", Current);
            vm->RegisterFunction("BeginChopApply", "WOSK_Native", Begin);
            vm->RegisterFunction("EndChopApply", "WOSK_Native", End);
            vm->RegisterFunction("StopChopPermit", "WOSK_Native", Stop);
            vm->RegisterFunction("AckChopCleanup", "WOSK_Native", Ack);
            vm->RegisterFunction("ChopPermitActive", "WOSK_Native", Active);
            spdlog::info("WOSK-PERMIT: WOSK_Native bound, protocol 1 (request/apply/retire/restore)");
            return true;
        }

        void Save(SKSE::SerializationInterface* ser)
        {
            std::scoped_lock lock(mutex);
            if (!ser->OpenRecord(kJournal, 1) || !ser->WriteRecordData(state.next)) {
                spdlog::error("WOSK-PERMIT: could not save journal header"); return;
            }
            for (const auto& e : state.entries) {
                // Field-wise fixed-width format: no compiler padding or pointers.
                const std::array<std::uint32_t, 9> row{static_cast<std::uint32_t>(e.token), e.worker, e.block,
                    e.original, e.assigned, static_cast<std::uint32_t>(e.phase), e.retired ? 1u : 0u, e.changed ? 1u : 0u, e.quarantined ? 1u : 0u};
                if (!ser->WriteRecordData(row.data(), static_cast<std::uint32_t>(sizeof(row))))
                    spdlog::error("WOSK-PERMIT: could not save journal entry {}", e.token);
            }
        }
        void Revert(SKSE::SerializationInterface*)
        {
            std::scoped_lock lock(mutex);
            ++epoch;
            const auto next = state.next;
            state = {};
            state.next = next; // never reuse an ID in this process, even on reload
        }
        void Load(SKSE::SerializationInterface* ser)
        {
            std::scoped_lock lock(mutex);
            std::uint32_t type{}, version{}, length{};
            while (ser->GetNextRecordInfo(type, version, length)) {
                if (type != kJournal || version != 1 || length != sizeof(std::int32_t) + 16 * 9 * sizeof(std::uint32_t)) continue;
                std::int32_t savedNext{};
                if (ser->ReadRecordData(savedNext) != sizeof(savedNext)) return;
                State loaded;
                // Keep the Windows max macro out of the standard-library call.
                loaded.next = (std::max)(state.next, savedNext);
                for (auto& e : loaded.entries) {
                    std::array<std::uint32_t, 9> row{};
                    if (ser->ReadRecordData(row.data(), static_cast<std::uint32_t>(sizeof(row))) != sizeof(row)) return;
                    e = {static_cast<std::int32_t>(row[0]), row[1], row[2], row[3], row[4], static_cast<Phase>(row[5]), row[6] != 0, row[7] != 0, row[8] != 0};
                    if (e.token < 0 || row[5] > static_cast<std::uint32_t>(Phase::Restore)) e.quarantined = true;
                    for (auto* id : {&e.worker, &e.block, &e.original, &e.assigned}) {
                        if (*id) {
                            RE::FormID resolved{};
                            if (ser->ResolveFormID(*id, resolved)) *id = resolved;
                            else { spdlog::error("WOSK-PERMIT: unresolved saved form {:08X}, ticket {} quarantined", *id, e.token); e.retired = true; e.quarantined = true; }
                        }
                    }
                }
                state = loaded;
                spdlog::info("WOSK-PERMIT: journal loaded; in-flight consumer pins preserved");
            }
        }
    }

    bool Register()
    {
        const auto* papyrus = SKSE::GetPapyrusInterface();
        const auto* ser = SKSE::GetSerializationInterface();
        if (!papyrus || !ser || !SKSE::GetTaskInterface()) return false;
        ser->SetUniqueID(kNamespace);
        ser->SetSaveCallback(Save);
        ser->SetLoadCallback(Load);
        ser->SetRevertCallback(Revert);
        return papyrus->Register(Bind);
    }
    void OnPostLoad() { Queue(); }
}
