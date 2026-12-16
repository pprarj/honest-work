// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

#include "PanelHost.h"
#include <memory>
#include <utility>
#include <spdlog/spdlog.h>

namespace HonestWork::UI
{
    namespace ML = MAGELIGHT_API;
    PanelHost* PanelHost::instance_ = nullptr;

    void PanelHost::Connect(PRISMA_UI_API::IVPrismaUI1* prisma, const ML::MagelightApi4* ml,
                            Post post, Task closed, std::string html)
    {
        instance_ = this;
        prisma_ = prisma;
        ml_ = ml;
        post_ = std::move(post);
        closed_ = std::move(closed);
        html_ = std::move(html);
    }

    // F40 etapa 18 (D472): Magelight UI first when it is installed and usable;
    // Prisma UI when Magelight is absent, too old, or refuses the view.
    PrismaView PanelHost::CreateView(const char* path, Ready ready)
    {
        ready_ = ready;
        const bool magelight = MagelightUsable();
        spdlog::info("PanelHost: hosts found - Magelight UI {}, Prisma UI {}; Magelight is preferred",
                     magelight ? "usable" : (ml_ ? "present, not usable" : "absent"), prisma_ ? "present" : "absent");
        if (magelight) {
            usingPrisma_ = false;
            if (CreateMagelightView()) {
                spdlog::info("PanelHost: selected Magelight UI (host {}, API {}), view {}", ml_->hostVersion, ml_->apiVersion, view_);
                return view_;
            }
            spdlog::warn("PanelHost: Magelight UI refused the view; trying Prisma UI");
        }
        if (prisma_) {
            usingPrisma_ = true;
            view_ = prisma_->CreateView(path, &PrismaReady);
            if (view_ && prisma_->IsValid(view_)) {
                prisma_->Hide(view_);
                spdlog::info("PanelHost: selected Prisma UI, view {}", view_);
                return view_;
            }
            if (view_) prisma_->Destroy(view_);
            view_ = 0;
            usingPrisma_ = false;
            spdlog::warn("PanelHost: Prisma creation failed");
        }
        spdlog::warn("PanelHost: no supported panel host; simulation and ledger remain available");
        return 0;
    }

    bool PanelHost::MagelightUsable() const
    {
        // Do not read appended fields until their published host-version gate.
        return ml_ && ml_->apiVersion == ML::kApiVersion4 && ml_->hostVersionNumber >= ML::PackVersion(1, 5, 0) &&
               ml_->PostGameTask && ml_->CancelUIModeRequest && ml_->SetEscapeCapture &&
               ml_->QueryCapability("uiModeCancel");
    }

    bool PanelHost::CreateMagelightView()
    {
        ML::ModDesc mod{};
        mod.size = sizeof(mod);
        mod.modId = "HonestWork";
        mod.displayName = "Honest Work";
        mod.minHostVersion = ML::PackVersion(1, 5, 0);
        mod.callbackThread = ML::CallbackThread::GameThread;
        mod.onEvent = &Event;
        mod.user = this;
        if (ml_->RegisterMod(&mod, &mod_) != ML::Result::Ok || !mod_) return false;
        ML::ViewDesc view{};
        view.size = sizeof(view);
        view.name = "panel";
        view.htmlPath = html_.c_str();
        view.fullscreen = true;
        view.layer = ML::Layer::Panel;
        if (ml_->CreateViewEx(mod_, &view, &view_) != ML::Result::Ok || !view_) {
            ml_->UnregisterMod(mod_);
            mod_ = 0;
            view_ = 0;
            return false;
        }
        return true;
    }

    void PanelHost::PrismaReady(PrismaView view)
    {
        auto* host = instance_;
        host->post_([host, view]() { if (host->usingPrisma_) host->DomReady(view); });
    }

    void PanelHost::DomReady(PrismaView view)
    {
        if (view != view_ || !alive_) return;
        dom_ = true;
        if (!usingPrisma_) ml_->SetEscapeCapture(view_, true);
        // The callback supplies init/theme; saved live payloads override initial data.
        const auto saved = state_;
        if (ready_) ready_(view_);
        for (const auto& [key, script] : saved) {
            if (usingPrisma_) prisma_->Invoke(view_, script.c_str());
            else ml_->InvokeJS(view_, script.c_str());
        }
        if (!hidden_ && wantFocus_) RequestFocus();
    }

    template <std::size_t I> void PanelHost::PrismaMessage(const char* text)
    {
        instance_->Receive(I, text, false);
    }

    void PanelHost::MagelightMessage(ML::ViewId, const char* text, void* user)
    {
        const auto* slot = static_cast<Slot*>(user);
        slot->host->Receive(static_cast<std::size_t>(slot - slot->host->slots_.data()), text, true);
    }

    void PanelHost::Receive(std::size_t index, const char* text, bool magelight)
    {
        // Copy before the render-thread callback returns. Game tasks discard
        // commands from a closed/reloaded view, even if that view has reopened.
        const auto generation = generation_.load();
        Task task = [this, index, generation, argument = std::string(text ? text : "")]() {
            if (index < count_ && Exists() && dom_ && !hidden_ && generation == generation_.load())
                slots_[index].fn(argument.c_str());
        };
        if (magelight) {
            auto* pending = new Task(std::move(task));
            const auto result = ml_->PostGameTask([](void* user) {
                std::unique_ptr<Task> owned(static_cast<Task*>(user));
                (*owned)();
            }, pending);
            if (result != ML::Result::Ok) { delete pending; spdlog::warn("PanelHost: command dispatch refused"); }
        } else {
            post_(std::move(task));
        }
    }

