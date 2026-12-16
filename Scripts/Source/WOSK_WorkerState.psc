; Copyright (C) 2026 Awrawra
; SPDX-License-Identifier: GPL-3.0-only
; This file is part of Honest Work - Workers of Skyrim, free software under the
; GNU General Public License, version 3. See the LICENSE file at the repository root.

ScriptName WOSK_WorkerState Hidden

; Fase 26 conserto 1 (D233): the worker's dialogue cannot read
; StorageUtil, so the contract state is mirrored as a rank in the hidden faction
; WOSK_WorkerStateFaction (HonestWork.esp 0x84D). The INFO conditions of the
; "new job" and "collect" lines read it (GetFactionRank, build_plugin.py
; WORKER_STATE_RANK_*). StorageUtil "WOSK_Contract" stays the truth; this is the
; copy the engine can see, written wherever the truth is written and rebuilt on
; every load.
;
;   rank 1  idle (no contract)             -> "I have a new job for you"
;   rank 2  traveling, working, coming back -> neither line
;   rank 3  batch awaiting pickup           -> "I want to collect the resources"
;   not in the faction (rank -1): state not known yet -> neither line
;
; "You're fired" depends on none of this: it shows for any hired worker.
; ('state' is a Papyrus keyword: the variables below are named stateFaction.)

Faction Function StateFaction() global
    return Game.GetFormFromFile(0x0000084D, "HonestWork.esp") as Faction
EndFunction

; The rank for a StorageUtil contract state string; 0 for one this build does
; not know (the worker then leaves the faction).
Int Function RankFor(string asContract) global
    if asContract == "IDLE"
        return 1
    elseIf asContract == "TRAVELING_TO" || asContract == "WORKING" || asContract == "TRAVELING_BACK"
        return 2
    elseIf asContract == "AWAITING_PICKUP"
        return 3
    endIf
    return 0
EndFunction

Function Mirror(Actor akWorker, string asContract) global
    if !akWorker
        return
    endIf
    Faction stateFaction = StateFaction()
    if !stateFaction
        Debug.Trace("WOSK_WorkerState: faction 0x84D missing, state of " + akWorker + " not mirrored")
        return
    endIf
    Int rank = RankFor(asContract)
    ; Fase 31 conserto 1 (D257): a worker retired by an accident stays on the list but
    ; takes no job and has nothing to collect: neither line shows ("You're fired" does,
    ; and it pays the pension).
    if StorageUtil.GetStringValue(akWorker, "WOSK_Lifecycle", "") == "RETIRED"
        rank = 0
    endIf
    if rank > 0
        akWorker.SetFactionRank(stateFaction, rank)
    else
        akWorker.RemoveFromFaction(stateFaction)
    endIf
    Debug.Trace("WOSK_WorkerState: " + akWorker + " contract " + asContract + " -> faction rank " + rank)
EndFunction

; Rebuilds the copy from the truth: the hire (a re-hired worker keeps his key),
; and every load (a worker hired before this existed has no rank at all).
Function Reconcile(Actor akWorker) global
    if !akWorker
        return
    endIf
    Mirror(akWorker, StorageUtil.GetStringValue(akWorker, "WOSK_Contract", "IDLE"))
    MirrorHunter(akWorker)
EndFunction

; Fase 31 (D247): the dialogue cannot read StorageUtil, so "this worker is a hunter" is
; mirrored as membership (rank 1) of a hidden faction, which the equipment line's INFO
; reads. Reconcile runs at the hire and on every load: hunters hired before this
; existed get the rank at the next load.
Faction Function HunterFaction() global
    return Game.GetFormFromFile(0x00000852, "HonestWork.esp") as Faction
EndFunction

Function MirrorHunter(Actor akWorker) global
    Faction hunterFaction = HunterFaction()
    if !akWorker || !hunterFaction
        return
    endIf
    if StorageUtil.GetStringValue(akWorker, "WOSK_Profession", "") == "hunter"
        akWorker.SetFactionRank(hunterFaction, 1)
    else
        akWorker.RemoveFromFaction(hunterFaction)
    endIf
