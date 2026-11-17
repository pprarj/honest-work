// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

import { useEffect, useState } from "react";

import {
  HostBridge,
  HW_OUTCOME_EVENT,
  type HwOutcome,
  type HwFollowersPayload,
  type HwInitPayload,
  type HwSourceRow,
  type HwMiningQuotesPayload,
  type HwSourcesPayload,
  type HwTaskInfo,
  type HwWorkerRow,
} from "../prisma-bridge";
import type { SendOrder } from "../App";
import { ContractImage } from "../contract-media";
import {
  TIER_NUMERALS,
  capitalize,
  batchRangeFor,
  taskUnavailableInVersion,
  miningQuoteFor,
  quoteCostText,
  contractText,
  goldWhole,
  durationText,
  firewoodQuoteMatches,
  firewoodRouteReady,
  firewoodTimingText,
  guardBlockText,
  guardedContractText,
  isKnownReason,
  lowerFirst,
  noSource,
  reasonId,
  rowFor,
  sourceIndex,
  sourceTag,
  sourceText,
  stateLine,
  taskLocked,
  tierName,
  tierOf,
  tierRank,
} from "../model";

interface Props {
  config: HwInitPayload;
  worker: HwWorkerRow | undefined;
  sources: HwSourcesPayload | null;
  miningQuotes?: HwMiningQuotesPayload | null;
  sendOrder: SendOrder;
  followers?: HwFollowersPayload | null;
}

// The unknown-source notes already sent to the host (once per task and reason, per page load).
const notedUnknown = new Set<string>();
let quoteSequence = 0;

