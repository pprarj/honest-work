// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import { useCallback, useEffect, useRef, useState } from "react";

import {
  HW_HISTORY_EVENT,
  HW_FOLLOWERS_EVENT,
  HW_INIT_EVENT,
  HW_OUTCOME_EVENT,
  HW_RECRUIT_EVENT,
  HW_PANEL_HIDDEN_EVENT,
  HW_SOURCES_EVENT,
  HW_MINING_QUOTES_EVENT,
  type HwMiningQuotesPayload,
  HW_WORKERS_EVENT,
  HostBridge,
  type HwFollowersPayload,
  type HwHistoryPayload,
  type HwInitPayload,
  type HwOutcome,
  type HwRecruitPayload,
  type HwSourcesPayload,
  type HwWorkerRow,
  type HwWorkersPayload,
  replayHostEvent,
  panelHotkey,
} from "./prisma-bridge";
import { Sidebar } from "./views/Sidebar";
import { Overview } from "./views/Overview";
import { WorkerView } from "./views/WorkerView";
import { ContractsView } from "./views/ContractsView";
import { RecruitView } from "./views/RecruitView";
import { HoldBar } from "./views/HoldBar";
import { headerHold, holdOf, holdMemoryKey, initialTabFor, isPanelHotkey, keepSelection, parseGear, parseHouse, pickForHold, recruitEmployed, recruitHold, recruitSignOn, sameHold, stepHold, stepWorkerInHold, wordOutcome, workersInHold, type GearInfo, type HouseInfo } from "./model";

// Fase 17 (D167): full-screen panel - workers in a fixed left column, tabs on
// top. The page draws and captures clicks; every rule stays in Papyrus.
export type Tab = "overview" | "worker" | "contracts" | "recruit";

const TAB_LABELS: Record<Tab, string> = {
  overview: "Overview",
  worker: "Worker",
  contracts: "Contracts",
  recruit: "Recruit",
};

// Fase 17 B (D171): the line under the tabs that says what happened to the
// last order - sent, then Papyrus's answer (hwOutcome), or a note when no
// answer reaches the page (an older DLL, or an order Papyrus does not answer).
export interface Answer {
  id: number;
  kind: "pending" | "ok" | "refused" | "info";
  text: string;
  // The line a recruit list with nobody in it carries (D235).
  emptyList?: boolean;
  scope?: OrderScope;
}

type OrderScope = { action: "issue"; worker: HwWorkerRow } |
  { action: "hire"; spot: number; name: string; hold: string };
type HireReceipt = Extract<OrderScope, { action: "hire" }> & { id: number; hired: boolean };

// Gives the views one way to send an order: the request and the line together.
export type SendOrder = (text: string, request: () => void, scope?: OrderScope) => void;

const ANSWER_WAIT_MS = 12000;

