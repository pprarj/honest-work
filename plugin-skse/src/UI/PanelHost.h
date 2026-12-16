// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

#pragma once

#include "PrismaUI_API.h"
#include "MagelightUI_API.h"
#include <array>
#include <atomic>
#include <functional>
#include <map>
#include <string>

namespace HonestWork::UI
{
    // One protocol and one command owner. All methods run on the game thread;
    // host callbacks copy their arguments before dispatching to that thread.
    class PanelHost
    {
    public:
        using Task = std::function<void()>;
        using Post = std::function<void(Task)>;
        using Listener = void (*)(const char*);
        using Ready = void (*)(PrismaView);
        void Connect(PRISMA_UI_API::IVPrismaUI1* prisma, const MAGELIGHT_API::MagelightApi4* magelight,
                     Post post, Task closed, std::string html);
        PrismaView CreateView(const char* path, Ready ready);
        void RegisterJSListener(PrismaView view, const char* name, Listener fn);
        void Invoke(PrismaView view, const char* script);
        void Show(PrismaView view);
        void Hide(PrismaView view);
        bool Focus(PrismaView view, bool = false, bool = false);
        void Unfocus(PrismaView view);
        bool IsHidden(PrismaView) const { return hidden_; }
        bool HasFocus(PrismaView view) const;
        bool HasAnyActiveFocus() const;
        bool Exists() const { return view_ != 0 && alive_; }
        const char* Name() const { return usingPrisma_ ? "Prisma UI" : "Magelight UI"; }
        void Reset();

    private:
        struct Slot { PanelHost* host = nullptr; Listener fn = nullptr; };
        static PanelHost* instance_;
        template <std::size_t I> static void PrismaMessage(const char* text);
        static void MagelightMessage(MAGELIGHT_API::ViewId view, const char* text, void* user);
        static void Event(const MAGELIGHT_API::EventData* event, void* user);
        static void PrismaReady(PrismaView view);
        bool MagelightUsable() const;
        bool CreateMagelightView();
        void Receive(std::size_t slot, const char* text, bool magelight);
        void DomReady(PrismaView view);
        void Lost(const char* why);
        void RequestFocus();
        PRISMA_UI_API::IVPrismaUI1* prisma_ = nullptr;
        const MAGELIGHT_API::MagelightApi4* ml_ = nullptr;
        MAGELIGHT_API::ModId mod_ = 0;
        PrismaView view_ = 0;
        Post post_;
        Task closed_;
        Ready ready_ = nullptr;
        std::string html_;
        std::array<Slot, 16> slots_{};
        std::size_t count_ = 0;
        std::map<std::string, std::string> state_;
        std::atomic_uint64_t generation_{0};
        bool usingPrisma_ = false;
        bool dom_ = false;
        bool hidden_ = true;
        bool wantFocus_ = false;
        bool requested_ = false;
        bool releasing_ = false;
        bool alive_ = true;
    };
}