// Fase 17 B (D172): the work of the selected worker's profession, as nodes in
// tier bands (I to IV), a band above the worker's tier locked with the tier it
// needs; a detail card with the facts and the button. Same requests as before
// (Fase 15 filter and lock, D137 occupied gamble); every refusal is Papyrus's
// and comes back on screen (D171).
export function ContractsView({ config, worker, sources, miningQuotes, sendOrder, followers }: Props) {
  const [firewoodQuote, setFirewoodQuote] = useState<HwOutcome | null>(null);
  useEffect(() => {
    setFirewoodQuote(null);
    if (!worker || worker.profession.toLowerCase() !== "laborer") return;
    const slot = worker.slot;
    const token = `fw${++quoteSequence}`;
    const receive = (event: Event) => {
      const quote = (event as CustomEvent<HwOutcome>).detail;
      if (firewoodQuoteMatches(quote, slot, token)) {
        setFirewoodQuote(quote);
        HostBridge.note(`STUMP-QUOTE-RECEIVED token=${token} slot=${slot} status=${quote.code} minutes=${quote.number}`);
      }
    };
    window.addEventListener(HW_OUTCOME_EVENT, receive);
    HostBridge.note(`STUMP-QUOTE-REQUEST token=${token} slot=${slot}`);
    HostBridge.issueContract(slot, `quote:firewood:${token}`);
    return () => window.removeEventListener(HW_OUTCOME_EVENT, receive);
  }, [worker?.slot, worker?.tier, worker?.canIssue]);
  const [taskId, setTaskId] = useState("");
  const [occupiedConfirm, setOccupiedConfirm] = useState<string | null>(null);
  useEffect(() => setOccupiedConfirm(null), [worker?.slot, taskId]);

  // Fase 33 etapa 10 (F3): a task the page can only tag "Unknown" (no row, or a reason it does
  // not word) is told to the host once, so the round's log carries which task and why.
  useEffect(() => {
    if (!worker || !sources) return;
    const index = sourceIndex(sources.sources);
    for (const t of config.tasks) {
      if (t.profession.toLowerCase() !== worker.profession.toLowerCase()) continue;
      if (taskUnavailableInVersion(t.id)) continue;
      const row = rowFor(index, t);
      if (row && isKnownReason(row)) continue;
      const key = `${t.id}|${row ? row.reason : "no-row"}`;
      if (notedUnknown.has(key)) continue;
      notedUnknown.add(key);
      HostBridge.note(`task ${t.id} (${t.profession}) shows Unknown: ${row ? `reason '${row.reason}'` : "no source row"}, hold '${sources.hold}', holdSources ${t.holdSources ?? "absent"}`);
    }
  }, [config.tasks, sources, worker?.profession]);

  if (!worker) {
    return (
      <div className="hw-view">
        <div className="hw-empty">
          <h2 className="hw-empty-title">No worker selected</h2>
          <p className="hw-muted">Contracts are issued to a hired worker. Pick one in the list on the left.</p>
        </div>
      </div>
    );
  }

  const visible: HwTaskInfo[] = config.tasks.filter(
    (t) => t.profession.toLowerCase() === worker.profession.toLowerCase() &&
      // Keep the old combined task resolvable for saved contracts. New orders
      // use the split catalog only when both replacements reached the host.
      !(t.id.toLowerCase() === "labor_stone" &&
        ["labor_quarry_stone", "labor_clay_deposit"].every(id => config.tasks.some(other => other.profession.toLowerCase() === "laborer" && other.id.toLowerCase() === id))),
  );
  const task: HwTaskInfo | undefined =
    visible.find((t) => t.id === taskId) ?? visible.find((t) => !taskLocked(t, worker)) ?? visible[0];
  // F3/F4 (etapa 10): ids matched without case; the hold is the worker's own, the source list's
  // only where the worker list has none (it said "THE HOLD" for Una and Aslaug before).
  const index = sourceIndex(sources?.sources);
  const rowOf = (t: HwTaskInfo): HwSourceRow | undefined => {
    const row = rowFor(index, t);
    // The deterministic material lot needs at least seven units for N > F > H > 0 and a lock.
    return t.id.toLowerCase() === "labor_building_materials" && row?.veins === -2 && row.units < 7
      ? { ...row, units: 0, reason: "NONE" } : row;
  };
  const loaded = sources != null;
  const hold = worker.hold || sources?.hold || "";

  // Bands in tier order; a task with an unknown tier goes last, as it came.
  const bands = new Map<number, HwTaskInfo[]>();
  for (const t of visible) {
    const r = tierRank(t.minTier);
    const band = bands.get(r);
    if (band) band.push(t);
    else bands.set(r, [t]);
  }
  const ranks = [...bands.keys()].sort((a, b) => (a < 0 ? 99 : a) - (b < 0 ? 99 : b));
  const workerRank = tierRank(worker.tier);
  // Fase 26: hours and units of THIS worker's tier, not the base task.
  const tier = tierOf(config.tiers, worker);
  const mining = task?.profession.toLowerCase() === "miner";
  const versionBlocked = task ? taskUnavailableInVersion(task.id) : false;
  const sourceQuoted = !versionBlocked && mining;
  const miningRow = miningQuotes?.hold.toLowerCase() === hold.toLowerCase()
    ? miningQuotes.quotes.find(q => q.taskId.toLowerCase() === task?.id.toLowerCase()) : undefined;
  const miningQuote = task && sourceQuoted ? miningQuoteFor(task, tier, miningRow) : null;
  const [unitsMin, unitsMax] = miningQuote?.units ?? (task ? batchRangeFor(task, tier) : [0, 0]);
  const priceText = task ? sourceQuoted ? miningQuote ? quoteCostText(miningQuote.cost) : ""
    : contractText(task) : "";
  const guardedPriceText = task ? sourceQuoted ? miningQuote && config.guardFee ? quoteCostText(miningQuote.cost, config.guardFee) : ""
    : guardedContractText(task, config.guardFee) : "";
  const duration = (t: HwTaskInfo) => durationText(t, tier, firewoodQuote ?? undefined);
  const firewoodTiming = firewoodTimingText(firewoodQuote);
  const firewoodBlocked = task?.id.toLowerCase() === "labor_firewood" &&
    !firewoodRouteReady(firewoodQuote);

  return (
    <div className="hw-view">
      <section className="hw-hero hw-hero-compact">
        <div className="hw-hero-id">
          <span className="hw-eyebrow">
            {capitalize(worker.profession)} - {tierName(worker.tier)} - {hold || "the hold"}
          </span>
          <h1 className="hw-hero-name">Work for {worker.name}</h1>
        </div>
        <div className="hw-hero-figures">
          <div className="hw-small-figure">
            <span className="hw-small-value">{visible.filter((t) => !taskUnavailableInVersion(t.id) && !taskLocked(t, worker)).length} / {visible.length}</span>
            <span className="hw-small-label">Open to this tier</span>
          </div>
        </div>
      </section>

      {visible.length === 0 && (
        <div className="hw-empty">
          <h2 className="hw-empty-title">No work here</h2>
          <p className="hw-muted">No {capitalize(worker.profession)} work is offered in {hold || "this hold"}.</p>
        </div>
      )}

      {task && (
        <div className="hw-contract-layout">
          <section className="hw-card hw-contract-choices">
            <h2 className="hw-card-title">Work by tier</h2>
            <ol className="hw-bands">
              {ranks.map((r) => {
                const open = workerRank < 0 || r < 0 || r <= workerRank;
                const tasks = bands.get(r) ?? [];
                return (
                  <li key={r} className={open ? "hw-band" : "hw-band is-locked"}>
                    <div className="hw-band-head">
                      <span className="hw-band-node">{TIER_NUMERALS[r] ?? "?"}</span>
                      <span className="hw-band-name">{tasks[0].minTierLabel || tierName(tasks[0].minTier)}</span>
                      <span className="hw-band-state">{tasks.every(t => taskUnavailableInVersion(t.id)) ? "Not available in this version" : open ? "Open" : `Locked - needs a ${tasks[0].minTierLabel}`}</span>
                    </div>
                    <div className="hw-band-tasks">
                      {tasks.map((t) => {
                        const unavailable = taskUnavailableInVersion(t.id);
                        const locked = unavailable || taskLocked(t, worker);
                        const tag = unavailable ? { label: "Not available in this version", tone: "muted", hint: "" } : sourceTag(rowOf(t), locked, loaded);
                        return (
                          <button
                            key={t.id}
                            className={["hw-node", task.id === t.id ? "is-selected" : "", locked ? "is-locked" : ""].join(" ")}
                            onClick={() => setTaskId(t.id)}
                            aria-pressed={task.id === t.id}
                          >
                            <ContractImage id={t.id} />
                            <span className="hw-node-name">{t.label}</span>
                            <span className="hw-node-meta">
                              {!unavailable && <span className="hw-node-hours">{duration(t)}{t.id.toLowerCase() === "labor_firewood" ? " + travel" : ""}</span>}
                              {tag && (
                                <span className={`hw-tag hw-tag-${tag.tone}`} title={tag.hint}>
                                  {tag.label}
                                </span>
                              )}
                            </span>
                            {tag?.hint && <span className="hw-node-hint">{tag.hint}</span>}
                          </button>
                        );
                      })}
                    </div>
                  </li>
                );
              })}
            </ol>
          </section>

          <section className="hw-contract-feature">
            <div className="hw-contract-picture">
              <ContractImage id={task.id} />
              <div>
                <span className="hw-eyebrow">{capitalize(worker.profession)}</span>
                <h2 className="hw-detail-title">{task.label}</h2>
              </div>
            </div>
            <div className="hw-detail">
            <h3>Contract details</h3>
            <span className="hw-eyebrow">
              Tier {TIER_NUMERALS[tierRank(task.minTier)] ?? "?"} - {task.minTierLabel} work
            </span>
            {!versionBlocked && <>
            <SourceLine row={rowOf(task)} hold={hold} locked={taskLocked(task, worker)} loaded={loaded} profession={worker.profession} />
            <div className="hw-contract-time">
              <strong>{task.id.toLowerCase() === "labor_firewood" ? firewoodTiming.work : duration(task)}</strong>
              {["labor_firewood", "herb_common"].includes(task.id.toLowerCase()) && <span>+ travel</span>}
            </div>
            <p className="hw-muted hw-clock-note">{["labor_firewood", "herb_common"].includes(task.id.toLowerCase()) ? "Work time in game" : "Contract duration in game"}</p>
            <div className="hw-detail-figures">
              <Figure value={mining && !miningQuote ? "Unavailable" : `${unitsMin}-${unitsMax}`} label={task.id.toLowerCase() === "labor_firewood" ? "Expected units" : "Units"} />
              <Figure value={`${Math.round(task.incidentChance * 100)}%`} label="Incident" />
              <Figure value={goldWhole(task.basePricePerUnit)} label="Gold a unit" />
            </div>
            {priceText && <p className="hw-detail-line hw-contract-cost">{priceText}</p>}
            {guardedPriceText && (
              <p className="hw-detail-line hw-contract-cost">{guardedPriceText}</p>
            )}
            {sourceQuoted && <p className="hw-muted">{miningQuote
              ? "Quote for one eligible source. Availability is checked again before charging."
              : "No source quote available. Refresh Contracts before issuing."}</p>}
            {(task.ingredientCostPerUnit ?? 0) > 0 && (
              <p className="hw-detail-line">Ingredients: {goldWhole(task.ingredientCostPerUnit ?? 0)} gold a unit, at cost, in the price.</p>
            )}
            {(task.ingredientCostPerUnit ?? 0) < 0 && (
              <p className="hw-detail-line hw-bad">The ingredients for this work are not available in this game.</p>
            )}
            <details className="hw-price-help"><summary>How the price is calculated</summary><p className="hw-muted hw-detail-note">
              The price per unit is the reference value of the output, in whole gold: the game's own value, raised where
              needed so a higher tier's contract pays more than the tier below it, and always at least a gold over the
              tier below. The contract cost is worked out from the middle of the lot when it is issued, and may come
              out lower where the site has few veins left.
            </p></details>
            {firewoodBlocked && <p className="hw-muted">{!firewoodQuote
              ? "Waiting for the work quote."
              : firewoodQuote.code.toUpperCase() === "ROUTE_FAILED"
                ? "The active firewood route failed. Release the worker to cancel."
                : "Firewood route unavailable for this home. No contract can be issued."}</p>}
            {task.id.toLowerCase() === "labor_firewood" && firewoodRouteReady(firewoodQuote) && (
              <p className="hw-muted">{firewoodQuote?.code.toUpperCase() === "DEFERRED"
                ? "Firewood route ready. The chopping block will be checked during travel."
                : "Firewood route ready."} Travel ends on arrival.</p>
            )}
            </>}
            <IssueButton
              task={task}
              worker={worker}
              row={rowOf(task)}
              occupiedConfirm={occupiedConfirm}
              setOccupiedConfirm={setOccupiedConfirm}
              sendOrder={sendOrder}
              routeBlocked={firewoodBlocked || (sourceQuoted && !miningQuote)}
              firewoodToken={firewoodQuote?.arg.split("|")[4] ?? ""}
              guardBlock={guardBlockText(followers, worker.profession, task.id)}
            />
            </div>
          </section>
        </div>
      )}
    </div>
  );
}

