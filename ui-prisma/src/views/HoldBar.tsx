// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import type { HwWorkerRow } from "../prisma-bridge";
import { capitalize, holdGroups, sameHold, stateLine, stateTone, tierName, workersInHold } from "../model";
import { LiveText } from "./LiveText";

interface Props {
  workers: HwWorkerRow[] | null;
  hold: string | null;
  selected: number | null;
  legend: string;
  onHold: (hold: string) => void;
  onWorker: (slot: number) => void;
}

// F40 etapa 17 (D458): the Worker and Contracts tabs show one hold at a time. On top, a
// button per hold the player has a worker in (name, how many, a dot per worker in the colour
// of his state); below, a card per worker of the chosen hold. The bar shows with a single
// hold too, so the cards never move when a second hold appears.
export function HoldBar({ workers, hold, selected, legend, onHold, onWorker }: Props) {
  const groups = holdGroups(workers);
  if (groups.length === 0) {
    return <div className="hw-hold-nav"><span className="hw-muted">No worker selected</span></div>;
  }
  const strip = workersInHold(workers, hold);
  return (
    <div className="hw-hold-nav">
      <div className="hw-hold-bar" role="tablist" aria-label="Holds">
        {groups.map((g) => {
          const active = sameHold(g.hold, hold);
          return (
            <button
              key={g.hold}
              role="tab"
              aria-selected={active}
              className={active ? "hw-hold-button is-selected" : "hw-hold-button"}
              onClick={() => onHold(g.hold)}
            >
              <span className="hw-hold-name">{g.hold}</span>
              <span className="hw-hold-count">{g.workers.length}</span>
              <span className="hw-hold-dots" aria-hidden="true">
                {g.workers.map((w) => <span key={w.slot} className={`hw-tone-${stateTone(w.state)}`}><span className="hw-dot" /></span>)}
              </span>
            </button>
          );
        })}
      </div>
      <fieldset className="hw-worker-strip">
        <legend>{legend}</legend>
        <div className="hw-worker-cards">
          {strip.map((w) => (
            <label key={w.slot} className={`hw-worker-card${selected === w.slot ? " is-selected" : ""}`}>
              <input type="radio" name="hw-worker" value={w.slot} checked={selected === w.slot} onChange={() => onWorker(w.slot)} />
              <span className="hw-worker-card-name">{w.name}</span>
              <span className="hw-worker-card-trade">{capitalize(w.profession)} - {tierName(w.tier)}</span>
              <span className={`hw-state hw-state-card hw-tone-${stateTone(w.state)}`} title={stateLine(w)}>
                <span className="hw-dot" />
                <LiveText text={stateLine(w)} />
              </span>
            </label>
          ))}
        </div>
      </fieldset>
    </div>
  );
}