    void PanelHost::RegisterJSListener(PrismaView view, const char* name, Listener fn)
    {
        if (!Exists() || count_ >= slots_.size()) return;
        const auto index = count_++;
        slots_[index] = {this, fn};
        if (usingPrisma_) {
            static constexpr auto callbacks = []<std::size_t... I>(std::index_sequence<I...>) {
                return std::array<Listener, sizeof...(I)>{&PrismaMessage<I>...};
            }(std::make_index_sequence<16>{});
            prisma_->RegisterJSListener(view, name, callbacks[index]);
        } else if (ml_->RegisterJSListenerEx(view, name, &MagelightMessage, &slots_[index]) != ML::Result::Ok) {
            Lost("listener registration failed");
        }
    }

    void PanelHost::Invoke(PrismaView view, const char* script)
    {
        if (!Exists() || view != view_) return;
        const std::string code(script);
        const auto key = code.substr(0, code.find('('));
        if (code.starts_with("window.hw") && !code.starts_with("window.hwOutcome(")) state_[key] = code;
        if (!dom_) return;
        if (usingPrisma_) prisma_->Invoke(view, script);
        else ml_->InvokeJS(view, script);
    }

    void PanelHost::Show(PrismaView view)
    {
        if (!Exists()) return;
        hidden_ = false;
        if (usingPrisma_) prisma_->Show(view);
        else ml_->ShowView(view, true);
    }

    void PanelHost::RequestFocus()
    {
        if (!Exists() || hidden_ || !dom_ || !wantFocus_) return;
        if (usingPrisma_) {
            if (!prisma_->Focus(view_, false, false)) Lost("Prisma focus refused");
        } else {
            requested_ = ml_->RequestUIMode(view_, ML::kUIModeFlagReclaim) == ML::Result::Ok;
            if (requested_) releasing_ = false;
            if (!requested_) Lost("Magelight focus refused");
        }
    }

    bool PanelHost::Focus(PrismaView, bool, bool)
    {
        wantFocus_ = true;
        RequestFocus();
        return !hidden_;
    }

    void PanelHost::Unfocus(PrismaView view)
    {
        wantFocus_ = false;
        if (usingPrisma_) prisma_->Unfocus(view);
        else if (mod_ && !releasing_) {
            if (requested_) ml_->CancelUIModeRequest(mod_);
            requested_ = false;
            if (ml_->GetUIModeOwner() == mod_) {
                releasing_ = true;
                ml_->ReleaseUIMode(mod_);
            }
        }
    }

    void PanelHost::Hide(PrismaView view)
    {
        if (!Exists()) return;
        hidden_ = true;
        ++generation_;
        Unfocus(view);
        if (usingPrisma_) prisma_->Hide(view);
        else ml_->ShowView(view, false);
    }

    bool PanelHost::HasFocus(PrismaView view) const
    {
        return Exists() && !hidden_ && (usingPrisma_ ? prisma_->HasFocus(view) : ml_->GetUIModeOwner() == mod_);
    }

    bool PanelHost::HasAnyActiveFocus() const
    {
        return (prisma_ && prisma_->HasAnyActiveFocus()) || (mod_ && ml_->IsUIModeActive());
    }

    void PanelHost::Lost(const char* why)
    {
        const bool wasOpen = !hidden_;
        Hide(view_);
        spdlog::warn("PanelHost: closed ({})", why);
        if (wasOpen && closed_) closed_();
    }

    void PanelHost::Event(const ML::EventData* event, void* user)
    {
        auto& host = *static_cast<PanelHost*>(user);
        if (!event || host.usingPrisma_) return;
        if (event->type == ML::Event::RenderDead || event->type == ML::Event::HostShutdown) {
            host.Lost("host unavailable");
            host.alive_ = false;
            return;
        }
        if (event->view != host.view_) return;
        switch (event->type) {
        case ML::Event::ViewDomReady: host.DomReady(event->view); break;
        case ML::Event::ViewReloaded: ++host.generation_; host.DomReady(event->view); break;
        case ML::Event::UIModeEntered:
            host.requested_ = false;
            if (host.hidden_ || !host.wantFocus_) host.Unfocus(host.view_);
            break;
        case ML::Event::UIModeExited:
            host.releasing_ = false;
            // A previous release can arrive after an immediate reopen. The
            // owner and pending request decide whether this is still our exit.
            if (!host.requested_ && host.ml_->GetUIModeOwner() != host.mod_) host.Lost("host UI-mode exit");
            break;
        case ML::Event::UIModeRefused: host.Lost("UI-mode refused asynchronously"); break;
        case ML::Event::ViewLoadFailed: host.Lost("page load failed"); host.dom_ = false; break;
        case ML::Event::ViewDestroyed: host.Lost("view destroyed"); host.alive_ = false; break;
        default: break;
        }
    }

    void PanelHost::Reset()
    {
        Lost("save boundary");
        state_.clear();
        ++generation_;
    }
}
