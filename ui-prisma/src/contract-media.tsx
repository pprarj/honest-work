// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import type { HwHistoryPayload, HwTaskInfo, HwWorkerRow } from "./prisma-bridge";
import { parseJournalLine, sameId, stateTone } from "./model";

const PHOTOS: Record<string, string> = {
  labor_firewood: "firewood", iron: "iron", corundum: "corundum",
  silver: "silver", quicksilver: "quicksilver", orichalcum: "orichalcum",
  labor_quarry_stone: "quarry-stone", labor_clay_deposit: "clay-deposit",
  herb_common: "herb-common", herb_tundra: "herb-tundra", herb_rare: "herb-rare",
  hunt_small: "hunt-small",
  cook_simple: "cooking", cook_stew: "cooking", cook_fine: "cooking", cook_feast: "cooking",
};

export function contractPhoto(id: string): string | undefined {
  const name = PHOTOS[id.toLowerCase()];
  return name ? `./images/${name}.jpg` : undefined;
}

// The host journal identifies people by name. Ambiguous names never select a
// photo; unknown assignments keep the same unillustrated state as the catalog.
export function activeTask(worker: HwWorkerRow, workers: HwWorkerRow[], history: HwHistoryPayload | null,
  tasks: HwTaskInfo[]): HwTaskInfo | undefined {
  if (worker.canIssue || stateTone(worker.state) !== "away" ||
      workers.filter(w => sameId(w.name, worker.name)).length !== 1) return undefined;
  const event = (history?.journal ?? []).map(parseJournalLine)
    .filter(e => e && sameId(e.name, worker.name) && ["ISSUED", "RETURNED", "INJURED", "RETIRED", "DIED"].includes(e.kind.toUpperCase()))
    .sort((a, b) => b!.day - a!.day)[0];
  if (!event || !sameId(event.kind, "ISSUED")) return undefined;
  return tasks.find(t => sameId(t.id, event.taskId) && sameId(t.profession, worker.profession));
}

export function ContractImage({ id }: { id: string }) {
  const photo = contractPhoto(id);
  return photo ? <img className="hw-contract-image" src={photo} alt="" onError={e => { e.currentTarget.hidden = true; }} /> : null;
}