EndFunction

; Dismissal and death: the worker is no longer anybody's worker.
Function Clear(Actor akWorker) global
    if !akWorker
        return
    endIf
    Faction stateFaction = StateFaction()
    if stateFaction
        akWorker.RemoveFromFaction(stateFaction)
    endIf
    Faction hunterFaction = HunterFaction()
    if hunterFaction
        akWorker.RemoveFromFaction(hunterFaction)
    endIf
EndFunction

; What the dialogue reads for this worker right now: the rank the actor holds,
; -1 when he is not in the faction. For the harness.
Int Function CurrentRank(Actor akWorker) global
    Faction stateFaction = StateFaction()
    if !akWorker || !stateFaction
        return -2
    endIf
    return akWorker.GetFactionRank(stateFaction)
EndFunction

; Independent game-hour budgets. The caller supplies route geometry and policy;
; this cycle knows no profession, location, speed calibration or arrival rule.
; Negative optional estimates mean unavailable, never a deadline for gameplay.
Float Function TravelHours(Float afDistance, Float afSpeed, Float afTimeScale) global
    if afDistance < 0.0 || afSpeed <= 0.0 || afTimeScale <= 0.0
        return -1.0
    endIf
    return afDistance / afSpeed * afTimeScale / 3600.0
EndFunction

Function RouteBegin(Actor akWorker, ObjectReference akOrigin, ObjectReference akDestination, ObjectReference akReturn, Float afWork, Float afOut, Float afBack) global
    RouteClear(akWorker)
    StorageUtil.SetFormValue(akWorker, "WOSK_RouteOrigin", akOrigin)
    StorageUtil.SetFormValue(akWorker, "WOSK_RouteDestination", akDestination)
    StorageUtil.SetFormValue(akWorker, "WOSK_RouteReturn", akReturn)
    StorageUtil.SetFloatValue(akWorker, "WOSK_RouteWork", afWork)
    StorageUtil.SetFloatValue(akWorker, "WOSK_RouteOut", afOut)
    StorageUtil.SetFloatValue(akWorker, "WOSK_RouteBack", afBack)
    StorageUtil.SetIntValue(akWorker, "WOSK_RouteClockVersion", 1)
    RouteMark(akWorker, "TRAVELING_TO")
EndFunction

; Never restart a saved phase stamp on load or repeated observation.
Function RouteMark(Actor akWorker, string asPhase) global
    string stampKey = "WOSK_RouteStart_" + asPhase
    if !StorageUtil.HasFloatValue(akWorker, stampKey)
        StorageUtil.SetFloatValue(akWorker, stampKey, Utility.GetCurrentGameTime() * 24.0)
        Debug.Trace("WOSK-TIME phase=" + asPhase + " gameHours=" + StorageUtil.GetFloatValue(akWorker, stampKey, -1.0) + " work=" + StorageUtil.GetFloatValue(akWorker, "WOSK_RouteWork", -1.0) + " out=" + StorageUtil.GetFloatValue(akWorker, "WOSK_RouteOut", -1.0) + " back=" + StorageUtil.GetFloatValue(akWorker, "WOSK_RouteBack", -1.0))
    endIf
EndFunction

