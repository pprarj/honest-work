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
  contractOffersEnabled,
  taskUnavailableInVersion,
  miningQuoteFor,
  quoteCostText,
  contractText,
  goldWhole,
  durationText,
  firewoodQuoteMatches,
  firewoodRouteReady,
  firewoodQuoteText,
  firewoodTag,
  FIREWOOD_PENDING_TEXT,
  defaultTask,
  guardBlockText,
  guardedContractText,
  isKnownReason,
  lowerFirst,
  noSource,
  priceShortfallText,
  reasonId,
  holdSourceCount,
  offeredInHold,
  emptyTierText,
  tierBands,
  rowFor,
  sourceIndex,
  sourceTag,
  sourceText,
  stateLine,
  taskLocked,
  tierName,
  tierOf,
  tierRank,
  visibleTasks,
  type SourceTone,
} from "../model";

interface Props {
  config: HwInitPayload;
  worker: HwWorkerRow | undefined;
  sources: HwSourcesPayload | null;
  miningQuotes?: HwMiningQuotesPayload | null;
  sendOrder: SendOrder;
  followers?: HwFollowersPayload | null;
  issuing?: boolean;
  /** The task to open on, and the answer when another one is opened. */
  openTask?: string;
  onOpenTask?: (taskId: string) => void;
}

// The unknown-source notes already sent to the host (once per task and reason, per page load).
const notedUnknown = new Set<string>();
let quoteSequence = 0;

