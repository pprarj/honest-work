// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import type { HwHistoryPayload, HwInitPayload, HwWorkerRow } from "../prisma-bridge";
import { capitalize, gold, groupJournal, holdGroups, stateLine, stateTone, tierName, wordJournal } from "../model";
import { activeTask, ContractImage } from "../contract-media";
import { LiveText } from "./LiveText";

interface Props {
  config: HwInitPayload;
  workers: HwWorkerRow[] | null;
  history: HwHistoryPayload | null;
  onOpenWorker: (slot: number) => void;
}

// Fase 17 (D167): three large figures, the statement of the last days, and the
// workers as a table.
export function Overview({ config, workers, history, onOpenWorker }: Props) {
  const days = groupJournal(history);
  const active = workers?.filter(w => !w.canIssue && stateTone(w.state) === "away") ?? [];
  return (
    <div className="hw-view">
      <section className="hw-figures">
        <Figure value={history ? gold(history.goldSpent) : "-"} label="Gold spent on contracts" unit="" />
        <Figure value={history ? gold(history.valueDelivered) : "-"} label="Goods collected (value)" unit="counted when collected, at each task's reference price" accent />
        <Figure
          value={history ? String(history.active) : "-"}
          label="Contracts under way"
          unit={history ? `${history.contractsDone} completed` : ""}
        />
      </section>

      <div className="hw-columns hw-overview-columns">
        {active.length > 0 && <div className="hw-active-contracts">
          {active.map(worker => {
            const assignment = activeTask(worker, workers ?? [], history, config.tasks);
            return <article key={worker.slot} className="hw-card hw-active-contract">
              {assignment && <ContractImage id={assignment.id} />}
              <div>
                <p className="hw-eyebrow">Active contract - {worker.name}</p>
                <h2>{assignment?.label ?? "Contract under way"}</h2>
                <p className="hw-state"><LiveText text={stateLine(worker)} /></p>
                <button className="hw-worker-link" onClick={() => onOpenWorker(worker.slot)}>View worker</button>
              </div>
            </article>;
          })}
        </div>}
        <section className="hw-card">
          <h2 className="hw-card-title">Statement</h2>
          {!history && <p className="hw-muted">Waiting for the statement...</p>}
          {history && days.length === 0 && (
            <p className="hw-muted">Nothing yet. Issue a contract and its cost, the batch and any injury land here.</p>
          )}
          {days.map(([day, entries]) => (
            <div key={day} className="hw-day">
              <h3 className="hw-day-title">{day}</h3>
              <ul className="hw-ledger">
                {entries.map((e, i) => {
                  const w = wordJournal(e, config.tasks);
                  return (
                    <li key={i} className={`hw-ledger-row hw-ledger-${w.tone}`}>
                      <span className="hw-ledger-text">{w.text}</span>
                      <span className="hw-ledger-amount">
                        {w.amount === null ? "" : `${w.amount > 0 ? "+" : "-"}${gold(Math.abs(w.amount))}`}
                      </span>
                    </li>
                  );
                })}
              </ul>
            </div>
          ))}
        </section>
        <section className="hw-card">
          <h2 className="hw-card-title">Workers</h2>
          {workers && workers.length === 0 && <p className="hw-muted">Nobody is hired yet.</p>}
          {/* F40 etapa 17 (D458): one subtitle per hold (name and how many), in the order of the hold bar. */}
          {workers && workers.length > 0 && holdGroups(workers).map(g => (
            <div key={g.hold} className="hw-overview-hold">
              <h3 className="hw-overview-hold-title">{g.hold} <span className="hw-muted">({g.workers.length})</span></h3>
              <ul className="hw-overview-workers">
                {g.workers.map(w => <li key={w.slot}>
                  <button className="hw-worker-link" onClick={() => onOpenWorker(w.slot)}>
                    <span><strong>{w.name}</strong><small>{capitalize(w.profession)} - {tierName(w.tier)}</small></span>
                    <span className={`hw-state hw-tone-${stateTone(w.state)}`}><span className="hw-dot" /><LiveText text={stateLine(w)} /></span>
                  </button>
                </li>)}
              </ul>
            </div>
          ))}
        </section>
      </div>
    </div>
  );
}

function Figure({ value, label, unit, accent }: { value: string; label: string; unit: string; accent?: boolean }) {
  return (
    <div className={accent ? "hw-figure is-accent" : "hw-figure"}>
      <span className="hw-figure-value">{value}</span>
      <span className="hw-figure-label">{label}</span>
      {unit && <span className="hw-figure-unit">{unit}</span>}
    </div>
  );
}