; The stamp of a phase that follows one closed by the clock: the hour that
; phase ran out (the stamp of asFrom plus afDue), never after now and never
; before the stamp of asFrom; now when asFrom has no stamp. Never overwrites
; a saved stamp (as RouteMark). The hour of the tick that opened the phase is
; kept apart (WOSK_RouteTick_<phase>) and both are traced when they differ.
Function RouteMarkAt(Actor akWorker, string asPhase, string asFrom, Float afDue) global
    string stampKey = "WOSK_RouteStart_" + asPhase
    if StorageUtil.HasFloatValue(akWorker, stampKey)
        return
    endIf
    Float now = Utility.GetCurrentGameTime() * 24.0
    string fromKey = "WOSK_RouteStart_" + asFrom
    if !StorageUtil.HasFloatValue(akWorker, fromKey) || afDue < 0.0
        RouteMark(akWorker, asPhase)
        return
    endIf
    Float stamp = StorageUtil.GetFloatValue(akWorker, fromKey, now) + afDue
    if stamp > now
        stamp = now
    endIf
    StorageUtil.SetFloatValue(akWorker, "WOSK_RouteTick_" + asPhase, now)
    StorageUtil.SetFloatValue(akWorker, stampKey, stamp)
    if stamp == now
        Debug.Trace("WOSK-TIME phase=" + asPhase + " gameHours=" + stamp + " work=" + StorageUtil.GetFloatValue(akWorker, "WOSK_RouteWork", -1.0) + " out=" + StorageUtil.GetFloatValue(akWorker, "WOSK_RouteOut", -1.0) + " back=" + StorageUtil.GetFloatValue(akWorker, "WOSK_RouteBack", -1.0))
    else
        Debug.Trace("WOSK-TIME phase=" + asPhase + " gameHours=" + stamp + " tick=" + now + " carried=1 from=" + asFrom + " due=" + afDue + " work=" + StorageUtil.GetFloatValue(akWorker, "WOSK_RouteWork", -1.0) + " out=" + StorageUtil.GetFloatValue(akWorker, "WOSK_RouteOut", -1.0) + " back=" + StorageUtil.GetFloatValue(akWorker, "WOSK_RouteBack", -1.0))
    endIf
EndFunction

Float Function RouteHoursLeft(Actor akWorker, string asPhase) global
    string budgetKey = "WOSK_RouteOut"
    if asPhase == "WORKING"
        budgetKey = "WOSK_RouteWork"
    elseIf asPhase == "TRAVELING_BACK"
        budgetKey = "WOSK_RouteBack"
    elseIf asPhase != "TRAVELING_TO"
        return -6.0
    endIf
    string stampKey = "WOSK_RouteStart_" + asPhase
    Float budget = StorageUtil.GetFloatValue(akWorker, budgetKey, -1.0)
    if budget < 0.0 || !StorageUtil.HasFloatValue(akWorker, stampKey)
        return -6.0
    endIf
    Float elapsed = Utility.GetCurrentGameTime() * 24.0 - StorageUtil.GetFloatValue(akWorker, stampKey, -1.0)
    if elapsed < 0.0
        return -6.0
    endIf
    Float left = budget - elapsed
    if left <= 0.0
        return -5.0
    endIf
    return left
EndFunction

Function RouteClear(Actor akWorker) global
    StorageUtil.UnsetIntValue(akWorker, "WOSK_RouteClockVersion")
    StorageUtil.UnsetIntValue(akWorker, "WOSK_RouteFinishing")
    StorageUtil.UnsetIntValue(akWorker, "WOSK_RouteDisplayMinute")
    StorageUtil.UnsetStringValue(akWorker, "WOSK_RouteDisplayPhase")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_RouteWork")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_RouteOut")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_RouteBack")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_RouteStart_TRAVELING_TO")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_RouteStart_WORKING")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_RouteStart_TRAVELING_BACK")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_RouteStart_AWAITING_PICKUP")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_RouteTick_WORKING")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_RouteTick_TRAVELING_BACK")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_RouteTick_AWAITING_PICKUP")
    StorageUtil.UnsetStringValue(akWorker, "WOSK_LegClosedHow_TRAVELING_TO")
    StorageUtil.UnsetStringValue(akWorker, "WOSK_LegClosedHow_WORKING")
    StorageUtil.UnsetStringValue(akWorker, "WOSK_LegClosedHow_TRAVELING_BACK")
    StorageUtil.UnsetFormValue(akWorker, "WOSK_RouteOrigin")
    StorageUtil.UnsetFormValue(akWorker, "WOSK_RouteDestination")
    StorageUtil.UnsetFormValue(akWorker, "WOSK_RouteReturn")
EndFunction
