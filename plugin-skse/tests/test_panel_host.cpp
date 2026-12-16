// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

#include "UI/PanelHost.h"
#include <deque>
#include <algorithm>
#include <iostream>
#include <stdexcept>
#include <vector>

using HonestWork::UI::PanelHost;
namespace ML = MAGELIGHT_API;
namespace {
int checks = 0;
void check(bool ok) { ++checks; if (!ok) throw std::runtime_error("panel host check " + std::to_string(checks)); }
struct FakePrisma : PRISMA_UI_API::IVPrismaUI1 {
    bool works = true, shown = false, focused = false;
    int creates = 0;
    PRISMA_UI_API::OnDomReadyCallback ready = nullptr;
    std::map<std::string, PRISMA_UI_API::JSListenerCallback> listeners;
    std::vector<std::string> scripts;
    PrismaView CreateView(const char*, PRISMA_UI_API::OnDomReadyCallback cb) noexcept override { ++creates; ready = cb; return works ? 11 : 0; }
    void Invoke(PrismaView, const char* s, PRISMA_UI_API::JSCallback = nullptr) noexcept override { scripts.emplace_back(s); }
    void InteropCall(PrismaView, const char*, const char*) noexcept override {}
    void RegisterJSListener(PrismaView, const char* name, PRISMA_UI_API::JSListenerCallback cb) noexcept override { listeners[name] = cb; }
    bool HasFocus(PrismaView) noexcept override { return focused; }
    bool Focus(PrismaView, bool, bool) noexcept override { return focused = true; }
    void Unfocus(PrismaView) noexcept override { focused = false; }
    void Show(PrismaView) noexcept override { shown = true; }
    void Hide(PrismaView) noexcept override { shown = false; }
    bool IsHidden(PrismaView) noexcept override { return !shown; }
    int GetScrollingPixelSize(PrismaView) noexcept override { return 0; }
    void SetScrollingPixelSize(PrismaView, int) noexcept override {}
    bool IsValid(PrismaView v) noexcept override { return v == 11 && works; }
    void Destroy(PrismaView) noexcept override {}
    void SetOrder(PrismaView, int) noexcept override {}
    int GetOrder(PrismaView) noexcept override { return 0; }
    void CreateInspectorView(PrismaView) noexcept override {}
    void SetInspectorVisibility(PrismaView, bool) noexcept override {}
    bool IsInspectorVisible(PrismaView) noexcept override { return false; }
    void SetInspectorBounds(PrismaView, float, float, unsigned int, unsigned int) noexcept override {}
    bool HasAnyActiveFocus() noexcept override { return focused; }
};
struct FakeML {
    ML::MagelightApi4 api{};
    ML::ModDesc mod{};
    std::map<std::string, std::pair<ML::JsListenerFn4, void*>> listeners;
    std::vector<std::string> scripts;
    std::deque<PanelHost::Task> tasks;
    int registrations = 0, creates = 0, releases = 0, cancels = 0, requests = 0;
    bool works = true, shown = false, escape = false, focusWorks = true;
    ML::ModId owner = 0;
    static FakeML* current;
    FakeML() {
        current = this;
        api.apiVersion = 4; api.hostVersion = "1.9.0"; api.hostVersionNumber = ML::PackVersion(1, 9, 0);
        api.QueryCapability = [](const char*) { return 1; };
        api.RegisterMod = [](const ML::ModDesc* d, ML::ModId* id) { current->mod = *d; ++current->registrations; *id = 9; return ML::Result::Ok; };
        api.UnregisterMod = [](ML::ModId) {};
        api.CreateViewEx = [](ML::ModId, const ML::ViewDesc* d, ML::ViewId* id) {
            check(d->fullscreen && !d->startVisible && !d->clickThrough);
            check(std::string(d->htmlPath).ends_with("Data/Magelight/HonestWork/views/index.html"));
            ++current->creates; *id = current->works ? 22 : 0; return current->works ? ML::Result::Ok : ML::Result::Internal;
        };
        api.RegisterJSListenerEx = [](ML::ViewId, const char* name, ML::JsListenerFn4 fn, void* u) { current->listeners[name] = {fn, u}; return ML::Result::Ok; };
        api.PostGameTask = [](ML::GameTaskFn fn, void* u) { current->tasks.push_back([fn, u]() { fn(u); }); return ML::Result::Ok; };
        api.SetEscapeCapture = [](ML::ViewId, bool c) { current->escape = c; return ML::Result::Ok; };
        api.ShowView = [](ML::ViewId, bool s) { current->shown = s; };
        api.InvokeJS = [](ML::ViewId, const char* s) { current->scripts.emplace_back(s); };
        api.RequestUIMode = [](ML::ViewId, std::uint32_t flags) {
            check((flags & ML::kUIModeFlagPause) == 0); ++current->requests;
            return current->focusWorks ? ML::Result::Ok : ML::Result::Busy;
        };
        api.GetUIModeOwner = []() { return current->owner; };
        api.IsUIModeActive = []() { return current->owner != 0; };
        api.CancelUIModeRequest = [](ML::ModId) { ++current->cancels; return ML::Result::Ok; };
        api.ReleaseUIMode = [](ML::ModId) { ++current->releases; return ML::Result::Ok; };
    }
    void event(ML::Event type) { ML::EventData e{type, 22, 0, 0, "synthetic"}; mod.onEvent(&e, mod.user); }
    void drain() { while (!tasks.empty()) { auto task = std::move(tasks.front()); tasks.pop_front(); task(); } }
    void send(const char* name, const char* text) { auto [fn, user] = listeners.at(name); fn(22, text, user); }
};
FakeML* FakeML::current = nullptr;
PanelHost* active = nullptr;
PrismaView activeView = 0;
std::string command;
void ready(PrismaView v) { active->Invoke(v, "window.hwInit({})"); active->Invoke(v, "window.hwTheme('frost')"); }
void hire(const char* argument) { command = argument; active->Invoke(activeView, "window.hwOutcome({action:'hire',code:'OK'})"); }

void matrix(bool prisma, bool magelight, bool prismaWorks, bool magelightWorks = true) {
    FakePrisma p; p.works = prismaWorks;
    FakeML m; m.works = magelightWorks;
    PanelHost h; active = &h;
    int closed = 0;
    std::deque<PanelHost::Task> tasks;
    h.Connect(prisma ? &p : nullptr, magelight ? &m.api : nullptr,
              [&](PanelHost::Task t) { tasks.push_back(std::move(t)); }, [&]() { ++closed; },
              "C:/Game/Data/Magelight/HonestWork/views/index.html");
    const auto view = h.CreateView("HonestWork-Panel/index.html", ready);
    activeView = view;
    // Magelight is tried first when both hosts are installed; Prisma takes the
    // panel only when Magelight is absent or refuses the view.
    const bool useM = magelight && magelightWorks;
    const bool useP = !useM && prisma && prismaWorks;
    check(view == (useP ? 11 : useM ? 22 : 0));
    check(m.registrations == (magelight ? 1 : 0));
    if (!view) { check(!h.Exists()); return; }
    check(h.IsHidden(view));
    h.RegisterJSListener(view, "hwHireCandidate", hire);
    // Either initial entry (hotkey or recruiter) may precede DOM ready.
    h.Invoke(view, "window.hwRecruit({canHire:true})");
    h.Show(view); h.Focus(view);
    check(useP ? !p.focused : m.requests == 0);
    if (useP) { p.ready(view); while (!tasks.empty()) { auto t = tasks.front(); tasks.pop_front(); t(); } }
    else m.event(ML::Event::ViewDomReady);
    check(useP ? p.focused : m.requests == 1 && m.escape);
    if (useP) p.listeners.at("hwHireCandidate")("{\"spot\":7}");
    else { m.owner = 9; m.event(ML::Event::UIModeEntered); m.send("hwHireCandidate", "{\"spot\":7}"); }
    command.clear();
    check(command.empty()); // callback only queued work
    if (useP) { while (!tasks.empty()) { auto t = tasks.front(); tasks.pop_front(); t(); } }
    else m.drain();
    check(command == "{\"spot\":7}");
    check(h.HasFocus(view));
    if (!useP) check(m.scripts.back().find("hwOutcome") != std::string::npos);
    // A command queued before close cannot hire after reopening.
    if (useP) p.listeners.at("hwHireCandidate")("stale"); else m.send("hwHireCandidate", "stale");
    h.Hide(view); h.Unfocus(view);
    check(h.IsHidden(view));
    if (!useP) check(m.releases == 1); // Hide + Unfocus are idempotent
    h.Show(view); h.Focus(view);
    if (useP) { while (!tasks.empty()) { auto t = tasks.front(); tasks.pop_front(); t(); } } else m.drain();
    check(command != "stale");
    if (!useP) {
        m.owner = 9; m.event(ML::Event::UIModeEntered);
        m.scripts.clear(); m.event(ML::Event::ViewReloaded);
        check(m.scripts.size() >= 3); // init, theme, live recruit
        check(std::none_of(m.scripts.begin(), m.scripts.end(), [](const auto& s) { return s.find("hwOutcome") != std::string::npos; }));
        m.event(ML::Event::UIModeEntered);
        m.owner = 0; m.event(ML::Event::UIModeExited);
        check(h.IsHidden(view) && closed == 1);
        h.Show(view); m.focusWorks = false; h.Focus(view);
        check(h.IsHidden(view) && closed == 2);
    }
    h.Reset(); check(h.IsHidden(view));
}
}
int RunPanelHostTests() {
    try {
        matrix(true, false, true); matrix(false, true, false);
        matrix(true, true, true); matrix(false, false, false);
        matrix(true, true, false); matrix(true, false, false);
        matrix(true, true, true, false); matrix(false, true, false, false);
        std::cout << "PanelHost: " << checks << " checks; 8 synthetic host configurations\n";
        return 0;
    } catch (const std::exception& e) { std::cerr << e.what() << '\n'; return 1; }
}