function useHostEvent<T>(name: string, onDetail: (detail: T) => void): void {
  useEffect(() => {
    const handler = (e: Event) => onDetail((e as CustomEvent<T>).detail);
    window.addEventListener(name, handler);
    // C1: what the host sent before this listener existed (the bridge keeps the
    // last payload of every state event); the live events go on as before.
    const early = replayHostEvent<T>(name);
    if (early.found) onDetail(early.detail as T);
    return () => window.removeEventListener(name, handler);
    // onDetail is a state setter wrapper defined inline; the listener is
    // installed once, like the panel's other channels.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [name]);
}

export default function App() {
  const [config, setConfig] = useState<HwInitPayload | null>(null);
  const [tab, setTab] = useState<Tab>("overview");
  const [selected, setSelected] = useState<number | null>(null);
  const [contractsVisit, setContractsVisit] = useState(0);
  const [recruit, setRecruit] = useState<HwRecruitPayload | null>(null);
  const [hires, setHires] = useState<Record<number, HireReceipt>>({});
  const hiresRef = useRef(hires);
  const [issues, setIssues] = useState<Record<number, { worker: HwWorkerRow; accepted: boolean }>>({});
  // The task open on the contracts page of each worker, while the panel is open: issuing
  // rebuilds that page, and it must come back on the same task (D499).
  const [openTasks, setOpenTasks] = useState<Record<number, { name: string; taskId: string }>>({});
  const [followers, setFollowers] = useState<HwFollowersPayload | null>(null);
  const [workers, setWorkers] = useState<HwWorkerRow[] | null>(null);
  const [sourcesByHold, setSourcesByHold] = useState<Record<string, HwSourcesPayload>>({});
  const [quotesByHold, setQuotesByHold] = useState<Record<string, HwMiningQuotesPayload>>({});
  const [history, setHistory] = useState<HwHistoryPayload | null>(null);
  const [answer, setAnswer] = useState<Answer | null>(null);
  const [gear, setGear] = useState<Record<number, GearInfo>>({});
  const [fee, setFee] = useState<Record<number, { name: string; hold: string; amount: number }>>({});
  const [houses, setHouses] = useState<Record<number, HouseInfo>>({});
  const answerId = useRef(0);
  // The outcome listener is installed once; it reads names from here.
  const workersRef = useRef<HwWorkerRow[] | null>(null);
  // Fase 30: set by the hotkey opening (the host clears the Recruit list with a
  // null), consumed by the next worker list. The recruiter's opening and the
  // worker's own dialogue name their tab themselves and cancel it.
  const openPending = useRef(false);
  // F40 etapa 18 (D470): set by the agent's first list of an opening (recruitSignOn).
  const signOn = useRef(false);
  useEffect(() => {
    const hidden = () => {
      signOn.current = false;
      hiresRef.current = {};
      setHires({});
      setIssues({});
      setOpenTasks({});
      setAnswer(null);
    };
    window.addEventListener(HW_PANEL_HIDDEN_EVENT, hidden);
    return () => window.removeEventListener(HW_PANEL_HIDDEN_EVENT, hidden);
  }, []);
  // F40 etapa 17 (D458): the last worker picked in each hold (key: holdMemoryKey). The
  // chosen hold is always the selected worker's, so both tabs share it.
  const rememberedRef = useRef<Record<string, number>>({});
  const tabRef = useRef<Tab>(tab);
  tabRef.current = tab;
  const pickWorker = useCallback((slot: number | null) => {
    setSelected(slot);
    const row = slot === null ? undefined : workersRef.current?.find((w) => w.slot === slot);
    if (row) rememberedRef.current = { ...rememberedRef.current, [holdMemoryKey(holdOf(row))]: row.slot };
  }, []);
  const pickHold = useCallback((hold: string | null) => {
    if (!hold) return;
    const slot = pickForHold(workersRef.current, hold, rememberedRef.current, tabRef.current);
    if (slot !== null) pickWorker(slot);
  }, [pickWorker]);

  useHostEvent<HwInitPayload>(HW_INIT_EVENT, setConfig);
  // Queue item 11: pushed on every contract state change - arrives repeatedly
  // while the panel stays open, and never switches tabs by itself.
  useHostEvent<HwWorkersPayload | null>(HW_WORKERS_EVENT, (d) => {
    const rows = d ? d.workers : null;
    workersRef.current = rows;
    setWorkers(rows);
    setIssues(current => Object.fromEntries(Object.entries(current).filter(([slot, order]) =>
      !order.accepted || !rows?.some(row => row.slot === Number(slot) && !row.canIssue &&
        row.name === order.worker.name && sameHold(row.hold, order.worker.hold)))));
    // Fase 30: the first list after a hotkey opening picks the tab by what the
    // player has going on (initialTabFor); a list that arrives later never moves it.
    if (openPending.current) {
      openPending.current = false;
      const start = initialTabFor(rows);
      setTab(start.tab);
      if (start.slot !== null) pickWorker(start.slot);
      // The answer of the last visit belongs to the last visit.
      setAnswer(null);
    }
  });
  // Fase 34 etapa 2 (D299): the "Your followers" section. Its message is the answer to a
  // follower hire; it is shown on the answer line like a recruit message.
  useHostEvent<HwFollowersPayload | null>(HW_FOLLOWERS_EVENT, (d) => {
    setFollowers(d);
    if (d && d.message) {
      const id = ++answerId.current;
      setAnswer(current => current?.scope && current.kind === "pending" ? current : { id, kind: "info", text: d.message });
    }
  });
  useHostEvent<HwSourcesPayload | null>(HW_SOURCES_EVENT, d => {
    setSourcesByHold(previous => d ? { ...previous, [d.hold.toLowerCase()]: d } : {});
  });
  useHostEvent<HwMiningQuotesPayload | null>(HW_MINING_QUOTES_EVENT, d => {
    setQuotesByHold(previous => d ? { ...previous, [d.hold.toLowerCase()]: d } : {});
  });
  useHostEvent<HwHistoryPayload | null>(HW_HISTORY_EVENT, setHistory);
  useHostEvent<HwOutcome>(HW_OUTCOME_EVENT, (o) => {
    if (!o) return;
    if (["firewoodquote", "paleroutequote"].includes((o.action || "").toLowerCase())) return;
    // Fase 26 (D228): the worker's own dialogue ("I have a new job for you")
    // opens the panel on THAT worker and on the Contracts tab. It is a word to
    // the page, not an answer to an order: nothing is worded or shown.
    if ((o.action || "").toLowerCase() === "focus") {
      setContractsVisit((visit) => visit + 1);
      openPending.current = false;
      pickWorker(o.slot);
      setTab(((o.code || "").toUpperCase() === "CONTRACTS" ? "contracts" : "worker") as Tab);
      return;
    }
    // Fase 30: what a hunter carries, per slot; also a word to the page.
    if ((o.action || "").toLowerCase() === "gear") {
      setGear((cur) => ({ ...cur, [o.slot]: parseGear(o.arg || "") }));
      return;
    }
    // Fase 33 etapa 2 (D267): the cook's house and the houses to choose from; slot -1 is
    // the house a new cook moves into.
    if ((o.action || "").toLowerCase() === "house") {
      setHouses((cur) => ({ ...cur, [o.slot]: parseHouse(o.code || "", o.arg || "", o.number) }));
      return;
    }
    // Fase 31 (D248): what dismissing the worker in a slot costs, in the number.
    const action = o.action.toLowerCase();
    const code = o.code.toUpperCase();
    const row = workersRef.current?.find(w => w.slot === o.slot);
    if (row && ((action === "fee" && (!o.arg || o.arg === row.name)) ||
        (action === "dismiss" && (code === "GOLD" || code === "PENSION_GOLD")))) {
      setFee(cur => ({ ...cur, [o.slot]: { name: row.name, hold: row.hold, amount: o.number } }));
    }
    if (action === "fee") {
      return;
    }
    if (action === "hire") {
      const hire = hiresRef.current[o.slot];
      if (!hire || hire.hired) return;
      const worded = wordOutcome(o, hire.name);
      const next = { ...hiresRef.current };
      if (worded.ok) next[o.slot] = { ...hire, hired: true };
      else delete next[o.slot];
      hiresRef.current = next;
      setHires(next);
      setAnswer(current => current?.id === hire.id
        ? { ...current, kind: worded.ok ? "ok" : "refused", text: worded.text } : current);
      return;
    }
    const name = row?.name ?? "";
    const worded = wordOutcome(o, name);
    if (action === "issue") {
      setIssues(current => {
        const order = current[o.slot];
        if (!order) return current;
        const sameWorker = row && row.name === order.worker.name && sameHold(row.hold, order.worker.hold);
        if (worded.ok && (!sameWorker || row.canIssue)) {
          return { ...current, [o.slot]: { ...order, accepted: true } };
        }
        const next = { ...current };
        delete next[o.slot];
        return next;
      });
      setAnswer(current => {
        if (current?.scope?.action !== "issue" || current.scope.worker.slot !== o.slot) return current;
        const result = wordOutcome(o, current.scope.worker.name);
        return { ...current, kind: result.ok ? "ok" : "refused", text: result.text };
      });
      return;
    }
    answerId.current += 1;
    setAnswer({ id: answerId.current, kind: worded.ok ? "ok" : "refused", text: worded.text });
  });
  // D184/D187: the Recruit tab shows whenever a list is in; null hides it.
  // Only the recruiter's list (canHire) jumps to the tab - a hotkey opening
  // stays where the player is.
  useHostEvent<HwRecruitPayload | null>(HW_RECRUIT_EVENT, (d) => {
    if (d === null) {
      openPending.current = true;
      setContractsVisit((visit) => visit + 1);
    }
    else if (d.canHire) openPending.current = false;
    setRecruit(current => {
      // A list taken before a successful hire can arrive after its receipt.
      // Do not bring the same candidate or its old count back into the hold.
      const stale = d && current && sameHold(d.hold, current.hold) && d.candidates.some(candidate => {
        const hire = hiresRef.current[candidate.spot];
        return hire?.hired && hire.name === candidate.name && sameHold(hire.hold, d.hold);
      });
      return stale ? current : d;
    });
    // A hire may publish more than one list. Only its receipt settles the order.
    if (d && d.message) {
      answerId.current += 1;
      // A message under an EMPTY list is the "nobody found yet" line (D235): it
      // is flagged so a later list with candidates can take it away.
      const id = answerId.current;
      setAnswer(current => current?.scope ? current
        : { id, kind: "info", text: d.message, emptyList: d.candidates.length === 0 });
    } else if (d && d.candidates.length > 0) {
      // D235: a list that arrives with candidates and no message retires the
      // empty-list line; it leaves alone the answer to an order the player
      // just gave (Hire, refusal), which is not flagged.
      setAnswer((cur) => (cur && cur.emptyList ? null : cur));
    }
    // F40 etapa 17 (D458): the agent's opening shows the agent's hold when the player
    // has a worker there; otherwise the hold stays as it was.
    // F40 etapa 18 (D470): only the agent's opening moves the tab and the hold; the lists that
    // follow it (two per hire) leave both where the player put them.
    const step = recruitSignOn(signOn.current, d);
    signOn.current = step.signedOn;
    if (d && step.open && recruitHold(d) && workersInHold(workersRef.current, recruitHold(d)).length > 0) pickHold(recruitHold(d));
    setTab((current) => (d ? (step.open ? "recruit" : current) : current === "recruit" ? "overview" : current));
  });

  // The selection follows the list: the first worker when nothing is picked,
  // and the next one when the picked worker leaves (dismissed, died).
  useEffect(() => {
    if (!workers || workers.length === 0) {
      setSelected(null);
      return;
    }
    setSelected((cur) => {
      const lastHold = cur === null ? null : (Object.entries(rememberedRef.current).find(([, slot]) => slot === cur)?.[0] ?? null);
      const next = keepSelection(workers, cur, lastHold);
      const row = workers.find((w) => w.slot === next);
      if (row) rememberedRef.current = { ...rememberedRef.current, [holdMemoryKey(holdOf(row))]: row.slot };
      return next;
    });
  }, [workers]);

  const sendOrder = useCallback<SendOrder>((text, request, scope) => {
    answerId.current += 1;
    const id = answerId.current;
    setAnswer({ id, kind: "pending", text, scope });
    if (scope?.action === "issue") setIssues(current => ({ ...current, [scope.worker.slot]: { worker: scope.worker, accepted: false } }));
    if (scope?.action === "hire") {
      const next = { ...hiresRef.current, [scope.spot]: { ...scope, id, hired: false } };
      hiresRef.current = next;
      setHires(next);
    }
    request();
    window.setTimeout(() => {
      setAnswer((cur) =>
        cur && cur.id === id && cur.kind === "pending"
          ? { ...cur, kind: "info", text: `${text} No answer reached the panel - see the game's corner message.` }
          : cur,
      );
      if (scope?.action === "hire" && hiresRef.current[scope.spot]?.id === id && !hiresRef.current[scope.spot].hired) {
        // Restore the card on timeout, while a matching late receipt can still
        // update the answer as long as no newer order has taken its place.
        setHires(current => {
          if (current[scope.spot]?.id !== id) return current;
          const next = { ...current };
          delete next[scope.spot];
          return next;
        });
      }
    }, ANSWER_WAIT_MS);
  }, []);

  const tabs: Tab[] = recruit ? ["overview", "worker", "contracts", "recruit"] : ["overview", "worker", "contracts"];

  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      // Lancamento 2: with Prisma UI the native sink closes on Esc (the page
      // never saw the key, test 2026-09-14). Magelight with escape capture
      // hands Escape to the page instead, and so does a browser: the page names
      // the key so the DLL logs "panel closed (Esc)" on either host.
      if (e.key === "Escape") {
        HostBridge.closePanel("Esc");
        return;
      }
      if ((e.target as HTMLElement | null)?.closest("input, select, textarea, [contenteditable='true']")) return;
      // F40 etapa 19 (D475): Magelight UI keeps the panel key from the DLL's input sink while
      // the page has focus; the page closes on it there (never on Prisma UI, where the sink does).
      if (isPanelHotkey(e, panelHotkey())) {
        e.preventDefault();
        HostBridge.closePanel("hotkey");
        return;
      }
      if (e.altKey || e.ctrlKey || e.metaKey) return;
      const n = Number(e.key);
      if (n >= 1 && n <= tabs.length) {
        setTab(tabs[n - 1]);
        return;
      }
      // F40 etapa 17 (D458): up/down walk the workers of the chosen hold; left/right
      // change the hold.
      if ((e.key === "ArrowDown" || e.key === "ArrowUp") && workers && workers.length > 0) {
        e.preventDefault();
        const next = stepWorkerInHold(workers, selected, e.key === "ArrowDown" ? 1 : -1);
        if (next !== null) pickWorker(next);
        return;
      }
      if ((e.key === "ArrowLeft" || e.key === "ArrowRight") && workers && workers.length > 0) {
        e.preventDefault();
        const current = workers.find((w) => w.slot === selected);
        pickHold(stepHold(workers, current ? holdOf(current) : null, e.key === "ArrowRight" ? 1 : -1));
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [tabs, workers, selected, pickWorker, pickHold]);

  const worker = workers?.find((w) => w.slot === selected);
  const chosenHold = worker ? holdOf(worker) : null;
  const feeQuote = worker ? fee[worker.slot] : undefined;
  const recruitCount = recruit ? recruitEmployed(workers, recruit) : 0;
  const hasHireReceipt = recruit && Object.values(hires).some(hire => hire.hired && sameHold(hire.hold, recruit.hold));
  const employed = hasHireReceipt && recruit?.canHire ? Math.max(recruitCount, recruit.hired) : recruitCount;
  const recruitCards = recruit && { ...recruit, candidates: recruit.candidates.filter(candidate => {
    const hire = hires[candidate.spot];
    return !hire || hire.name !== candidate.name || !sameHold(hire.hold, recruit.hold);
  }) };
  const belongsHere = answer?.scope?.action === "hire"
    ? tab === "recruit" && sameHold(recruit?.hold, answer.scope.hold)
    : answer?.scope?.action === "issue"
      ? (tab === "worker" || tab === "contracts") && worker?.slot === answer.scope.worker.slot &&
        worker.name === answer.scope.worker.name && sameHold(worker.hold, answer.scope.worker.hold)
      : true;

  // Fase 30 (V061): a line about an order belongs to the worker it was given to and
  // to the state it was given in. Picking another worker, or the worker's state
  // changing after the line has had a moment to be read, takes it away; an order
  // still waiting for its answer stays.
  const answerAt = useRef(0);
  useEffect(() => {
    answerAt.current = Date.now();
  }, [answer?.id, answer?.kind]);
  useEffect(() => {
    setAnswer((cur) => (cur && !cur.scope && cur.kind !== "pending" ? null : cur));
  }, [selected]);
  const workerState = worker?.state;
  useEffect(() => {
    setAnswer((cur) => (cur && !cur.scope && cur.kind !== "pending" && Date.now() - answerAt.current > 1500 ? null : cur));
  }, [workerState]);

  return (
    <div className="hw-screen">
      <div className="hw-frame">
        <header className="hw-header">
          <div className="hw-brand">
            <span className="hw-brand-title">Honest Work</span>
            <span className="hw-brand-sub">Workers of Skyrim{headerHold(tab, recruit, chosenHold ?? undefined) ? ` - ${headerHold(tab, recruit, chosenHold ?? undefined)} Hold` : ""}</span>
          </div>
          <nav className="hw-tabs" role="tablist">
            {tabs.map((t, i) => (
              <button
                key={t}
                role="tab"
                aria-selected={tab === t}
                className={tab === t ? "hw-tab is-active" : "hw-tab"}
                onClick={() => setTab(t)}
              >
                <span className="hw-tab-key">{i + 1}</span>
                {TAB_LABELS[t]}
              </button>
            ))}
          </nav>
          <button className="hw-close" onClick={() => HostBridge.closePanel()} aria-label="Close">
            <span className="hw-tab-key">Esc</span>
            Close
          </button>
        </header>

        <div className="hw-body">
          <Sidebar
            workers={workers}
            history={history}
            selected={selected}
            recruit={recruit}
            onSelect={(slot) => {
              pickWorker(slot);
              if (tab === "overview" || tab === "recruit") setTab("worker");
            }}
            onRecruit={() => setTab("recruit")}
          />

          <main className="hw-main">
            {/* F40 etapa 17: the title, the hold bar and the answer stay put; only the page below scrolls. */}
            <div className="hw-main-head">
            <div className="hw-page-head">
              <h1>{TAB_LABELS[tab]}</h1>
              {tab === "recruit" && recruit && (
                <p className="hw-recruit-cap">
                  <strong>{employed}{recruit.hold ? ` / ${recruit.cap}` : ""}</strong> workers employed
                </p>
              )}
              {(tab === "worker" || tab === "contracts") && (
                <HoldBar workers={workers} hold={chosenHold} selected={selected} legend={tab === "contracts" ? "Assign to" : "Worker"}
                  onHold={pickHold} onWorker={pickWorker} />
              )}
            </div>
            {answer && belongsHere && (
              <div className={`hw-answer is-${answer.kind}`} role="status" aria-live="polite">
                <span className="hw-answer-mark" aria-hidden="true" />
                <span className="hw-answer-text">{answer.kind === "pending" ? `${answer.text} Waiting for the answer...` : answer.text}</span>
                <button className="hw-answer-close" onClick={() => setAnswer(null)} aria-label="Dismiss the message">
                  x
                </button>
              </div>
            )}
            </div>
            <div className="hw-main-scroll">
            {!config && <p className="hw-muted hw-wait">Waiting for Honest Work data...</p>}
            {config && tab === "overview" && (
              <Overview config={config} workers={workers} history={history} onOpenWorker={(slot) => {
                pickWorker(slot);
                setTab("worker");
              }} />
            )}
            {config && tab === "worker" && (
              <WorkerView
                config={config}
                worker={worker}
                history={history}
                gear={worker ? gear[worker.slot] : undefined}
                dismissFee={worker && feeQuote?.name === worker.name && sameHold(feeQuote.hold, worker.hold)
                  ? feeQuote.amount : undefined}
                house={worker ? houses[worker.slot] : undefined}
                sendOrder={sendOrder}
                onNewContract={() => setTab("contracts")}
              />
            )}
            {config && tab === "contracts" && (
              <ContractsView
                key={`${contractsVisit}:${worker?.slot}:${worker?.profession}:${worker?.tier}:${worker?.canIssue}:${worker ? houses[worker.slot]?.current : ""}`}
                config={config} worker={worker} sources={sourcesByHold[(worker?.hold || "Whiterun").toLowerCase()] ?? null} miningQuotes={quotesByHold[(worker?.hold || "Whiterun").toLowerCase()] ?? null} sendOrder={sendOrder} followers={followers}
                openTask={worker && openTasks[worker.slot]?.name === worker.name ? openTasks[worker.slot].taskId : ""}
                onOpenTask={(taskId) => {
                  if (worker) setOpenTasks((current) => ({ ...current, [worker.slot]: { name: worker.name, taskId } }));
                }}
                issuing={!!worker && issues[worker.slot]?.worker.name === worker.name && sameHold(issues[worker.slot]?.worker.hold, worker.hold)}
              />
            )}
            {config && tab === "recruit" && recruitCards && <RecruitView recruit={recruitCards} followers={followers} house={houses[-1]} employed={employed} sendOrder={sendOrder} />}
            </div>
          </main>
        </div>
      </div>
    </div>
  );
}
