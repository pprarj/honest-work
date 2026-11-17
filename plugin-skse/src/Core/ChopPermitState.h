// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

#pragma once

#include <array>
#include <cstdint>
#include <limits>

namespace HonestWork::Core::ChopPermit
{
    enum class Phase : std::uint32_t { Pending, Ready, Applying, Active, Cleaning, Restore };

    struct Entry
    {
        std::int32_t token{};
        std::uint32_t worker{}, block{}, original{}, assigned{};
        Phase phase{};
        bool retired{}, changed{}, quarantined{};
    };

    struct View
    {
        bool available{}, valid{}, busy{};
        std::uint32_t effective{}, direct{}, player{}, workerBase{};
    };

    // The caller serializes access. Engine reads/writes run only in game tasks.
    // An Applying/Cleaning consumer pins its entry until it acknowledges its
    // last package/link write. Retirement never releases that pin early.
    class State
    {
    public:
        std::array<Entry, 16> entries{};
        std::int32_t next{1};

        Entry* Find(std::int32_t token)
        {
            for (auto& e : entries) if (token > 0 && e.token == token) return &e;
            return nullptr;
        }

        std::int32_t Current(std::uint32_t worker) const
        {
            for (const auto& e : entries) if (e.token && e.worker == worker) return e.token;
            return 0;
        }

        std::int32_t Reserve(std::uint32_t worker, std::uint32_t block)
        {
            if (!worker || !block) return 0;
            if (const auto t = Current(worker)) {
                const auto* e = Find(t);
                return e->block == block && !e->retired ? t : 0;
            }
            for (const auto& e : entries) if (e.token && e.block == block) return 0;
            return Allocate(worker, block);
        }

        bool Begin(std::int32_t token)
        {
            auto* e = Find(token);
            if (!e || e->retired || e->phase != Phase::Ready) return false;
            e->phase = Phase::Applying;
            return true;
        }

        bool End(std::int32_t token)
        {
            auto* e = Find(token);
            if (!e || e->phase != Phase::Applying) return false;
            if (e->retired) return false;  // this writer must clean before Ack
            e->phase = Phase::Active;
            return true;
        }

        // expected=0 permits legacy cleanup only while this actor has no entry.
        // A delayed cleanup cannot take ownership of a newer actor's ticket.
        std::int32_t Stop(std::uint32_t worker, std::int32_t expected)
        {
            if (!worker) return 0;
            if (!expected) {
                if (Current(worker)) return 0;
                expected = Allocate(worker, 0);
            }
            auto* e = Find(expected);
            if (!e || e->worker != worker) return 0;
            e->retired = true;
            if (e->phase == Phase::Applying || e->phase == Phase::Cleaning || e->phase == Phase::Restore) return 0;
            e->phase = Phase::Cleaning;
            return expected;
        }

        bool Ack(std::int32_t token)
        {
            auto* e = Find(token);
            if (!e || !e->retired || (e->phase != Phase::Applying && e->phase != Phase::Cleaning)) return false;
            e->phase = Phase::Restore;
            return true;
        }

        // Adapter.CompareAssign rechecks BOTH direct and effective ownership at
        // the mutation boundary. Only explicit player ownership is ever changed;
        // absent/null/inherited ownership therefore needs no reconstruction.
        template <class Adapter>
        void Pump(std::int32_t token, Adapter& engine)
        {
            auto* e = Find(token);
            if (!e || e->quarantined) return;
            if (e->phase == Phase::Pending && !e->retired) {
                const auto v = engine.Read(*e);
                if (!v.available) return;
                if (!v.valid || v.busy) { *e = {}; return; }
                if (v.player && v.effective == v.player) {
                    if (v.direct != v.player || !v.workerBase) { *e = {}; return; }
                    e->original = v.player;
                    e->assigned = v.workerBase;
                    if (!engine.CompareAssign(*e, e->original, e->assigned)) { *e = {}; return; }
                    e->changed = true;
                }
                e->phase = Phase::Ready;  // grant recorded only after mutation
            }
            if (e->phase == Phase::Restore) {
                if (e->changed) {
                    const auto v = engine.Read(*e);
                    if (!v.available) return;  // retain journal and exclusivity
                    if (v.effective == e->assigned && v.direct == e->assigned) {
                        if (!engine.CompareAssign(*e, e->assigned, e->original)) return;
                    }
                    // A third-party owner wins; never overwrite it.
                }
                *e = {};
            }
        }

    private:
        std::int32_t Allocate(std::uint32_t worker, std::uint32_t block)
        {
            // Keep the Windows max macro out of the standard-library call.
            if (next <= 0 || next == (std::numeric_limits<std::int32_t>::max)()) return 0;
            for (auto& e : entries) {
                if (!e.token) { e = {}; e.token = next++; e.worker = worker; e.block = block; return e.token; }
            }
            return 0;
        }
    };
}