// Fase 17 B (D172): the work of the selected worker's profession, as nodes in
// tier bands (I to IV), a band above the worker's tier locked with the tier it
// needs; a detail card with the facts and the button. Same requests as before
// (Fase 15 filter and lock, D137 occupied gamble); every refusal is Papyrus's
// and comes back on screen (D171).
export function ContractsView({ config, worker, sources, miningQuotes, sendOrder, followers, issuing = false, openTask = "", onOpenTask }: Props) {
  const [firewoodQuote, setFirewoodQuote] = useState<HwOutcome | null>(null);
  useEffect(() => {
    setFirewoodQuote(null);
    if (!worker || !contractOffersEnabled(worker.hold) || worker.profession.toLowerCase() !== "laborer") return;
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
  }, [worker?.slot, worker?.hold, worker?.profession, worker?.tier, worker?.canIssue]);
  const [taskId, setTaskId] = useState(openTask);
  const openOn = (id: string) => {
    setTaskId(id);
    onOpenTask?.(id);
  };
  const [occupiedConfirm, setOccupiedConfirm] = useState<string | null>(null);
  useEffect(() => setOccupiedConfirm(null), [worker?.slot, taskId]);

  // Fase 33 etapa 10 (F3): a task the page can only tag "Unknown" (no row, or a reason it does
  // not word) is told to the host once, so the round's log carries which task and why.
  useEffect(() => {
    if (!worker || !sources) return;
    const index = sourceIndex(sources.sources);
    for (const t of config.tasks) {
      if (t.profession.toLowerCase() !== worker.profession.toLowerCase()) continue;
      if (taskUnavailableInVersion(t.id, worker.hold)) continue;
      const row = rowFor(index, t, worker.hold);
      if (row && isKnownReason(row)) continue;
      const key = `${t.id}|${row ? row.reason : "no-row"}`;
      if (notedUnknown.has(key)) continue;
      notedUnknown.add(key);
      HostBridge.note(`task ${t.id} (${t.profession}) shows Unknown: ${row ? `reason '${row.reason}'` : "no source row"}, hold '${sources.hold}', holdSources ${holdSourceCount(t, worker.hold) ?? "absent"}`);
    }
  }, [config.tasks, sources, worker?.profession, worker?.hold]);

  // F40 etapa 17 (D460): one node per task name in the worker's hold; the regional task
  // takes the place of the Whiterun one of the same name.
  // F40 etapa 19 (D474): and only the tasks the hold has a source of; the others leave the page.
  const visible = worker ? visibleTasks(config.tasks, worker).filter((t) => offeredInHold(t, worker.hold)) : [];
  // F3/F4 (etapa 10): ids matched without case; the hold is the worker's own, the source list's
  // only where the worker list has none (it said "THE HOLD" for Una and Aslaug before).
  const index = sourceIndex(sources?.sources);
  const rowOf = (t: HwTaskInfo): HwSourceRow | undefined => {
    if (!worker) return undefined;
    const row = rowFor(index, t, worker.hold);
    // The deterministic material lot needs at least seven units for N > F > H > 0 and a lock.
    return t.id.toLowerCase() === "labor_building_materials" && row?.veins === -2 && row.units < 7
      ? { ...row, units: 0, reason: "NONE" } : row;
  };
  const noneHere = (t: HwTaskInfo) => reasonId(rowOf(t)) === "NONE";
  const task = worker ? visible.find((t) => t.id === taskId) ?? defaultTask(visible, (t) => taskLocked(t, worker), noneHere) : undefined;
  // F40 etapa 18 (D469): "nothing to fish in The Pale" is not said beside an open source of
  // the same trade; the sentence then names the work.
  const siblingOpen = !!task && visible.some((t) => t.id !== task.id && !noneHere(t));
  const loaded = sources != null;
  const workerHold = worker?.hold || "";

  const paleRouteTask = (id: string) =>
    workerHold.toLowerCase() === "the pale" && ["fish_river", "fish_cold", "corundum"].includes(id.toLowerCase());
  const routeTaskId = task && paleRouteTask(task.id) ? task.id : "";
  const [paleQuote, setPaleQuote] = useState<HwOutcome | null>(null);
  const quoteSlot = worker?.slot ?? -1;
  const canQuote = !!routeTaskId && !!worker?.canIssue && !!task && !taskLocked(task, worker);
  useEffect(() => {
    setPaleQuote(null);
    if (!canQuote) return;
    let token = "";
    const request = () => {
      token = "pr" + (++quoteSequence);
      setPaleQuote(null);
      HostBridge.issueContract(quoteSlot, "quote:pale:" + routeTaskId + ":" + token);
    };
    const receive = (event: Event) => {
      const quote = (event as CustomEvent<HwOutcome>).detail;
      if (!quote || quote.slot !== quoteSlot) return;
      const [replyToken, replyTask] = (quote.arg ?? "").split("|");
      if (quote.action.toLowerCase() === "paleroutequote" && replyToken === token && replyTask === routeTaskId) {
        setPaleQuote(quote);
      } else if (quote.action.toLowerCase() === "issue" && quote.code === "NO_DESTINATION" && quote.arg === "quote_changed") {
        request();
      }
    };
    window.addEventListener(HW_OUTCOME_EVENT, receive);
    request();
    return () => window.removeEventListener(HW_OUTCOME_EVENT, receive);
  }, [routeTaskId, quoteSlot, canQuote, worker?.tier, worker?.name, sources]);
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

  const hold = worker.hold || sources?.hold || "";
  const tierHold = hold;
  const bandList = tierBands(visibleTasks(config.tasks, worker), worker.hold);
  const workerRank = tierRank(worker.tier);
  // Fase 26: hours and units of THIS worker's tier, not the base task.
  const tier = tierOf(config.tiers, worker);
  const versionBlocked = task ? taskUnavailableInVersion(task.id, hold) : false;
  const selectedPaleQuote = paleQuote?.slot === quoteSlot && paleQuote?.arg.split("|")[1] === routeTaskId ? paleQuote : null;
  const paleReady = selectedPaleQuote?.code.toUpperCase() === "READY" &&
    Number.isFinite(selectedPaleQuote.number) && selectedPaleQuote.number > 0;
  const firewoodText = firewoodQuoteText(firewoodQuote);
  const offerFor = (t: HwTaskInfo) => {
    const id = t.id.toLowerCase();
    const wood = id === "labor_firewood";
    const pale = paleRouteTask(id);
    const sourceQuoted = t.profession.toLowerCase() === "miner" || (hold.toLowerCase() === "the pale" && !wood);
    const row = rowOf(t);
    const miningRow = miningQuotes?.hold.toLowerCase() === hold.toLowerCase()
      ? miningQuotes.quotes.find(q => q.taskId.toLowerCase() === id) : undefined;
    const quote = sourceQuoted ? miningQuoteFor(t, tier, miningRow) : null;
    const source = sourceTag(row, taskLocked(t, worker), loaded);
    let tag = wood ? firewoodTag(source, firewoodQuote) : source;
    const routePending = pale && (t.id !== routeTaskId || !paleReady);
    if (tag?.tone === "open" && (routePending || (sourceQuoted && !quote))) {
      const refused = pale && t.id === routeTaskId && selectedPaleQuote;
      tag = refused && !paleReady ? { label: "Route unavailable", tone: "none" }
        : { label: "Quote pending", tone: "unknown" };
    }
    const routeBlocked = (wood && !firewoodRouteReady(firewoodQuote)) || routePending || (sourceQuoted && !quote);
    const refused = ["NOT_READY", "UNREACHABLE", "COLD_UNRESOLVED", "DEPLETED", "NONE", "UNCONFIRMED"].includes(reasonId(row));
    const price = routeBlocked || refused || taskLocked(t, worker) ? ""
      : sourceQuoted && quote ? quoteCostText(quote.cost) : contractText(t);
    const guarded = !price || !config.guardFee ? ""
      : sourceQuoted && quote ? quoteCostText(quote.cost, config.guardFee) : guardedContractText(t, config.guardFee);
    let time = durationText(t, tier, firewoodQuote ?? undefined);
    if (pale) {
      if (t.id !== routeTaskId) time = "Select for a route quote";
      else if (!canQuote) time = worker.canIssue ? "Not quoted" : "Under contract";
      else if (paleReady) time = `~${Math.ceil(selectedPaleQuote.number / 60)} h`;
      else time = selectedPaleQuote ? "Route unavailable" : "Quote pending";
    }
    const units = quote?.units ?? (!sourceQuoted ? batchRangeFor(t, tier) : null);
    return { tag, routeBlocked, refused, price, guarded, time, units, quote };
  };
  const selectedOffer = task ? offerFor(task) : null;
  const guardBlock = task ? guardBlockText(followers, worker.profession, task.id) : "";
  const guardQuote = selectedOffer?.guarded;
  const guardStatus = guardBlock || (!followers ? "Waiting for bodyguard availability."
      : !guardQuote ? "No bodyguard quote." : "");
  const firewoodBlocked = task?.id.toLowerCase() === "labor_firewood" && !firewoodRouteReady(firewoodQuote);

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
            <span className="hw-small-value">{visible.filter((t) => !taskUnavailableInVersion(t.id, hold) && !taskLocked(t, worker)).length} / {visible.length}</span>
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

      {task && selectedOffer && (
        <div className="hw-contract-layout">
          <section className="hw-card hw-contract-choices">
            <h2 className="hw-card-title">Work by tier</h2>
            <ol className="hw-bands">
              {bandList.map((band) => {
                const r = band.rank;
                const open = workerRank < 0 || r < 0 || r <= workerRank;
                const tasks = band.offered;
                const empty = tasks.length === 0;
                return (
                  <li key={r} className={open ? "hw-band" : "hw-band is-locked"}>
                    <div className="hw-band-head">
                      <span className="hw-band-node">{TIER_NUMERALS[r] ?? "?"}</span>
                      <span className="hw-band-name">{band.label}</span>
                      <span className="hw-band-state">{empty ? "" : tasks.every(t => taskUnavailableInVersion(t.id, hold)) ? "Not available in this version" : open ? "Open" : `Locked - needs a ${band.minTierLabel}`}</span>
                    </div>
                    {empty && <p className="hw-muted hw-band-empty">{emptyTierText(tierHold)}</p>}
                    <div className="hw-band-tasks">
                      {tasks.map((t) => {
                        const unavailable = taskUnavailableInVersion(t.id, hold);
                        const locked = unavailable || taskLocked(t, worker);
                        const offer = offerFor(t);
                        const tag = unavailable ? { label: "Not available in this version", tone: "muted", hint: "" } : offer.tag;
                        return (
                          <button
                            key={t.id}
                            className={["hw-node", task.id === t.id ? "is-selected" : "", locked ? "is-locked" : ""].join(" ")}
                            onClick={() => openOn(t.id)}
                            aria-pressed={task.id === t.id}
                          >
                            <ContractImage id={t.id} />
                            <span className="hw-node-name">{t.label}</span>
                            <span className="hw-node-meta">
                              {!unavailable && <span className="hw-node-hours">{offer.time}</span>}
                              {!unavailable && paleRouteTask(t.id) && t.id === routeTaskId && paleReady &&
                                <span className="hw-node-hours">Work + travel</span>}
                              {tag && (
                                <span className={`hw-tag hw-tag-${tag.tone}`} title={tag.hint}>
                                  {tag.label}
                                </span>
                              )}
                            </span>
                            {tag?.hint && <span className="hw-node-hint">{tag.hint}</span>}
                            {!unavailable && offer.price && <span className="hw-node-hint">{offer.price}</span>}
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
            <SourceLine row={rowOf(task)} hold={hold} tag={selectedOffer.tag} profession={worker.profession}
              taskLabel={siblingOpen ? task.label : ""} suppressText={firewoodBlocked} />
            <div className="hw-contract-time">
              <strong>{task.id.toLowerCase() === "labor_firewood" ? (firewoodQuote ? firewoodText.total : FIREWOOD_PENDING_TEXT) : selectedOffer.time}</strong>
              {task.id.toLowerCase() === "labor_firewood" && firewoodText.split && <span>{firewoodText.split}</span>}
              {task.id.toLowerCase() === "herb_common" && <span>+ travel</span>}
            </div>
            {((task.id.toLowerCase() === "labor_firewood" && firewoodRouteReady(firewoodQuote)) || (routeTaskId && paleReady)) &&
              <p className="hw-muted hw-clock-note">Total time includes work and travel.</p>}
            <div className="hw-detail-figures">
              <Figure value={selectedOffer.units ? selectedOffer.units.join("-") : "Unavailable"} label="Expected units" />
              <Figure value={`${Math.round(task.incidentChance * 100)}%`} label="Incident" />
              <Figure value={goldWhole(task.basePricePerUnit)} label="Gold a unit" />
            </div>
            {selectedOffer.price && <p className="hw-detail-line hw-contract-cost">{selectedOffer.price}</p>}
            {guardQuote && !guardStatus && <p className="hw-detail-line hw-contract-cost">
              {config.guardFee?.rate === 0 && config.guardFee.min === 0 ? "Bodyguard included at no extra charge." : guardQuote}
            </p>}
            {guardStatus && <p className="hw-muted">{guardStatus}</p>}
            {/* F40 etapa 18 (D469): no "Refresh Contracts" - the panel has no such control. Without a
                quote, an available source says the quote has not come; any other tag speaks for itself. */}
            {selectedOffer.quote && selectedOffer.price &&
              <p className="hw-muted">Quote for one eligible source. Availability is checked again before charging.</p>}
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
              out lower {priceShortfallText(rowOf(task))}.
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
              sendOrder={(...order) => {
                // Issuing rebuilds the page: it comes back on this task.
                openOn(task.id);
                sendOrder(...order);
              }}
              routeBlocked={selectedOffer.routeBlocked}
              sourceRefused={selectedOffer.refused}
              issuing={issuing}
              paleToken={paleReady ? selectedPaleQuote.arg.split("|")[0] : ""}
              firewoodToken={firewoodQuote?.arg.split("|")[4] ?? ""}
              guardBlock={guardStatus}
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
  tag: { label: string; tone: SourceTone } | null;
  profession: string;
  taskLabel?: string;
  suppressText: boolean;
}) {
  const { row, hold, tag, profession, taskLabel, suppressText } = props;
  const text = suppressText ? "" : sourceText(row, hold, profession, taskLabel ?? "");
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
  sourceRefused: boolean;
  issuing: boolean;
  firewoodToken: string;
  paleToken: string;
}) {
  const { task, worker, row, occupiedConfirm, setOccupiedConfirm, sendOrder, guardBlock } = props;
  const sent = props.issuing;
  if (taskUnavailableInVersion(task.id)) {
    return <div className="hw-why">
      <p>Not available in this version</p>
      <button className="hw-button hw-button-wide" disabled>Issue contract</button>
    </div>;
  }
  let issueTask = task.id.toLowerCase() === "labor_firewood"
    ? `${task.id}:quote:${props.firewoodToken}` : task.id;
  if (props.paleToken) issueTask = task.id + ":pale:" + props.paleToken;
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
  if (props.routeBlocked || props.sourceRefused || sent) {
    return <button className="hw-button hw-button-wide" disabled>{sent ? "Issuing..." : "Issue contract"}</button>;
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
                { action: "issue", worker },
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
        disabled={sent}
        onClick={() => {
          sendOrder(`Contract: ${task.label} for ${worker.name}.`, () => HostBridge.issueContract(worker.slot, issueTask), { action: "issue", worker });
        }}
      >
        {sent ? "Issuing..." : "Issue contract"}
      </button>
      <button
        className="hw-button hw-button-wide"
        disabled={guardBlock !== "" || sent}
        title={guardBlock || "A bodyguard walks with the worker: a fee on top of the price, and a fifth of the risk of death."}
        onClick={() => {
          sendOrder(`Contract with a bodyguard: ${task.label} for ${worker.name}.`, () => HostBridge.issueContract(worker.slot, issueTask, true), { action: "issue", worker });
        }}
      >
        With bodyguard
      </button>
    </div>
  );
}