function Figure({ value, label }: { value: string; label: string }) {
  return (
    <div className="hw-figure-cell">
      <span className="hw-figure-value">{value}</span>
      <span className="hw-figure-label">{label}</span>
    </div>
  );
}

function SourceLine(props: {
  row: HwSourceRow | undefined;
  hold: string;
  locked: boolean;
  loaded: boolean;
  profession: string;
}) {
  const { row, hold, locked, loaded, profession } = props;
  const tag = sourceTag(row, locked, loaded);
  const text = sourceText(row, hold, profession);
  if (!tag && !text) return null;
  return (
    <p className="hw-source-line">
      {tag && <span className={`hw-tag hw-tag-${tag.tone}`}>{tag.label}</span>}
      <span>{text}</span>
    </p>
  );
}

function IssueButton(props: {
  task: HwTaskInfo;
  worker: HwWorkerRow;
  row: HwSourceRow | undefined;
  occupiedConfirm: string | null;
  setOccupiedConfirm: (id: string | null) => void;
  sendOrder: SendOrder;
  guardBlock: string;
  routeBlocked: boolean;
  firewoodToken: string;
}) {
  const { task, worker, row, occupiedConfirm, setOccupiedConfirm, sendOrder, guardBlock } = props;
  if (taskUnavailableInVersion(task.id)) {
    return <div className="hw-why">
      <p>Not available in this version</p>
      <button className="hw-button hw-button-wide" disabled>Issue contract</button>
    </div>;
  }
  const issueTask = task.id.toLowerCase() === "labor_firewood"
    ? `${task.id}:quote:${props.firewoodToken}` : task.id;
  if (props.routeBlocked) {
    return <button className="hw-button hw-button-wide" disabled>Issue contract</button>;
  }
  if (taskLocked(task, worker)) {
    // Not hidden and not silent: the task stays with the tier it needs.
    return (
      <div className="hw-why">
        <p>
          This work needs a {task.minTierLabel} worker. {worker.name} is {/^[aeiou]/i.test(tierName(worker.tier)) ? "an" : "a"}{" "}
          {tierName(worker.tier)} - the Worker tab shows how far the next tier is.
        </p>
      </div>
    );
  }
  if (!worker.canIssue) {
    return (
      <div className="hw-why">
        <p>
          {worker.name} is not awaiting work: {lowerFirst(stateLine(worker))}.
        </p>
        <button className="hw-button hw-button-wide" disabled>
          Issue contract
        </button>
      </div>
    );
  }
  if (noSource(row)) {
    // Fase 33 etapa 10 (F3, D292): a task the hold has no source for cannot be
    // ordered; the button stays, off, and the line above says why.
    return (
      <div className="hw-why">
        <p>The hold has nothing for this work, so there is no contract to issue.</p>
        <button className="hw-button hw-button-wide" disabled>
          Issue contract
        </button>
      </div>
    );
  }
  const occupied = reasonId(row) === "OCCUPIED";
  const site = row?.veins === -2 ? "The grounds are" : "The mines are";
  if (occupied && occupiedConfirm !== task.id) {
    return (
      <div className="hw-confirm">
        <p>{site} still held by enemies. A worker sent anyway faces a high incident risk (0.50).</p>
        <button className="hw-button is-danger hw-button-wide" onClick={() => setOccupiedConfirm(task.id)}>
          Send anyway...
        </button>
      </div>
    );
  }
  if (occupied) {
    return (
      <div className="hw-confirm">
        <p>Send {worker.name} to the held site? The contract is paid now and the risk is high.</p>
        <div className="hw-button-row">
          <button
            className="hw-button is-danger"
            onClick={() => {
              sendOrder(`Occupied contract: ${task.label} for ${worker.name}.`, () =>
                HostBridge.issueOccupiedContract(worker.slot, issueTask),
              );
              setOccupiedConfirm(null);
            }}
          >
            Confirm (risk 0.50)
          </button>
          <button className="hw-button" onClick={() => setOccupiedConfirm(null)}>
            Cancel
          </button>
        </div>
      </div>
    );
  }
  return (
    <div className="hw-button-row">
      <button
        className="hw-button is-primary hw-button-wide"
        onClick={() => sendOrder(`Contract: ${task.label} for ${worker.name}.`, () => HostBridge.issueContract(worker.slot, issueTask))}
      >
        Issue contract
      </button>
      <button
        className="hw-button hw-button-wide"
        disabled={guardBlock !== ""}
        title={guardBlock || "A bodyguard walks with the worker: a fee on top of the price, and a fifth of the risk of death."}
        onClick={() =>
          sendOrder(`Contract with a bodyguard: ${task.label} for ${worker.name}.`, () => HostBridge.issueContract(worker.slot, task.id, true))
        }
      >
        With bodyguard
      </button>
    </div>
  );
}
