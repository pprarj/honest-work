; Copyright (C) 2026 Awrawra
; SPDX-License-Identifier: GPL-3.0-only
; This file is part of Honest Work - Workers of Skyrim, free software under the
; GNU General Public License, version 3. See the LICENSE file at the repository root.

ScriptName WOSK_WorkerAliasScript extends ReferenceAlias

; Attached to each of the 4 WOSK_WorkerPool aliases. Owns the full contract
; cycle for whichever Actor currently fills this alias. State is kept in
; StorageUtil, keyed by the filled Actor (GetActorRef()) - not by alias
; index, so state survives ForceRefTo/Clear cycles cleanly (a re-hired
; worker with the same Actor keeps its history; a different Actor filling
; this same alias slot later gets a clean state).
;
; Every function here is a direct Papyrus port of the reference model
; (already unit-tested there, 56 cases) - no new business rule is
; introduced, only translation.
;
; Fase 8 (D078): profession and contract-type lookups
; below read the id stored per worker (WOSK_Profession/defaults to "miner",
; the only profession the MVP hires) instead of a literal ".miner." path
; segment, and resourceType delivery reads the task's "outputs" array
; instead of a hardcoded if/elseIf switch of vanilla FormIDs - mechanism
; generalized, MVP behavior identical (same numbers, same items).
;
; B003 (D099): every registry read goes through the
; WOSK_Registry natives in HonestWork.dll, which match keys ignoring case.
; Until 2026-09-13 these reads were JsonUtil paths built by concatenation, and
; the Papyrus string cache handed JsonUtil ".professions.Miner..." - its Path
; lookups are case-sensitive, so batch, price and minContracts read 0 and
; ebony was refused. Do not go back to JsonUtil paths here.

; --- Lifecycle/contract state string constants (mirror the reference model's
; enums verbatim, for direct log/StorageUtil traceability against the tested
; harness) ---
string Property LIFECYCLE_AVAILABLE = "AVAILABLE" Auto Hidden
string Property LIFECYCLE_WORKING = "WORKING" Auto Hidden
string Property LIFECYCLE_INJURED_MINOR = "INJURED_MINOR" Auto Hidden
string Property LIFECYCLE_RETIRED = "RETIRED" Auto Hidden
string Property LIFECYCLE_DEAD = "DEAD" Auto Hidden

string Property CONTRACT_IDLE = "IDLE" Auto Hidden
string Property CONTRACT_TRAVELING_TO = "TRAVELING_TO" Auto Hidden
string Property CONTRACT_WORKING = "WORKING" Auto Hidden
string Property CONTRACT_TRAVELING_BACK = "TRAVELING_BACK" Auto Hidden
; D105: the MVP's only hold, as named in hold_sources/*.json.
string Property MVP_HOLD = "Whiterun" Auto Hidden
string Property CONTRACT_AWAITING_PICKUP = "AWAITING_PICKUP" Auto Hidden

string Property OUTCOME_SUCCESS = "SUCCESS" Auto Hidden
string Property OUTCOME_MINOR = "MINOR" Auto Hidden
string Property OUTCOME_MAJOR = "MAJOR" Auto Hidden
string Property OUTCOME_DEATH = "DEATH" Auto Hidden

Float Property ENCOUNTER_WINDOW_HOURS = 4.0 Auto Hidden
; // ASSUMPTION: no spec gives a window size for "o jogador esta na janela
; de tempo" - 4 hours chosen as a round, playable value.
Float Property ENCOUNTER_RADIUS_UNITS = 2000.0 Auto Hidden
; Reuses the same 2000-unit threshold already used for the position
; watchdog, for internal consistency rather than a second invented number.
Float Property HOME_ARRIVAL_RADIUS_UNITS = 1024.0 Auto Hidden
; D105 etapa 2 (2026-09-15): a worker this close to home while still
; TRAVELING_BACK counts as back, and the batch can be picked up before the
; clock. The radius of the candidates' own sandbox at the inn
; (DefaultSandboxCurrentLocation1024), so a worker idling there is inside it.

; ---------------------------------------------------------------------------
; Contract entry point
; ---------------------------------------------------------------------------

; AVAILABLE -(contrato emitido)-> WORKING, applying the hiring cost, and
; rolagem de incidente (executada aqui, oculta, no inicio de TRAVELING_TO).
; Returns false and changes nothing if the worker cannot accept a contract,
; the task/tier data cannot be read, or the player cannot afford it.
; asSourceId (D105 etapa 3, measurement round): when not empty, the contract
; goes to that source instead of a drawn one - it must be one of the hold's
; sources of the task's type. Only the test harness passes it; the panel path
; (WOSK_ControllerScript.RequestContract) never does.
; Fase 9, D137: when abConfirmOccupied is false (panel), an OCCUPIED-only hold is
; refused and no gold changes hands; with true (harness or confirmed panel) the
; contract is drawn from the occupied pool and incident chance comes from config
; (occupiedIncidentChance, default 0.50, clamped 0.01-0.60).
; Fase 17 B (D171): the answer, sent back to the panel by slot.
Function _Outcome(string asAction, string asCode, string asArg = "", Int aiNumber = 0)
    WOSK_PanelBridgeScript.ReportOutcome(asAction, GetID(), asCode, asArg, aiNumber)
EndFunction

; Fase 35 etapa 4 (D313, B5): abGuard = the player said yes to a bodyguard. A free guard
; assigned before is attached; the fee of the contract is added to what is charged and is its
; own line in the statement; the death slice of the table is a fifth. No free guard, or the
; cook (Q6): refused before any gold changes hands.
Bool Function IssueContract(string asTaskId, string asSourceId = "", Bool abConfirmOccupied = false, Bool abGuard = false)
    return _IssueContract(asTaskId, asSourceId, abConfirmOccupied, abGuard, "")
EndFunction

Bool Function IssueQuotedFirewood(string asToken, Bool abConfirmOccupied = false)
    if asToken == ""
        _Outcome("issue", "NO_DESTINATION", "quote_changed")
        return false
    endIf
    return _IssueContract("labor_firewood", "", abConfirmOccupied, false, asToken)
EndFunction

Bool Function _IssueContract(string asTaskId, string asSourceId = "", Bool abConfirmOccupied = false, Bool abGuard = false, string asQuoteToken = "")
    ; All issue paths (API, occupied gamble and escort) converge here. Existing
    ; contracts finish from saved data; this policy never enters completion.
    if !TaskAvailableInVersion(asTaskId)
        Debug.Trace("WOSK_WorkerAlias: VERSION-REFUSED task=" + asTaskId + " goldUnchanged=1 stockUnchanged=1")
        _Outcome("issue", "VERSION_UNAVAILABLE", "Not available in this version")
        return false
    endIf
    Actor worker = GetActorRef()
    if !worker
        Debug.Trace("WOSK_WorkerAlias: IssueContract(" + asTaskId + ") failed - alias is empty")
        _Outcome("issue", "EMPTY")
        return false
    endIf

    string lifecycle = StorageUtil.GetStringValue(worker, "WOSK_Lifecycle", LIFECYCLE_AVAILABLE)
    if lifecycle != LIFECYCLE_AVAILABLE || StorageUtil.GetStringValue(worker, "WOSK_Contract", CONTRACT_IDLE) != CONTRACT_IDLE
        Debug.Trace("WOSK_WorkerAlias: IssueContract refused, " + worker + " lifecycle=" + lifecycle)
        _Outcome("issue", "NOT_AVAILABLE", lifecycle)
        return false
    endIf

    if !RegionalLaborAllowed(asTaskId, WOSK_ControllerScript.WorkerHold(worker))
        _Outcome("issue", "HOLD", WOSK_ControllerScript.WorkerHold(worker))
        return false
    endIf
    string profession = _WorkerProfession(worker)
    string tier = StorageUtil.GetStringValue(worker, "WOSK_Tier", "apprentice")
    Int taskIndex = _FindTaskIndex(profession, asTaskId)
    if taskIndex < 0
        Debug.Trace("WOSK_WorkerAlias: IssueContract refused, unknown taskId=" + asTaskId + \
                     " for profession=" + profession)
        _Outcome("issue", "UNKNOWN_TASK", asTaskId)
        return false
    endIf
    if asTaskId == "labor_building_materials" && !BuildingOutputsValid(taskIndex)
        _Outcome("issue", "NO_VALUE", asTaskId)
        return false
    endIf
    string minTier = WOSK_Registry.GetTaskString(profession, taskIndex, "minTier", "apprentice")
    if !_MeetsMinTier(tier, minTier)
        Debug.Trace("WOSK_WorkerAlias: IssueContract refused, tier " + tier + " below minTier " + minTier)
        ; Fase 15: the refusal is said, not only logged - the panel locks the task,
        ; and a call from anywhere else (dialogue, harness) still gets the answer.
        Debug.Notification("Honest Work: this work needs a " + WOSK_Names.TierLabel(minTier) + " worker.")
        _Outcome("issue", "TIER", minTier)
        return false
    endIf
    ; D105: only in a hold with a source of the task's resource type - a worker
    ; never works in another hold.
    string resourceType = WOSK_Registry.GetTaskString(profession, taskIndex, "resourceType", "")
    ; Fase 24 (D223): the cook works only in the kitchen of the player's house he
    ; lives in - the source is that house's zone, never one picked at random. No
    ; house any more: refused, and said, before any gold changes hands.
    if WOSK_PlayerHouse.RequiresHouse(profession)
        string house = WOSK_PlayerHouse.WorkerHouse(worker)
        if house == ""
            Debug.Trace("WOSK_WorkerAlias: IssueContract refused, " + profession + " " + worker + " has no house of the player to work in (task=" + asTaskId + ")")
            Debug.Notification("Honest Work: " + WOSK_PlayerHouse.NeedsHouseText(worker.GetDisplayName()))
            _Outcome("issue", "SOURCE", "HOUSE")
            return false
        endIf
        string kitchen = WOSK_PlayerHouse.KitchenZone(house)
        if asSourceId != "" && asSourceId != kitchen
            Debug.Trace("WOSK_WorkerAlias: IssueContract refused, forced source '" + asSourceId + "' is not the kitchen of " + house + " (task=" + asTaskId + ")")
            _Outcome("issue", "SOURCE", "FORCED")
            return false
        endIf
        Debug.Trace("WOSK_WorkerAlias: IssueContract " + profession + " works at home: " + house + " -> source " + kitchen)
        asSourceId = kitchen
    endIf
    Int sourceCount = WOSK_Registry.CountHoldSources(SourceHold(), resourceType)
    if sourceCount <= 0
        Debug.Trace("WOSK_WorkerAlias: IssueContract refused, " + SourceHold() + " has no source of " + resourceType + \
                     " (task=" + asTaskId + ")")
        _Outcome("issue", "SOURCE", "NONE")
        return false
    endIf
    ; D105 etapa 2: the source is chosen among the hold's sources of the type, and
    ; its destination resolved, before any gold changes hands.
    ; D105 etapa 3 (decision B): only among the usable ones - a confirmed dungeon
    ; mine first, else a safe source - weighted by the veins each has left. None
    ; usable refuses the contract and tells the player why.
    string sourceId = ""
    Bool occupiedGamble = false
    if asSourceId == ""
        sourceId = WOSK_DepletionScript.PickSource(SourceHold(), resourceType, Utility.RandomFloat(0.0, 1.0))
        if sourceId == ""
            string reason = WOSK_DepletionScript.RefusalReason(SourceHold(), resourceType)
            if reason == "OCCUPIED" && abConfirmOccupied
                sourceId = WOSK_DepletionScript.PickOccupiedSource(SourceHold(), resourceType, Utility.RandomFloat(0.0, 1.0))
                if sourceId != ""
                    occupiedGamble = true
                    Debug.Trace("WOSK_WorkerAlias: IssueContract OCCUPIED gamble confirmed - source " + sourceId)
                endIf
            endIf
            if sourceId == ""
                Debug.Trace("WOSK_WorkerAlias: IssueContract refused, no usable " + SourceHold() + " source of " + resourceType + \
                             " (reason=" + reason + ", task=" + asTaskId + ")")
                Debug.Notification(WOSK_DepletionScript.RefusalMessage(reason, SourceHold(), resourceType))
                Int waitHours = 0
                if reason == "DEPLETED"
                    waitHours = WOSK_DepletionScript.HoursUntilBack(SourceHold(), resourceType)
                endIf
                _Outcome("issue", "SOURCE", reason, waitHours)
                return false
            endIf
        endIf
    else
        Int si = 0
        while si < sourceCount && sourceId == ""
            string candidate = WOSK_Registry.GetHoldSourceId(SourceHold(), resourceType, si)
            if candidate == asSourceId
                sourceId = candidate
            endIf
            si += 1
        endwhile
        if sourceId == ""
            Debug.Trace("WOSK_WorkerAlias: IssueContract refused, forced source '" + asSourceId + "' is not a " + \
                         SourceHold() + " source of " + resourceType + " (task=" + asTaskId + ")")
            _Outcome("issue", "SOURCE", "FORCED")
            return false
        endIf
        Debug.Trace("WOSK_WorkerAlias: IssueContract source forced by caller: " + sourceId + " (task=" + asTaskId + \
                    ", state=" + WOSK_DepletionScript.SourceStateOf(SourceHold(), sourceId, resourceType) + ")")
        ; A forced source skips the dungeon check (the harness and the probe
        ; measure there on purpose), not the veins it has left.
        if WOSK_DepletionScript.RemainingVeins(SourceHold(), sourceId, resourceType) <= 0
            ; Fase 33 etapa 8 (D1, V071): the refusal says which kitchen ran out and
            ; when it is back; the number of the outcome is that wait in hours.
            Int backHours = WOSK_DepletionScript.HoursToRecover(SourceHold(), sourceId, resourceType)
            Debug.Trace("WOSK_WorkerAlias: IssueContract refused, forced source '" + sourceId + "' has no vein of " + \
                         resourceType + " left, back in " + backHours + " h (task=" + asTaskId + ")")
            string kitchenHouse = WOSK_PlayerHouse.HouseOfKitchen(sourceId)
            if kitchenHouse != ""
                Debug.Notification(WOSK_PlayerHouse.KitchenWornOutText(kitchenHouse, backHours))
                _Outcome("issue", "SOURCE", "KITCHEN|" + kitchenHouse, backHours)
            else
                Debug.Notification(WOSK_DepletionScript.RefusalMessage("DEPLETED", SourceHold(), resourceType))
                _Outcome("issue", "SOURCE", "DEPLETED", backHours)
            endIf
            return false
        endIf
    endIf
    ObjectReference destination = _ResolveFormRef(WOSK_Registry.GetHoldSourceString(SourceHold(), sourceId, "destination", "")) as ObjectReference
    if !destination && !WOSK_Guards.TaskHasNoEscort(asTaskId)
        _Outcome("issue", "NO_DESTINATION")
        return false
    endIf
    Bool exteriorRoute = profession == "herbalist" && asTaskId == "herb_common"
    if exteriorRoute
        if !destination || !destination.GetParentCell() || destination.GetParentCell().IsInterior() || !_HomeTarget(worker)
            _Outcome("issue", "NO_DESTINATION", "exterior_route")
            return false
        endIf
    endIf
    Bool atStump = false
    Float stumpDist = 0.0
    Float[] stumpEstimate = new Float[5]
    if WOSK_Guards.TaskHasNoEscort(asTaskId)
        stumpEstimate = FirewoodEstimate()
        Int choice = stumpEstimate[0] as Int
        string problem = WOSK_Stump.BlockProblem(choice)
        if asQuoteToken != ""
            if asQuoteToken != _firewoodQuoteToken || _firewoodQuoteHome != _HomeTarget(worker) || !_firewoodQuoteParts
                problem = "quote_changed"
            elseIf _firewoodQuoteParts.Length != stumpEstimate.Length
                problem = "quote_changed"
            elseIf _firewoodQuoteParts[0] != stumpEstimate[0] || _firewoodQuoteParts[2] != stumpEstimate[2] || _firewoodQuoteParts[3] != stumpEstimate[3] || _firewoodQuoteParts[5] != stumpEstimate[5]
                problem = "quote_changed"
            endIf
        endIf
        if stumpEstimate[0] < 0.0 || (problem != "" && problem != "temporary_unavailable")
            Debug.Trace("WOSK_WorkerAlias: STUMP-REFUSED build=F37E3 reason=" + problem + " quote=" + asQuoteToken + " goldUnchanged=1 stateUnchanged=1")
            Debug.Notification("Honest Work: firewood route refused (" + problem + "). No gold charged. Reopen Contracts for a fresh quote.")
            _Outcome("issue", "NO_DESTINATION", problem)
            return false
        endIf
        stumpDist = stumpEstimate[1]
        destination = WOSK_Stump.ResolveBlock(choice)
        atStump = true
        Debug.Trace("WOSK_WorkerAlias: STUMP-ESCOLHIDO build=F37E3 task=" + asTaskId + " chosen=" + JsonUtil.StringListGet(WOSK_Stump.DataFile(), "stumplabel", choice) + " block=" + destination + " travelDist=" + stumpDist + " quote=" + asQuoteToken)
    endIf

    Float batchMin = WOSK_Registry.GetTaskFloat(profession, taskIndex, "batchMin", 0.0)
    Float batchMax = WOSK_Registry.GetTaskFloat(profession, taskIndex, "batchMax", 0.0)
    Float basePricePerUnit = _TaskUnitPrice(profession, taskIndex)
    Float priceMultiplier = WOSK_Registry.GetTaskFloat(profession, taskIndex, "priceMultiplier", 1.0)
    if basePricePerUnit <= 0.0
        Debug.Trace("WOSK_WorkerAlias: IssueContract refused, no output of task=" + asTaskId + " has a value in game")
        _Outcome("issue", "NO_VALUE")
        return false
    endIf
    ; Fase 15 (D159): the cook buys the ingredients; their value enters the
    ; price at cost, per expected unit. 0.0 for every other task.
    Float ingredientCost = TaskIngredientCost(profession, taskIndex)
    if ingredientCost < 0.0
        Debug.Trace("WOSK_WorkerAlias: IssueContract refused, an ingredient of task=" + asTaskId + " does not resolve in game")
        Debug.Notification("Honest Work: the ingredients for this work are not available.")
        _Outcome("issue", "INGREDIENTS")
        return false
    endIf

    ; D105 etapa 3: the contract reserves the veins for the largest batch the tier
    ; can roll, never more than the source has left, and the player pays only for
    ; what the reserved veins hold. Fase 15: at a zone a slot is one unit of
    ; output (SourceUnitsPerSlot 1.0) and the same arithmetic reserves units.
    Float unitsPerVein = WOSK_DepletionScript.SourceUnitsPerSlot(SourceHold(), sourceId, profession, taskIndex)
    Float yieldMultiplier = WOSK_Registry.GetTierFloat(profession, tier, "yieldMultiplier", 1.0)
    ; Fase 15: the hunter's bow multiplies the batch. Read once, here,
    ; and stored with the contract (WOSK_ContractGear); the settlement reads the
    ; stored value, never the inventory. The cost below does not move.
    ; Fase 30 (D242): what the hunter owns goes on before it is read (a bow he could not
    ; take while unloaded); the read is of what is equipped.
    if profession == "hunter"
        WOSK_Outfits.Reconcile(worker, profession)
    endIf
    Float gearMultiplier = _GearMultiplier(worker, profession, taskIndex)
    yieldMultiplier = yieldMultiplier * gearMultiplier
    Int remainingVeins = WOSK_DepletionScript.RemainingVeins(SourceHold(), sourceId, resourceType)
    if asTaskId == "labor_building_materials" && remainingVeins < 7
        _Outcome("issue", "DEPLETED", sourceId)
        return false
    endIf
    Int reservedVeins = WOSK_DepletionScript.VeinsToReserve(batchMax, yieldMultiplier, unitsPerVein, remainingVeins)
    Float expectedUnits = WOSK_DepletionScript.CappedExpectedUnits(batchMin, batchMax, unitsPerVein, reservedVeins)
    ; D104: no hiringFee here - it is paid once, on hiring.
    ; Fase 33 etapa 10 (F1, V073): the charge is ContractCost, the same sum the panel shows as
    ; "Contract: ~X-Y gold" (ui-prisma model.contractCost; vectors in
    ; plugin-skse/tests/fixtures/contract_cost_vectors.txt), and it is logged for every task.
    Int costGold = ContractCost(expectedUnits, basePricePerUnit, priceMultiplier, ingredientCost)
    Debug.Trace("WOSK_WorkerAlias: IssueContract cost " + costGold + " gold = ceil(" + expectedUnits + " unit(s) x (reference " + basePricePerUnit + \
                " x multiplier " + priceMultiplier + " + ingredients " + ingredientCost + ")) task=" + asTaskId + " tier=" + tier)

    ; Fase 35 etapa 4 (D313, B2, B5, Q6): the guard and his fee, decided before the gold moves.
    Actor guard = None
    Int guardFee = 0
    if abGuard
        if profession == "cook"
            Debug.Trace("WOSK_WorkerAlias: IssueContract refused, the cook has no escort (task=" + asTaskId + ")")
            _Outcome("issue", "NO_GUARD", "COOK")
            return false
        endIf
        ; Fase 35 etapa 10 (D319): by contract, not only by profession.
        if WOSK_Guards.TaskHasNoEscort(asTaskId)
            Debug.Trace("WOSK_WorkerAlias: IssueContract refused, the contract has no escort (task=" + asTaskId + ")")
            Debug.Notification("Honest Work: firewood is cut in town, no bodyguard needed.")
            _Outcome("issue", "NO_GUARD", "CONTRACT")
            return false
        endIf
        guard = WOSK_Guards.FreeGuard()
        if !guard
            Debug.Trace("WOSK_WorkerAlias: IssueContract refused, no free bodyguard (task=" + asTaskId + ")")
            Debug.Notification("Honest Work: you have no free bodyguard.")
            _Outcome("issue", "NO_GUARD", "FREE")
            return false
        endIf
        guardFee = WOSK_Guards.ContractFee(costGold)
        Debug.Trace("WOSK_WorkerAlias: IssueContract bodyguard " + guard + " fee " + guardFee + " gold (contract " + costGold + ")")
    endIf
    Int totalGold = costGold + guardFee

    Actor player = Game.GetPlayer()
    Form goldForm = Game.GetFormFromFile(0x0000000F, "Skyrim.esm")
    if player.GetItemCount(goldForm) < totalGold
        Debug.Trace("WOSK_WorkerAlias: IssueContract refused, player has " + player.GetItemCount(goldForm) + \
                     " gold, needs " + totalGold)
        _Outcome("issue", "GOLD", "" + player.GetItemCount(goldForm), totalGold)
        return false
    endIf
    ObjectReference stumpHome = _HomeTarget(worker)
    ObjectReference routeProxy = None
    if atStump && !destination
        destination = WOSK_Stump.TravelProxy(_HomeTarget(worker), stumpEstimate[0] as Int)
        if !destination
            Debug.Trace("WOSK_WorkerAlias: STUMP-REFUSED reason=no_route_proxy goldUnchanged=1 stateUnchanged=1")
            Debug.Notification("Honest Work: the firewood route has no exterior waypoint. No gold charged.")
            _Outcome("issue", "NO_DESTINATION", "no_route_proxy")
            return false
        endIf
        routeProxy = destination
        if StorageUtil.GetStringValue(worker, "WOSK_Lifecycle", LIFECYCLE_AVAILABLE) != LIFECYCLE_AVAILABLE || _HomeTarget(worker) != stumpHome || (asQuoteToken != "" && asQuoteToken != _firewoodQuoteToken)
            routeProxy.Delete()
            _Outcome("issue", "NO_DESTINATION", "worker_or_home_changed")
            return false
        endIf
    endIf
    if routeProxy
        if player.GetItemCount(goldForm) < totalGold
            routeProxy.Delete()
            _Outcome("issue", "GOLD", "" + player.GetItemCount(goldForm), totalGold)
            return false
        endIf
        StorageUtil.SetFormValue(worker, "WOSK_StumpProxy", routeProxy)
    endIf
    player.RemoveItem(goldForm, totalGold)
    ; Fase 28 conserto 1 (D238, V060): the cook does not set out, he cooks at home;
    ; "on the way" is never said of him.
    if profession == "cook"
        Debug.Notification("Honest Work: contract issued for " + costGold + " gold. " + worker.GetDisplayName() + " is preparing the meal.")
    elseIf guard
        Debug.Notification("Honest Work: contract issued for " + costGold + " gold, plus " + guardFee + " for " + guard.GetDisplayName() + " as bodyguard.")
    else
        Debug.Notification("Honest Work: contract issued for " + costGold + " gold.")
    endIf
    ; Fase 17 (D168): the panel's gold-spent counter and statement line.
    WOSK_LedgerScript.RecordIssued(worker, asTaskId, costGold)
    if guard
        ; B6: the fee is its own line, apart from the cost of the contract.
        WOSK_LedgerScript.RecordGuardFee(worker, guard, asTaskId, guardFee)
    endIf
    if occupiedGamble
        _Outcome("issue", "ISSUED", "OCCUPIED", totalGold)
    elseIf profession == "cook"
        _Outcome("issue", "ISSUED", "COOK", totalGold)
    elseIf guard
        _Outcome("issue", "ISSUED", "GUARD", totalGold)
    else
        _Outcome("issue", "ISSUED", "", totalGold)
    endIf

    StorageUtil.SetFormValue(worker, "WOSK_ContractHome", _HomeTarget(worker))
    StorageUtil.SetIntValue(worker, "WOSK_ContractNativeHome", _NativeHome(worker) as Int)
    StorageUtil.SetIntValue(worker, "WOSK_ContractHomeFrozen", 1)
    StorageUtil.SetStringValue(worker, "WOSK_ContractHold", WOSK_ControllerScript.WorkerHold(worker))
    StorageUtil.SetStringValue(worker, "WOSK_TaskId", asTaskId)
    StorageUtil.SetStringValue(worker, "WOSK_ContractSource", sourceId)
    StorageUtil.SetFormValue(worker, "WOSK_ContractDestination", destination)
    StorageUtil.SetIntValue(worker, "WOSK_ContractStump", atStump as Int)
    StorageUtil.SetStringValue(worker, "WOSK_ContractResourceType", resourceType)
    StorageUtil.SetIntValue(worker, "WOSK_ContractVeins", reservedVeins)
    StorageUtil.SetFloatValue(worker, "WOSK_ContractGear", gearMultiplier)
    WOSK_DepletionScript.Reserve(SourceHold(), sourceId, resourceType, reservedVeins)
    StorageUtil.SetStringValue(worker, "WOSK_Lifecycle", LIFECYCLE_WORKING)
    StorageUtil.SetStringValue(worker, "WOSK_Contract", CONTRACT_TRAVELING_TO)
    WOSK_WorkerState.Mirror(worker, CONTRACT_TRAVELING_TO)
    StorageUtil.SetIntValue(worker, "WOSK_EncounterResolved", 0)
    ; Fase 25 (D227): miner and hunter put the CC backpack on for the contract;
    ; _AdvanceTo takes it off when the contract goes back to IDLE.
    WOSK_Backpack.Wear(worker, profession)

    ; Incident roll, hidden, once, right now.
    ; Fase 9, D137: occupied gamble replaces the table chance with config (0.50, clamped).
    Float chanceFinal = 0.0
    if occupiedGamble
        chanceFinal = WOSK_Registry.GetOccupiedIncidentChance()
        if chanceFinal < 0.01
            chanceFinal = 0.01
        elseIf chanceFinal > 0.60
            chanceFinal = 0.60
        endIf
        Debug.Trace("WOSK_WorkerAlias: occupied gamble chance=" + chanceFinal + " source=" + sourceId)
    else
        Float taskIncidentChance = WOSK_Registry.GetTaskFloat(profession, taskIndex, "incidentChance", 0.05)
        Float tierIncidentModifier = WOSK_Registry.GetTierFloat(profession, tier, "incidentModifier", 0.0)
        Int previousMinorInjuries = StorageUtil.GetIntValue(worker, "WOSK_MinorInjuries", 0)
        Float armorValueTotal = worker.GetActorValue("DamageResist")
        ; Fase 30 (D243): the hunter's armor is worth what its TIER says (00_core.json,
        ; armorGearReduction), read from what he wears; DamageResist is not counted for
        ; him, or the same armor would pay twice.
        Float armorReduction = 0.0
        if profession == "hunter"
            armorValueTotal = 0.0
            armorReduction = WOSK_Gear.ArmorReduction(worker, profession)
        endIf
        ; // ASSUMPTION: no spec defines what "valor_armadura_total" measures.
        ; DamageResist (confirmed real AV, commented usage in the real Bethesda
        ; script DLC2AshShellScript.psc) is a single native call that already
        ; scales roughly to the /2000 divisor's 0-0.15 cap for a fully armored
        ; actor, without needing to enumerate biped armor slots.
        chanceFinal = _ComputeIncidentChance(taskIncidentChance, tierIncidentModifier, previousMinorInjuries, armorValueTotal)
        if armorReduction > 0.0
            chanceFinal = chanceFinal - armorReduction
            if chanceFinal < 0.01
                chanceFinal = 0.01
            endIf
            Debug.Trace("WOSK_WorkerAlias: hunter armor lowers the incident chance by " + armorReduction + " -> " + chanceFinal)
        endIf
    endIf

    ; Fase 35 etapa 10 (D319): the block is in town; no incident there (reversible by the maintainer).
    if atStump
        chanceFinal = 0.0
    endIf
    Float roll = Utility.RandomFloat(0.0, 1.0)
    string outcome = OUTCOME_SUCCESS
    if roll <= chanceFinal
        string contractType = WOSK_Registry.GetTaskString(profession, taskIndex, "contractType", "collection")
        Float roll2 = Utility.RandomFloat(0.0, 1.0)
        ; Fase 35 etapa 4 (B4, B7): with a guard the table is the guarded one, a fifth of the
        ; death slice (data); the chance of an incident above is untouched, occupied or not.
        outcome = _ResolveOutcome(WOSK_Guards.OutcomeTableFor(contractType, guard != None), roll2)
    endIf
    StorageUtil.SetStringValue(worker, "WOSK_IncidentOutcome", outcome)

    Float taskHours = WOSK_Registry.GetTaskFloat(profession, taskIndex, "hours", 24.0)
    ; Fase 9 (D136): tier speed bonus applied once at issue, before storing.
    Float durationMultiplier = WOSK_Registry.GetTierFloat(profession, tier, "durationMultiplier", 1.0)
    if durationMultiplier <= 0.0 || durationMultiplier > 1.0
        durationMultiplier = 1.0
    endIf
    ; Fase 33 etapa 6 (D277, V069 A3): whole hours, the same sum the panel shows.
    Float finalHours = WholeHours(taskHours, durationMultiplier)
    ; Fase 35 etapa 11 (D320): firewood = the way out + one working hour (x the tier multiplier) + the
    ; way back, the legs from the distance to the block; not rounded to whole hours. Other tasks: as before.
    StorageUtil.UnsetFloatValue(worker, "WOSK_StumpLegOut")
    StorageUtil.UnsetFloatValue(worker, "WOSK_StumpWork")
    StorageUtil.UnsetIntValue(worker, "WOSK_StumpWait")
    StorageUtil.UnsetIntValue(worker, "WOSK_StumpHomeWalk")
    if atStump
        finalHours = stumpEstimate[4]
        StorageUtil.SetFloatValue(worker, "WOSK_StumpLegOut", stumpEstimate[2])
        StorageUtil.SetFloatValue(worker, "WOSK_StumpWork", stumpEstimate[3])
        StorageUtil.SetFloatValue(worker, "WOSK_StumpWorkStart", -1.0)
        StorageUtil.SetIntValue(worker, "WOSK_StumpRouteVersion", 3)
        StorageUtil.SetIntValue(worker, "WOSK_StumpChoicePlusOne", (stumpEstimate[0] as Int) + 1)
        StorageUtil.SetIntValue(worker, "WOSK_StumpFormID", JsonUtil.IntListGet(WOSK_Stump.DataFile(), "stumpformid", stumpEstimate[0] as Int))
        StorageUtil.SetStringValue(worker, "WOSK_StumpIdentity", JsonUtil.StringListGet(WOSK_Stump.DataFile(), "stumplabel", stumpEstimate[0] as Int))
        StorageUtil.UnsetStringValue(worker, "WOSK_StumpFailure")
        StorageUtil.UnsetIntValue(worker, "WOSK_StumpFailureReturn")
        StorageUtil.UnsetIntValue(worker, "WOSK_FailureArrivalClaim")
        StorageUtil.UnsetStringValue(worker, "WOSK_StumpResolveStatus")
        StorageUtil.UnsetIntValue(worker, "WOSK_StumpLateLogged")
        StorageUtil.SetFormValue(worker, "WOSK_StumpContractHome", _HomeTarget(worker))
        WOSK_WorkerState.RouteBegin(worker, worker, destination, _HomeTarget(worker), stumpEstimate[3], stumpEstimate[2], stumpEstimate[5])
        Debug.Trace("WOSK_WorkerAlias: STUMP-APPLIED build=F37E3 quote=" + asQuoteToken + " chosen=" + StorageUtil.GetStringValue(worker, "WOSK_StumpIdentity", "") + " unit=game_hours dist2D=" + stumpDist + " legOut=" + stumpEstimate[2] + " work=" + stumpEstimate[3] + " legBack=" + stumpEstimate[5] + " total=" + finalHours + " displayMinutes=" + Math.Ceiling(finalHours * 60.0))
    else
        StorageUtil.UnsetIntValue(worker, "WOSK_StumpRouteVersion")
    endIf
    StorageUtil.UnsetIntValue(worker, "WOSK_ExteriorRoute")
    if exteriorRoute
        StorageUtil.SetIntValue(worker, "WOSK_ExteriorRoute", 1)
        StorageUtil.UnsetStringValue(worker, "WOSK_StumpFailure")
        StorageUtil.UnsetIntValue(worker, "WOSK_StumpFailureReturn")
        StorageUtil.UnsetIntValue(worker, "WOSK_FailureArrivalClaim")
        StorageUtil.SetFormValue(worker, "WOSK_StumpContractHome", _HomeTarget(worker))
        ; Travel estimates are unavailable across interiors; never sell them as work.
        WOSK_WorkerState.RouteBegin(worker, worker, destination, _HomeTarget(worker), finalHours, -1.0, -1.0)
        Debug.Trace("WOSK-ROUTE pilot=herb_common phase=TRAVELING_TO destination=" + destination + " workHours=" + finalHours)
    endIf
    if outcome != OUTCOME_SUCCESS
        Float timingRoll = Utility.RandomFloat(0.0, 1.0)
        Float momentoIncidente = (0.2 + timingRoll * 0.6) * finalHours
        StorageUtil.SetFloatValue(worker, "WOSK_IncidentEventGameTime", Utility.GetCurrentGameTime() * 24.0 + momentoIncidente)
    else
        StorageUtil.UnsetFloatValue(worker, "WOSK_IncidentEventGameTime")
    endIf

    Debug.Trace("WOSK_WorkerAlias: contract issued - worker=" + worker + " profession=" + profession + \
                " task=" + asTaskId + " tier=" + tier + " unitPrice=" + basePricePerUnit + " cost=" + costGold + " chanceFinal=" + chanceFinal + \
                " rolledOutcome=" + outcome + " hours=" + taskHours + " durationMultiplier=" + durationMultiplier + " finalHours=" + finalHours + " source=" + sourceId + " destination=" + destination + \
                " veinsLeft=" + remainingVeins + " veinsReserved=" + reservedVeins + " unitsPerVein=" + unitsPerVein + " expectedUnits=" + expectedUnits, 0)

    if profession == "cook"
        ; Fase 28 (D234): the cook does not travel. He cooks at the pot of his
        ; house until the contract ends; without a pot he stays on the home
        ; sandbox. The legs below still run, as the clock only.
        WOSK_PlayerHouse.StartCooking(worker)
        WOSK_PlayerHouse.ProbeCooking(worker, "start")
        StorageUtil.SetIntValue(worker, "WOSK_CookProbeN", 0)
        RegisterForSingleUpdate(15.0)
    else
        ObjectReference firstTarget = destination
        Cell departureCell = worker.GetParentCell()
        if atStump && (WOSK_Stump.HouseOfHome(_HomeTarget(worker)) == "tundra_homestead" || WOSK_Stump.IsHallHome(_HomeTarget(worker))) && departureCell && departureCell.IsInterior()
            firstTarget = _PrepareFirewoodExit(worker)
        endIf
        if firstTarget
            _SetTravelTarget(worker, firstTarget)
            _TraceFirewoodExit(worker, "target-before-package")
            ; D223: the home sandbox off first - same priority as the travel package.
            WOSK_PlayerHouse.LeaveHome(worker)
            ActorUtil.AddPackageOverride(worker, _TravelPackage(), 30, 0)
        else
            _TraceFirewoodExit(worker, "no-approach-package-skipped")
        endIf
        if guard
            ; Fase 35 etapa 4 (D313): he walks with the worker out, at work and back.
            WOSK_Guards.Attach(worker, guard)
        endIf
        ; Fase 32 (D253): "Traveling out" waits for the worker to leave the cell of
        ; the order. The cell is stored and compared in real time (see OnUpdate).
        StorageUtil.SetIntValue(worker, "WOSK_Departed", 0)
        StorageUtil.SetFormValue(worker, "WOSK_IssueCell", worker.GetParentCell())
        StorageUtil.SetFloatValue(worker, "WOSK_IssueRealTime", Utility.GetCurrentRealTime())
        StorageUtil.SetIntValue(worker, "WOSK_DepartProbeN", 0)
        ; Fase 35 etapa 14 (D323): the guaranteed way out starts from zero at every issue.
        if StorageUtil.GetIntValue(worker, "WOSK_ExitWalk", 0) == 0
            StorageUtil.SetIntValue(worker, "WOSK_ExitStep", 0)
            StorageUtil.UnsetFormValue(worker, "WOSK_ExitDoor")
        elseIf firstTarget
            worker.EvaluatePackage()
            _TraceFirewoodExit(worker, "package-installed")
        endIf
        RegisterForSingleUpdate(2.0)
    endIf
    _TracePosition(worker, "contract issued")
    ; The contract clock: when it started and how long it was sold for. The
    ; legs are read off these two, not counted one per timer firing.
    StorageUtil.SetFloatValue(worker, "WOSK_ContractStartHours", Utility.GetCurrentGameTime() * 24.0)
    StorageUtil.SetFloatValue(worker, "WOSK_ContractTaskHours", finalHours)
    if atStump || exteriorRoute
        UnregisterForUpdateGameTime()
    else
        _ArmContractTimer(worker, CONTRACT_TRAVELING_TO)
    endIf
    ; Fase 26: the contract state above is written without _AdvanceTo, so nothing
    ; pushed the panel and the row kept saying 'Awaiting work' after the order.
    WOSK_PanelBridgeScript.PushPanelState()
    return true
EndFunction

; Fase 33 etapa 6 (D277, V069 A3): the length a contract is sold for, in WHOLE hours and
; at least one. hours x multiplier, rounded half up (the 0.0001 over the half keeps an
; exact x.5 on the same side here and in the panel, model.ts hoursFor). A contract
; already running keeps the hours stored at its issue (WOSK_ContractTaskHours).
Float Function WholeHours(Float afHours, Float afMultiplier) global
    Float whole = Math.Floor(afHours * afMultiplier + 0.5001) as Float
    if whole < 1.0
        whole = 1.0
    endIf
    return whole
EndFunction

Float[] Function FirewoodEstimate()
    Actor worker = GetActorRef()
    string profession = _WorkerProfession(worker)
    string tier = StorageUtil.GetStringValue(worker, "WOSK_Tier", "apprentice")
    Float multiplier = WOSK_Registry.GetTierFloat(profession, tier, "durationMultiplier", 1.0)
    Int taskIndex = WOSK_Registry.FindTaskIndex(profession, "labor_firewood")
    Float workHours = WOSK_Registry.GetTaskFloat(profession, taskIndex, "hours", -1.0)
    if multiplier <= 0.0 || multiplier > 1.0
        multiplier = 1.0
    endIf
    return WOSK_Stump.EstimateRoute(worker, _HomeTarget(worker), workHours * multiplier)
EndFunction

string _firewoodQuoteToken = ""
ObjectReference _firewoodQuoteHome = None
Float[] _firewoodQuoteParts

; The token is echoed through the existing transport; responses from an earlier opening
; cannot enable an issue. A quote never creates a proxy, reserves a source or charges gold.
Function PushFirewoodQuote(Int aiSlot, string asToken = "")
    Actor worker = GetActorRef()
    Float[] estimate = FirewoodEstimate()
    string problem = WOSK_Stump.BlockProblem(estimate[0] as Int)
    string code = "NO_SELECTION"
    Int minutes = 0
    if estimate[0] >= 0.0
        minutes = Math.Ceiling(estimate[4] * 60.0) as Int
        if problem == ""
            code = "READY"
        elseIf problem == "temporary_unavailable"
            code = "DEFERRED"
        endIf
    endIf
    _firewoodQuoteToken = asToken
    _firewoodQuoteHome = _HomeTarget(worker)
    _firewoodQuoteParts = estimate
    string chosen = ""
    if estimate[0] >= 0.0
        chosen = JsonUtil.StringListGet(WOSK_Stump.DataFile(), "stumplabel", estimate[0] as Int)
    endIf
    string routeFailure = StorageUtil.GetStringValue(worker, "WOSK_StumpFailure", "")
    if routeFailure != ""
        code = "ROUTE_FAILED"
        problem = routeFailure
    endIf
    string parts = estimate[1] + "|" + estimate[2] + "|" + estimate[3] + "|" + estimate[4] + "|" + asToken + "|" + WOSK_Stump.HouseOfHome(_firewoodQuoteHome) + "|" + chosen + "|" + problem + "|" + estimate[5] + "|work_route_v1"
    Debug.Trace("WOSK_WorkerAlias: STUMP-QUOTE build=F37E3 slot=" + aiSlot + " token=" + asToken + " home=" + _firewoodQuoteHome + " playerCell=" + Game.GetPlayer().GetParentCell() + " chosen=" + chosen + " status=" + code + " parts=" + parts + " displayMinutes=" + minutes)
    WOSK_Stump.ResolveBlock(estimate[0] as Int)
    WOSK_Panel.SetOutcome("firewoodquote", aiSlot, code, parts, minutes)
EndFunction

; Failure returns to the frozen contract home, with no production completion.
; A home sandbox owns the actor before cutting/travel is removed. Travel has
; higher priority while returning; neither override forces combat to be ignored.
Function _StumpRouteFailed(Actor akWorker, string asReason)
    if GetActorRef() != akWorker || akWorker.IsDead()
        return
    endIf
    if StorageUtil.GetStringValue(akWorker, "WOSK_StumpFailure", "") == ""
        StorageUtil.SetStringValue(akWorker, "WOSK_StumpFailure", asReason)
        Debug.Trace("WOSK_WorkerAlias: STUMP-FAILED build=F37E12 reason=" + asReason + " worker=" + akWorker + " pickup=0 " + _WhereString(akWorker))
        Debug.Notification("Honest Work: work route failed (" + asReason + "). Returning without a batch.")
        _Outcome("route", "FAILED", asReason + "; returning without a batch")
    endIf
    _StumpFailureReturnTick(akWorker)
EndFunction

; Also adopts a saved F37E11 failure. Never substitutes the source destination
; or falls back to a different home when the frozen return target is unavailable.
Function _StumpFailureReturnTick(Actor akWorker)
    string reason = StorageUtil.GetStringValue(akWorker, "WOSK_StumpFailure", "")
    string contract = StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE)
    if GetActorRef() != akWorker || akWorker.IsDead() || reason == "" || (StorageUtil.GetIntValue(akWorker, "WOSK_StumpRouteVersion", 0) < 2 && StorageUtil.GetIntValue(akWorker, "WOSK_ExteriorRoute", 0) != 1)
        return
    endIf
    if contract != CONTRACT_TRAVELING_TO && contract != CONTRACT_WORKING && contract != CONTRACT_TRAVELING_BACK
        return
    endIf
    if StorageUtil.GetIntValue(akWorker, "WOSK_FailureArrivalClaim", 0) > 0
        return
    endIf
    ObjectReference homeRef = StorageUtil.GetFormValue(akWorker, "WOSK_StumpContractHome", None) as ObjectReference
    Package holdPackage = WOSK_PlayerHouse.HomeSandbox()
    Package travelPackage = _TravelPackage()
    Bool canReturn = homeRef && !homeRef.IsDeleted() && !homeRef.IsDisabled() && homeRef.GetParentCell() && travelPackage
    Int previous = StorageUtil.GetIntValue(akWorker, "WOSK_StumpFailureReturn", 0)
    Int nextState = 1
    if !canReturn
        nextState = 2
    endIf
    if previous != nextState || (canReturn && akWorker.GetLinkedRef(_TravelKeyword()) != homeRef)
        ; The non-targeted sandbox remains under the travel override throughout.
        ActorUtil.AddPackageOverride(akWorker, holdPackage, 30, 0)
        _ClearFirewoodExit(akWorker)
        _ClearCutRecovery(akWorker)
        UnregisterForUpdateGameTime()
        StorageUtil.UnsetFloatValue(akWorker, "WOSK_IncidentEventGameTime")
        StorageUtil.SetIntValue(akWorker, "WOSK_StumpFailureReturn", nextState)
        if canReturn
            _SetTravelTarget(akWorker, homeRef)
            ActorUtil.AddPackageOverride(akWorker, travelPackage, 40, 0)
        else
            ActorUtil.RemovePackageOverride(akWorker, travelPackage)
            _SetTravelTarget(akWorker, None)
        endIf
        ; StopUse only clears a link still owned by the cutting attempt.
        WOSK_Stump.StopUse(akWorker)
        ActorUtil.RemovePackageOverride(akWorker, _SandboxPackage())
        if StorageUtil.GetIntValue(akWorker, "WOSK_RouteClockVersion", 0) == 1
            WOSK_WorkerState.RouteMark(akWorker, "TRAVELING_BACK")
        endIf
        _AdvanceTo(akWorker, CONTRACT_TRAVELING_BACK, false)
        akWorker.EvaluatePackage()
        Debug.Trace("WOSK_WorkerAlias: STUMP-FAILURE-RETURN build=F37E12 worker=" + akWorker + " reason=" + reason + " returnState=" + nextState + " contract=TRAVELING_BACK home=" + homeRef + " travel=" + travelPackage + " hold=" + holdPackage + " package=" + akWorker.GetCurrentPackage() + " pickup=0 " + _WhereString(akWorker))
        if !canReturn
            Debug.Notification("Honest Work: return blocked (" + reason + "). Home unavailable; worker remains employed. Release to cancel.")
            _Outcome("route", "FAILED", reason + "; home unavailable; release to cancel")
        endIf
        WOSK_PanelBridgeScript.PushPanelState()
    endIf
    if GetActorRef() != akWorker || StorageUtil.GetStringValue(akWorker, "WOSK_StumpFailure", "") != reason
        return
    endIf
    if canReturn && _SameSpace(akWorker, homeRef) && akWorker.GetDistance(homeRef) <= HOME_ARRIVAL_RADIUS_UNITS
        _FinishStumpFailure(akWorker)
        return
    endIf
    if WOSK_Guards.GuardOf(akWorker)
        WOSK_Guards.Tick(akWorker)
    endIf
    RegisterForSingleUpdate(2.0)
EndFunction

; Claim survives reentry/load until the next issued contract. It is set before
; any latent cleanup. The cancellation settlement consumes only unused reserves;
; no gold refund, batch roll, delivery, successful-contract count or level award.
Function _FinishStumpFailure(Actor akWorker)
    if GetActorRef() != akWorker || akWorker.IsDead() || StorageUtil.GetStringValue(akWorker, "WOSK_StumpFailure", "") == "" || StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE) != CONTRACT_TRAVELING_BACK
        return
    endIf
    if StorageUtil.AdjustIntValue(akWorker, "WOSK_FailureArrivalClaim", 1) != 1
        return
    endIf
    string reason = StorageUtil.GetStringValue(akWorker, "WOSK_StumpFailure", "")
    ActorUtil.AddPackageOverride(akWorker, WOSK_PlayerHouse.HomeSandbox(), 30, 0)
    ActorUtil.RemovePackageOverride(akWorker, _TravelPackage())
    _SetTravelTarget(akWorker, None)
    _AdvanceTo(akWorker, CONTRACT_IDLE, false)
    if GetActorRef() != akWorker
        return
    endIf
    _ReleaseContractVeins(akWorker, "firewood failed: " + reason)
    _UnwatchThreat(akWorker)
    StorageUtil.UnsetFormValue(akWorker, "WOSK_EncounterThreat")
    StorageUtil.UnsetIntValue(akWorker, "WOSK_PendingDeliveryQty")
    _ClearContractClock(akWorker)
    WOSK_Guards.Detach(akWorker, "firewood failed, returned home")
    if GetActorRef() != akWorker
        return
    endIf
    ; Keep the worker busy until latent guard cleanup has finished.
    StorageUtil.SetStringValue(akWorker, "WOSK_Lifecycle", LIFECYCLE_AVAILABLE)
    akWorker.EvaluatePackage()
    Debug.Trace("WOSK_WorkerAlias: STUMP-FAILURE-ARRIVED build=F37E12 worker=" + akWorker + " reason=" + reason + " contract=IDLE lifecycle=AVAILABLE pickup=0 wait=" + WOSK_PlayerHouse.HomeSandbox() + " package=" + akWorker.GetCurrentPackage() + " " + _WhereString(akWorker))
    Debug.Notification("Honest Work: " + akWorker.GetDisplayName() + " returned without a batch (" + reason + "). Ready for a new order.")
    _Outcome("route", "FAILED", reason + "; returned without a batch; ready for a new order")
    WOSK_PanelBridgeScript.PushPanelState()
EndFunction

; Poll actual arrival. The estimate never grants a batch or starts cutting in transit.
Function _StumpRouteTick(Actor akWorker)
    string contract = StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE)
    if contract != CONTRACT_TRAVELING_TO && contract != CONTRACT_WORKING && contract != CONTRACT_TRAVELING_BACK
        return
    endIf
    if StorageUtil.GetStringValue(akWorker, "WOSK_StumpFailure", "") != ""
        _StumpFailureReturnTick(akWorker)
        return
    endIf
    Float elapsed = _ContractElapsedHours(akWorker)
    if elapsed >= _ContractTaskHours(akWorker) && StorageUtil.GetIntValue(akWorker, "WOSK_StumpLateLogged", 0) == 0
        StorageUtil.SetIntValue(akWorker, "WOSK_StumpLateLogged", 1)
        Debug.Trace("WOSK_WorkerAlias: STUMP-DELAY state=" + contract + " elapsedGameHours=" + elapsed + " pickup=0 " + _WhereString(akWorker))
    endIf
    if contract == CONTRACT_TRAVELING_TO
        _DepartureProbe(akWorker)
        if StorageUtil.GetStringValue(akWorker, "WOSK_StumpFailure", "") != ""
            return
        endIf
        ObjectReference blockRef = StorageUtil.GetFormValue(akWorker, "WOSK_ContractDestination", None) as ObjectReference
        if StorageUtil.GetIntValue(akWorker, "WOSK_StumpRouteVersion", 0) >= 3
            Int choice = StorageUtil.GetIntValue(akWorker, "WOSK_StumpChoicePlusOne", 0) - 1
            string identity = StorageUtil.GetStringValue(akWorker, "WOSK_StumpIdentity", "")
            if JsonUtil.IntListGet(WOSK_Stump.DataFile(), "stumpformid", choice) != StorageUtil.GetIntValue(akWorker, "WOSK_StumpFormID", 0) || JsonUtil.StringListGet(WOSK_Stump.DataFile(), "stumplabel", choice) != identity
                _StumpRouteFailed(akWorker, "destination_data_changed")
                return
            endIf
            string problem = WOSK_Stump.BlockProblem(choice)
            if problem != "" && problem != "temporary_unavailable"
                _StumpRouteFailed(akWorker, problem)
                return
            endIf
            blockRef = WOSK_Stump.ResolveBlock(choice, false)
            string resolution = problem
            if blockRef
                resolution = "resolved"
                if StorageUtil.GetFormValue(akWorker, "WOSK_ContractDestination", None) != blockRef
                    StorageUtil.SetFormValue(akWorker, "WOSK_ContractDestination", blockRef)
                    if !StorageUtil.GetFormValue(akWorker, "WOSK_ExitDoor", None) && StorageUtil.GetIntValue(akWorker, "WOSK_ExitWalk", 0) == 0
                        _SetTravelTarget(akWorker, blockRef)
                        akWorker.EvaluatePackage()
                    endIf
                endIf
            endIf
            if StorageUtil.GetStringValue(akWorker, "WOSK_StumpResolveStatus", "") != resolution
                StorageUtil.SetStringValue(akWorker, "WOSK_StumpResolveStatus", resolution)
                Debug.Trace("WOSK_WorkerAlias: STUMP-ROUTE-RESOLVE chosen=" + identity + " status=" + resolution + " block=" + blockRef + " elapsedGameHours=" + elapsed)
                WOSK_Stump.ResolveBlock(choice)
            endIf
        endIf
        if blockRef && _SameSpace(akWorker, blockRef) && akWorker.GetDistance(blockRef) <= 400.0
            if StorageUtil.GetIntValue(akWorker, "WOSK_Departed", 0) == 0
                _MarkDeparted(akWorker, "observed at the chopping block")
            endIf
            if StorageUtil.GetIntValue(akWorker, "WOSK_RouteClockVersion", 0) == 0
                StorageUtil.SetFloatValue(akWorker, "WOSK_StumpWorkStart", Utility.GetCurrentGameTime() * 24.0)
            endIf
            _AdvanceTo(akWorker, CONTRACT_WORKING)
            Debug.Trace("WOSK_WorkerAlias: STUMP-ARRIVED build=F37E3 chosen=" + StorageUtil.GetStringValue(akWorker, "WOSK_StumpIdentity", "") + " block=" + blockRef + " elapsedGameHours=" + elapsed + " dist=" + akWorker.GetDistance(blockRef) + " " + _WhereString(akWorker))
            _StartCutting(akWorker, blockRef)
        endIf
    elseIf contract == CONTRACT_WORKING
        Float start = StorageUtil.GetFloatValue(akWorker, "WOSK_StumpWorkStart", -1.0)
        if StorageUtil.GetIntValue(akWorker, "WOSK_RouteClockVersion", 0) == 1
            _TickRouteWork(akWorker)
        elseIf start >= 0.0 && Utility.GetCurrentGameTime() * 24.0 - start >= StorageUtil.GetFloatValue(akWorker, "WOSK_StumpWork", 1.0)
            Debug.Trace("WOSK_WorkerAlias: STUMP-RETURN-START build=F37E3 elapsedGameHours=" + elapsed + " " + _WhereString(akWorker))
            _TraceFirewoodReturn(akWorker, "cut-end")
            _EnterTravelingBack(akWorker)
        endIf
    else
        _TraceFirewoodReturn(akWorker, "sample")
        ObjectReference homeRef = StorageUtil.GetFormValue(akWorker, "WOSK_StumpContractHome", None) as ObjectReference
        if homeRef && _SameSpace(akWorker, homeRef) && akWorker.GetDistance(homeRef) <= HOME_ARRIVAL_RADIUS_UNITS
            Debug.Trace("WOSK_WorkerAlias: STUMP-RETURNED build=F37E3 elapsedGameHours=" + elapsed + " " + _WhereString(akWorker))
            _TraceFirewoodReturn(akWorker, "home-arrived")
            if StorageUtil.GetIntValue(akWorker, "WOSK_RouteClockVersion", 0) == 1
                WOSK_WorkerState.RouteMark(akWorker, "AWAITING_PICKUP")
            endIf
            _ArrivedHome(akWorker, 0)
            return
        endIf
    endIf
    _PushRouteClockIfChanged(akWorker)
    RegisterForSingleUpdate(2.0)
EndFunction

; ---------------------------------------------------------------------------
; Contract state machine ("Contrato": IDLE -> TRAVELING_TO -> WORKING ->
; TRAVELING_BACK -> AWAITING_PICKUP -> IDLE)
; ---------------------------------------------------------------------------

; Fase 28 conserto 1 (D238): the cook's probe in real time (15, 45, 90 and 180 s after
; the contract starts) - the legs below are game time and a long wait skips them.
Event OnUpdate()
    Actor worker = GetActorRef()
    if !worker
        return
    endIf
    if StorageUtil.GetIntValue(worker, "WOSK_ExteriorRoute", 0) == 1
        _ExteriorRouteTick(worker)
        return
    endIf
    if StorageUtil.GetIntValue(worker, "WOSK_StumpRouteVersion", 0) >= 2
        string routeState = StorageUtil.GetStringValue(worker, "WOSK_Contract", CONTRACT_IDLE)
        if routeState == CONTRACT_TRAVELING_TO || routeState == CONTRACT_WORKING || routeState == CONTRACT_TRAVELING_BACK
            _StumpRouteTick(worker)
            return
        endIf
    endIf
    ; Fase 33 etapa 2 (D263): the move home that did not land is looked at again.
    if StorageUtil.GetIntValue(worker, "WOSK_HomeRecheck", 0) == 1
        StorageUtil.UnsetIntValue(worker, "WOSK_HomeRecheck")
        EnsureAtHome("recheck")
    endIf
    ; Fase 35 etapa 11 (D320): the firewood worker walking to the block in sight, and the one walking home in sight.
    if StorageUtil.GetIntValue(worker, "WOSK_StumpWait", 0) == 1
        _StumpWaitTick(worker)
    endIf
    if StorageUtil.GetIntValue(worker, "WOSK_StumpHomeWalk", 0) == 1
        _StumpHomeTick(worker)
    endIf
    ; Fase 35 etapa 4 (D313): the bodyguard of the contract is looked at every ~6 s; the probes
    ; below arm a shorter update of their own while they run, which wins.
    if WOSK_Guards.GuardOf(worker)
        WOSK_Guards.Tick(worker)
        if WOSK_Guards.GuardOf(worker)
            RegisterForSingleUpdate(6.0)
        endIf
    endIf
    if _WorkerProfession(worker) != "cook"
        WOSK_Outfits.Guard(worker, "OnUpdate")
        _DepartureProbe(worker)
        _ArrivalProbe(worker)
        return
    endIf
    ; Fase 33 etapa 2 (D264): the cook's guard pass (his _GuardLater runs only while no
    ; contract runs, below) - the second look at his clothes 1.5 s after the 3D.
    WOSK_Outfits.Guard(worker, "OnUpdate")
    string contract = StorageUtil.GetStringValue(worker, "WOSK_Contract", CONTRACT_IDLE)
    if contract == CONTRACT_IDLE || contract == CONTRACT_AWAITING_PICKUP
        return
    endIf
    Int n = StorageUtil.GetIntValue(worker, "WOSK_CookProbeN", 0)
    WOSK_PlayerHouse.ProbeCooking(worker, "t+" + n)
    StorageUtil.SetIntValue(worker, "WOSK_CookProbeN", n + 1)
    if n == 0
        RegisterForSingleUpdate(30.0)
    elseIf n == 1
        RegisterForSingleUpdate(45.0)
    elseIf n == 2
        RegisterForSingleUpdate(90.0)
    endIf
EndEvent

; Fase 32 (D253): has the worker left the cell where the contract was issued? Real
; time, every 2 s while the leg is TRAVELING_TO and WOSK_Departed is 0. A cell that
; differs is the answer; so is the end of the leg (_EnterWorking sets it), and a cap
; of 5 minutes of polling so a worker who never leaves does not poll forever (it is
; traced, so that case is read off the log). Every 5th poll logs where the worker is
; and which package the engine runs - the evidence the round-6 log did not carry
; (gate item 5, STATUS).
Function _DepartureProbe(Actor akWorker)
    if StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE) != CONTRACT_TRAVELING_TO
        return
    endIf
    if StorageUtil.GetIntValue(akWorker, "WOSK_Departed", 1) == 1
        return
    endIf
    Int n = StorageUtil.GetIntValue(akWorker, "WOSK_DepartProbeN", 0) + 1
    StorageUtil.SetIntValue(akWorker, "WOSK_DepartProbeN", n)
    Cell issueCell = StorageUtil.GetFormValue(akWorker, "WOSK_IssueCell", None) as Cell
    Cell nowCell = akWorker.GetParentCell()
    Float secs = Utility.GetCurrentRealTime() - StorageUtil.GetFloatValue(akWorker, "WOSK_IssueRealTime", 0.0)
    if nowCell != issueCell && (nowCell || StorageUtil.GetIntValue(akWorker, "WOSK_ExitWalk", 0) == 0)
        _MarkDeparted(akWorker, "left the cell after " + secs + " s, probe " + n)
        return
    endIf
    if n % 5 == 0
        Debug.Trace("WOSK_WorkerAlias: " + akWorker + " still in the issue cell after " + secs + " s, probe " + n + \
                    " package=" + akWorker.GetCurrentPackage() + " " + _WhereString(akWorker))
    endIf
    _ExitStep(akWorker, secs)
    if n >= 150 && StorageUtil.GetIntValue(akWorker, "WOSK_StumpRouteVersion", 0) >= 2
        Debug.Trace("WOSK_WorkerAlias: STUMP-EXIT-STALLED state=TRAVELING_TO pickup=0 " + _WhereString(akWorker))
        return
    endIf
    if n >= 150
        _MarkDeparted(akWorker, "gave up polling after " + secs + " s in the issue cell")
        return
    endIf
    RegisterForSingleUpdate(2.0)
EndFunction

; Fase 33 etapa 1 (V064): a worker who gets home while the leg is still
; TRAVELING_BACK is collectable at once, by the topic and by the panel. Both ask for the
; state AWAITING_PICKUP (faction rank 3), which used to arrive only with the clock, so the
; contract is RESOLVED when he arrives: the same _ResolveContractCompletion the clock
; calls (outcome rolled at issue, batch rolled here with the tier's yield, no extra bonus
; for coming early), and AWAITING_PICKUP's own 7 days timer. Real time, every 5 s while
; the leg runs (the departure probe above is TRAVELING_TO's; the two never overlap), and
; a cap of one hour of polling so a worker who never arrives does not poll forever (the
; game clock still ends the leg). Not the cook: he works at the house (D234), the leg is
; only a name for him. The clock keeps its own timer; this only comes first.
Function _ArrivalProbe(Actor akWorker)
    if StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE) != CONTRACT_TRAVELING_BACK
        return
    endIf
    Int n = StorageUtil.GetIntValue(akWorker, "WOSK_ArriveProbeN", 0) + 1
    StorageUtil.SetIntValue(akWorker, "WOSK_ArriveProbeN", n)
    if _IsAtHome(akWorker)
        _ArrivedHome(akWorker, n)
        return
    endIf
    if n % 12 == 0
        Debug.Trace("WOSK_WorkerAlias: " + akWorker + " still on the way back, probe " + n + " " + _WhereString(akWorker))
    endIf
    if n >= 720
        Debug.Trace("WOSK_WorkerAlias: " + akWorker + " arrival probe gave up after " + n + " polls, the clock ends the leg")
        return
    endIf
    RegisterForSingleUpdate(5.0)
EndFunction

Function _ArrivedHome(Actor akWorker, Int aiProbe)
    if StorageUtil.GetStringValue(akWorker, "WOSK_StumpFailure", "") != ""
        _StumpFailureReturnTick(akWorker)
        return
    endIf
    Debug.Trace("WOSK_WorkerAlias: " + akWorker + " arrived home before the clock (probe " + aiProbe + "), contract resolved now " + _WhereString(akWorker))
    StorageUtil.UnsetIntValue(akWorker, "WOSK_ArriveProbeN")
    UnregisterForUpdateGameTime()
    ActorUtil.RemovePackageOverride(akWorker, _TravelPackage())
    WOSK_PlayerHouse.StopCooking(akWorker)
    _ResolveContractCompletion(akWorker)
EndFunction

Function _MarkDeparted(Actor akWorker, string asWhy)
    if StorageUtil.GetIntValue(akWorker, "WOSK_Departed", 1) == 1
        return
    endIf
    _TraceFirewoodExit(akWorker, "cell-departed")
    StorageUtil.SetIntValue(akWorker, "WOSK_Departed", 1)
    Debug.Trace("WOSK_WorkerAlias: " + akWorker + " departed: " + asWhy + " exitStep=" + StorageUtil.GetIntValue(akWorker, "WOSK_ExitStep", 0))
    _RestoreExitTarget(akWorker)
    WOSK_PanelBridgeScript.PushPanelState()
EndFunction

; Fase 35 etapa 14 (D323, V111): the worker who stays in the issue cell is helped out in steps, each
; one logged (SAIDA-n): 1) the package is evaluated again; 2) the travel target becomes the exit
; door of the cell (a load door whose other side is outdoors) and he walks to it; 3) at the door,
; or when the time is up, he is put on the other side of the door (out of sight; in sight only
; after the longer wait). Then the target goes back to the real destination and the travel
; package carries him. Not arriving is accepted: the leg ends by the clock as before.
; F37E5: keep the first travel target in the issue interior. The door reference
; itself can be off the navmesh. Only the marker is repositioned during setup.
; F37E6 uses the verified arrival only for the qualified Tundra door pair.
; Geometry checks cannot detect a navmesh-only override; walking is measured in game.
ObjectReference Function _PrepareFirewoodExit(Actor akWorker)
    _ClearFirewoodExit(akWorker)
    StorageUtil.AdjustIntValue(akWorker, "WOSK_ExitSerial", 1)
    StorageUtil.SetIntValue(akWorker, "WOSK_ExitWalk", 1)
    StorageUtil.SetIntValue(akWorker, "WOSK_ExitStep", 2)
    StorageUtil.SetIntValue(akWorker, "WOSK_ExitProgress", 0)
    StorageUtil.SetFloatValue(akWorker, "WOSK_ExitProgressReal", Utility.GetCurrentRealTime())
    ObjectReference exitDoor = Game.GetFormFromFile(0x0008E7, "cceejsse001-hstead.esm") as ObjectReference
    ObjectReference outside = Game.GetFormFromFile(0x002F3C, "Update.esm") as ObjectReference
    ObjectReference homeRef = _HomeTarget(akWorker)
    Bool hall = WOSK_Stump.IsHallHome(homeRef)
    if hall
        exitDoor = Game.GetFormFromFile(0x982, "AdventurersOfTamriel_Interiors1.esp") as ObjectReference
        outside = WOSK_Stump.HallExterior(homeRef)
    endIf
    StorageUtil.SetFormValue(akWorker, "WOSK_ExitDoor", exitDoor)
    if (!hall && !_TundraExitGeometry(akWorker, exitDoor, outside)) || (hall && (!outside || !exitDoor || akWorker.GetParentCell() != exitDoor.GetParentCell()))
        _TraceFirewoodExit(akWorker, "point-identity-or-geometry-unavailable")
        return None
    endIf
    StorageUtil.SetFormValue(akWorker, "WOSK_ReturnDoor", outside)
    if !homeRef
        _TraceFirewoodExit(akWorker, "marker-base-unavailable")
        return None
    endIf
    ObjectReference marker = homeRef.PlaceAtMe(homeRef.GetBaseObject(), 1, true, false)
    if !marker
        _TraceFirewoodExit(akWorker, "marker-unavailable")
        return None
    endIf
    StorageUtil.SetFormValue(akWorker, "WOSK_ExitApproach", marker)
    Int serial = StorageUtil.GetIntValue(akWorker, "WOSK_ExitSerial", 0)
    ; Verified exterior-door XTEL arrival, for this exact door pair and cell only.
    ; ASSUMPTION: unchanged door geometry retains the archived navmesh connection.
    ; This moves the marker, never the worker; native XTEL coordinates are not read.
    Float approachX = -397.8985
    Float approachY = -2886.4834
    Float approachZ = 121.294846
    if hall
        ; TODO-VERIFY: actual exterior XTEL arrival in the published Whiterun hall.
        approachX = -256.0
        approachY = -720.0
        approachZ = 70.0
    endIf
    marker.MoveTo(exitDoor, approachX - exitDoor.GetPositionX(), approachY - exitDoor.GetPositionY(), approachZ - exitDoor.GetPositionZ(), false)
    if serial != StorageUtil.GetIntValue(akWorker, "WOSK_ExitSerial", 0) || StorageUtil.GetIntValue(akWorker, "WOSK_ExitWalk", 0) != 1
        marker.Delete()
        return None
    endIf
    Debug.Trace("WOSK_WorkerAlias: EXIT-POINT build=F37E6 source=verified-exterior-XTEL door=" + exitDoor + " outside=" + outside + " cell=" + marker.GetParentCell() + " x=" + marker.GetPositionX() + " y=" + marker.GetPositionY() + " z=" + marker.GetPositionZ() + " navigationRuntimeMeasured=0")
    if marker.GetParentCell() != exitDoor.GetParentCell() || !_ExitPointMatches(marker, approachX, approachY, approachZ)
        StorageUtil.UnsetFormValue(akWorker, "WOSK_ExitApproach")
        marker.Delete()
        _TraceFirewoodExit(akWorker, "approach-position-failed")
        return None
    endIf
    StorageUtil.SetFloatValue(akWorker, "WOSK_ExitBestDistance", akWorker.GetDistance(marker))
    StorageUtil.SetFloatValue(akWorker, "WOSK_ExitStartX", akWorker.GetPositionX())
    StorageUtil.SetFloatValue(akWorker, "WOSK_ExitStartY", akWorker.GetPositionY())
    return marker
EndFunction

Bool Function _ExitPointMatches(ObjectReference akRef, Float afX, Float afY, Float afZ)
    return akRef && Math.abs(akRef.GetPositionX() - afX) <= 8.0 && Math.abs(akRef.GetPositionY() - afY) <= 8.0 && Math.abs(akRef.GetPositionZ() - afZ) <= 8.0
EndFunction

Bool Function _TundraExitGeometry(Actor akWorker, ObjectReference akDoor, ObjectReference akOutside)
    Cell inside = Game.GetFormFromFile(0x00087F, "cceejsse001-hstead.esm") as Cell
    if !inside || !akDoor || !akOutside || akWorker.GetParentCell() != inside || akDoor.GetParentCell() != inside
        return false
    endIf
    if PO3_SKSEFunctions.GetDoorDestination(akDoor) != akOutside || PO3_SKSEFunctions.GetDoorDestination(akOutside) != akDoor
        return false
    endIf
    return _ExitPointMatches(akDoor, -402.7769, -2928.29, 167.34201) && _ExitPointMatches(akOutside, 39295.21, 55.1697, -4172.3433)
EndFunction

Function _FirewoodExitTick(Actor akWorker)
    Int serial = StorageUtil.GetIntValue(akWorker, "WOSK_ExitSerial", 0)
    if !_FirewoodExitActive(akWorker, serial)
        return
    endIf
    if StorageUtil.GetIntValue(akWorker, "WOSK_ExitCrossing_" + serial, 0) > 0
        _ReconcileFirewoodCrossing(akWorker, serial)
        return
    endIf
    Cell issueCell = StorageUtil.GetFormValue(akWorker, "WOSK_IssueCell", None) as Cell
    Cell currentCell = akWorker.GetParentCell()
    if !currentCell
        _TraceFirewoodExit(akWorker, "source-cell-unavailable")
        return
    endIf
    if currentCell != issueCell
        _MarkDeparted(akWorker, "observed cell before scripted crossing")
        return
    endIf
    ObjectReference marker = StorageUtil.GetFormValue(akWorker, "WOSK_ExitApproach", None) as ObjectReference
    ObjectReference exitDoor = StorageUtil.GetFormValue(akWorker, "WOSK_ExitDoor", None) as ObjectReference
    Float nowReal = Utility.GetCurrentRealTime()
    Float lastProgress = StorageUtil.GetFloatValue(akWorker, "WOSK_ExitProgressReal", nowReal)
    if nowReal < lastProgress
        lastProgress = nowReal
        StorageUtil.SetFloatValue(akWorker, "WOSK_ExitProgressReal", nowReal)
    endIf
    Bool nearDoor = false
    if marker && exitDoor && akWorker.Is3DLoaded() && _SameSpace(akWorker, marker) && _SameSpace(akWorker, exitDoor)
        Float dist = akWorker.GetDistance(marker)
        Float dx = akWorker.GetPositionX() - StorageUtil.GetFloatValue(akWorker, "WOSK_ExitStartX", akWorker.GetPositionX())
        Float dy = akWorker.GetPositionY() - StorageUtil.GetFloatValue(akWorker, "WOSK_ExitStartY", akWorker.GetPositionY())
        Float best = StorageUtil.GetFloatValue(akWorker, "WOSK_ExitBestDistance", dist)
        if dist <= best - 16.0 && dx * dx + dy * dy >= 1024.0
            StorageUtil.SetIntValue(akWorker, "WOSK_ExitProgress", 1)
            StorageUtil.SetFloatValue(akWorker, "WOSK_ExitBestDistance", dist)
            StorageUtil.SetFloatValue(akWorker, "WOSK_ExitProgressReal", nowReal)
            lastProgress = nowReal
            _TraceFirewoodExit(akWorker, "walk-progress")
        endIf
        Float doorRadius = 220.0
        if WOSK_Stump.IsHallHome(_HomeTarget(akWorker))
            ; Bound proximity by the verified XTEL approach, not an unrelated house radius.
            doorRadius = marker.GetDistance(exitDoor) + 96.0
        endIf
        nearDoor = dist <= 96.0 && akWorker.GetDistance(exitDoor) < doorRadius
    endIf
    if !nearDoor && nowReal - lastProgress < 90.0
        if StorageUtil.GetIntValue(akWorker, "WOSK_DepartProbeN", 0) % 5 == 0
            _TraceFirewoodExit(akWorker, "approach-sample")
        endIf
        return
    endIf
    ObjectReference outside = None
    if exitDoor
        outside = PO3_SKSEFunctions.GetDoorDestination(exitDoor)
    endIf
    if !outside
        _TraceFirewoodExit(akWorker, "crossing-target-unavailable")
        _StumpRouteFailed(akWorker, "exit_crossing_target_unavailable")
        return
    endIf
    ; A single native increment elects one caller even if two ticks saw zero.
    ; The key belongs to this issue serial and survives save/load before MoveTo.
    if !_FirewoodExitActive(akWorker, serial) || StorageUtil.AdjustIntValue(akWorker, "WOSK_ExitCrossing_" + serial, 1) != 1
        return
    endIf
    StorageUtil.SetFloatValue(akWorker, "WOSK_ExitCrossingReal", nowReal)
    if !_FirewoodExitActive(akWorker, serial)
        return
    endIf
    if nearDoor
        _TraceFirewoodExit(akWorker, "near-door-crossing")
    else
        _TraceFirewoodExit(akWorker, "emergency-no-progress-90s")
    endIf
    ; This is a scripted crossing after approach, or an explicitly logged rescue.
    ; It is never counted as walking. No move to the chopping block is used here.
    akWorker.MoveTo(outside)
    _TraceFirewoodExit(akWorker, "crossing-after-move")
    _ReconcileFirewoodCrossing(akWorker, serial)
EndFunction

Bool Function _FirewoodExitActive(Actor akWorker, Int aiSerial)
    return GetActorRef() == akWorker && StorageUtil.GetIntValue(akWorker, "WOSK_ExitWalk", 0) == 1 && aiSerial == StorageUtil.GetIntValue(akWorker, "WOSK_ExitSerial", 0) && StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE) == CONTRACT_TRAVELING_TO && StorageUtil.GetStringValue(akWorker, "WOSK_StumpFailure", "") == ""
EndFunction

Function _ReconcileFirewoodCrossing(Actor akWorker, Int aiSerial)
    if !_FirewoodExitActive(akWorker, aiSerial)
        return
    endIf
    Cell currentCell = akWorker.GetParentCell()
    Cell issueCell = StorageUtil.GetFormValue(akWorker, "WOSK_IssueCell", None) as Cell
    ObjectReference outside = StorageUtil.GetFormValue(akWorker, "WOSK_ReturnDoor", None) as ObjectReference
    Bool exteriorPosition = outside && akWorker.Is3DLoaded() && outside.GetWorldSpace() && akWorker.GetWorldSpace() == outside.GetWorldSpace() && akWorker.GetDistance(outside) <= 400.0
    if (currentCell && currentCell != issueCell && !currentCell.IsInterior()) || exteriorPosition
        _MarkDeparted(akWorker, "F37E6 crossing confirmed; see EXIT-WALK for walking/rescue")
        return
    endIf
    _TraceFirewoodExit(akWorker, "crossing-pending-no-repeat")
    Float nowReal = Utility.GetCurrentRealTime()
    Float started = StorageUtil.GetFloatValue(akWorker, "WOSK_ExitCrossingReal", nowReal)
    if nowReal < started
        StorageUtil.SetFloatValue(akWorker, "WOSK_ExitCrossingReal", nowReal)
    elseIf nowReal - started >= 90.0
        ; No second teleport: a failed/unobservable crossing is an explicit route failure.
        _StumpRouteFailed(akWorker, "exit_crossing_unconfirmed")
    endIf
EndFunction

Function _TraceFirewoodExit(Actor akWorker, string asMilestone)
    if StorageUtil.GetIntValue(akWorker, "WOSK_ExitWalk", 0) != 1
        return
    endIf
    Debug.Trace("WOSK_WorkerAlias: EXIT-WALK build=F37E6 milestone=" + asMilestone + " realSeconds=" + Utility.GetCurrentRealTime() + " issueSerial=" + StorageUtil.GetIntValue(akWorker, "WOSK_ExitSerial", 0) + " crossingClaims=" + StorageUtil.GetIntValue(akWorker, "WOSK_ExitCrossing_" + StorageUtil.GetIntValue(akWorker, "WOSK_ExitSerial", 0), 0) + " progressObserved=" + StorageUtil.GetIntValue(akWorker, "WOSK_ExitProgress", 0) + " package=" + akWorker.GetCurrentPackage() + " door=" + StorageUtil.GetFormValue(akWorker, "WOSK_ExitDoor", None) + " approach=" + StorageUtil.GetFormValue(akWorker, "WOSK_ExitApproach", None) + " " + _WhereString(akWorker))
EndFunction

Function _ClearFirewoodExit(Actor akWorker)
    ObjectReference marker = StorageUtil.GetFormValue(akWorker, "WOSK_ExitApproach", None) as ObjectReference
    StorageUtil.UnsetFormValue(akWorker, "WOSK_ExitApproach")
    StorageUtil.UnsetFormValue(akWorker, "WOSK_ExitDoor")
    Int serial = StorageUtil.GetIntValue(akWorker, "WOSK_ExitSerial", 0)
    StorageUtil.UnsetIntValue(akWorker, "WOSK_ExitCrossing_" + serial)
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_ExitCrossingReal")
    StorageUtil.UnsetIntValue(akWorker, "WOSK_ExitWalk")
    StorageUtil.UnsetIntValue(akWorker, "WOSK_ExitProgress")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_ExitProgressReal")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_ExitBestDistance")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_ExitStartX")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_ExitStartY")
    if marker
        marker.Delete()
    endIf
EndFunction

; Observation only: the existing return target, package, tick and arrival test
; remain authoritative. Unloaded coordinates/packages are not presented as live.
Function _TraceFirewoodReturn(Actor akWorker, string asMilestone)
    Float nowReal = Utility.GetCurrentRealTime()
    Float last = StorageUtil.GetFloatValue(akWorker, "WOSK_ReturnSampleReal", -1.0)
    if asMilestone == "sample" && last >= 0.0 && nowReal >= last && nowReal - last < 10.0
        return
    endIf
    StorageUtil.SetFloatValue(akWorker, "WOSK_ReturnSampleReal", nowReal)
    ObjectReference homeRef = StorageUtil.GetFormValue(akWorker, "WOSK_StumpContractHome", None) as ObjectReference
    ObjectReference outside = StorageUtil.GetFormValue(akWorker, "WOSK_ReturnDoor", None) as ObjectReference
    if !outside
        outside = WOSK_Stump.ExteriorOfHome(homeRef)
        StorageUtil.SetFormValue(akWorker, "WOSK_ReturnDoor", outside)
    endIf
    string prefix = "WOSK_WorkerAlias: RETURN-PROBE build=F37E5 milestone=" + asMilestone + " worker=" + akWorker + " realSeconds=" + nowReal + " gameDay=" + Utility.GetCurrentGameTime() + " state=" + StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE)
    if !akWorker.Is3DLoaded() || !akWorker.GetParentCell()
        Debug.Trace(prefix + " observation=unloaded-or-cell-unavailable position=unobserved package=unobserved target=" + akWorker.GetLinkedRef(_TravelKeyword()) + " outside=" + outside)
        StorageUtil.UnsetFormValue(akWorker, "WOSK_ReturnObservedCell")
        return
    endIf
    Cell currentCell = akWorker.GetParentCell()
    Cell previousCell = StorageUtil.GetFormValue(akWorker, "WOSK_ReturnObservedCell", None) as Cell
    if previousCell && currentCell != previousCell
        Debug.Trace(prefix + " event=observed-cell-transition previous=" + previousCell + " current=" + currentCell)
    endIf
    StorageUtil.SetFormValue(akWorker, "WOSK_ReturnObservedCell", currentCell)
    string doorDistance = "unavailable-or-other-space"
    if outside && _SameSpace(akWorker, outside)
        Float dist = akWorker.GetDistance(outside)
        doorDistance = "" + dist
        if dist < 220.0 && StorageUtil.GetIntValue(akWorker, "WOSK_ReturnNearDoor", 0) == 0
            StorageUtil.SetIntValue(akWorker, "WOSK_ReturnNearDoor", 1)
            Debug.Trace(prefix + " event=near-exterior-door distance=" + dist)
        endIf
    endIf
    Debug.Trace(prefix + " observation=loaded package=" + akWorker.GetCurrentPackage() + " outside=" + outside + " outsideDistance=" + doorDistance + " " + _WhereString(akWorker))
EndFunction

Function _ExitStep(Actor akWorker, Float afSecs)
    if StorageUtil.GetIntValue(akWorker, "WOSK_ExitWalk", 0) == 1
        _FirewoodExitTick(akWorker)
        return
    endIf
    Int step = StorageUtil.GetIntValue(akWorker, "WOSK_ExitStep", 0)
    if step >= 3
        return
    endIf
    Bool seen = WOSK_Guards.Seen(akWorker)
    if step == 0
        if afSecs < 8.0
            return
        endIf
        akWorker.EvaluatePackage()
        StorageUtil.SetIntValue(akWorker, "WOSK_ExitStep", 1)
        Debug.Trace("WOSK_WorkerAlias: SAIDA-1 " + akWorker + " still in the issue cell after " + afSecs + " s - package evaluated again, package=" + akWorker.GetCurrentPackage())
        return
    endIf
    if step == 1
        if afSecs < 16.0
            return
        endIf
        ObjectReference doorRef = _FindExitDoor(akWorker)
        StorageUtil.SetIntValue(akWorker, "WOSK_ExitStep", 2)
        if doorRef
            StorageUtil.SetFormValue(akWorker, "WOSK_ExitDoor", doorRef)
            _SetTravelTarget(akWorker, doorRef)
            akWorker.EvaluatePackage()
            Debug.Trace("WOSK_WorkerAlias: SAIDA-2 " + akWorker + " after " + afSecs + " s - walking to the exit door " + doorRef + " dist=" + _DistText(akWorker, doorRef))
        else
            Debug.Trace("WOSK_WorkerAlias: SAIDA-2 " + akWorker + " after " + afSecs + " s - no exit door found in the cell, the put-out step stands")
        endIf
        return
    endIf
    ; step 2: at the door -> through it; unseen and past 45 s -> through it; past 90 s -> through it.
    ObjectReference exitDoor = StorageUtil.GetFormValue(akWorker, "WOSK_ExitDoor", None) as ObjectReference
    Bool atDoor = exitDoor && _SameSpace(akWorker, exitDoor) && akWorker.GetDistance(exitDoor) < 220.0
    Bool timeUp = (afSecs >= 45.0 && !seen) || afSecs >= 90.0 || !akWorker.Is3DLoaded()
    if !atDoor && !timeUp
        return
    endIf
    StorageUtil.SetIntValue(akWorker, "WOSK_ExitStep", 3)
    ObjectReference outside = None
    if exitDoor
        outside = PO3_SKSEFunctions.GetDoorDestination(exitDoor)
    endIf
    string why = "time up (seen=" + seen as Int + ")"
    if atDoor
        why = "at the door"
    endIf
    if outside
        akWorker.MoveTo(outside)
        Debug.Trace("WOSK_WorkerAlias: SAIDA-3 " + akWorker + " after " + afSecs + " s, " + why + " - put on the other side of " + exitDoor + " -> " + outside)
    else
        ObjectReference dest = StorageUtil.GetFormValue(akWorker, "WOSK_ContractDestination", None) as ObjectReference
        if dest
            akWorker.MoveTo(dest)
        endIf
        Debug.Trace("WOSK_WorkerAlias: SAIDA-3 " + akWorker + " after " + afSecs + " s, " + why + " - no door on the other side, put at the destination " + dest)
    endIf
    _RestoreExitTarget(akWorker)
EndFunction

; The target of the travel package goes back to the contract destination after the door step.
Function _RestoreExitTarget(Actor akWorker)
    if !StorageUtil.GetFormValue(akWorker, "WOSK_ExitDoor", None) && StorageUtil.GetIntValue(akWorker, "WOSK_ExitWalk", 0) == 0
        return
    endIf
    Bool firewoodExit = StorageUtil.GetIntValue(akWorker, "WOSK_ExitWalk", 0) == 1
    StorageUtil.UnsetFormValue(akWorker, "WOSK_ExitDoor")
    _ClearFirewoodExit(akWorker)
    ObjectReference dest = StorageUtil.GetFormValue(akWorker, "WOSK_ContractDestination", None) as ObjectReference
    if dest
        _SetTravelTarget(akWorker, dest)
        if firewoodExit
            WOSK_PlayerHouse.LeaveHome(akWorker)
            ActorUtil.AddPackageOverride(akWorker, _TravelPackage(), 30, 0)
        endIf
        akWorker.EvaluatePackage()
    endIf
EndFunction

; The nearest load door around the worker whose other side is outdoors (a trap door to a cellar has
; an interior on the other side and is skipped); a door whose other side is not known comes second.
ObjectReference Function _FindExitDoor(Actor akWorker)
    ObjectReference[] doors = PO3_SKSEFunctions.FindAllReferencesOfFormType(akWorker, 29, 4000.0)
    ObjectReference best = None
    Float bestD = 0.0
    Bool bestOutdoors = false
    Int i = 0
    while i < doors.Length
        ObjectReference d = doors[i]
        if d && PO3_SKSEFunctions.IsLoadDoor(d)
            ObjectReference other = PO3_SKSEFunctions.GetDoorDestination(d)
            if other
                Cell otherCell = other.GetParentCell()
                Bool outdoors = otherCell && !otherCell.IsInterior()
                Bool unknown = !otherCell
                if outdoors || unknown
                    Float dist = akWorker.GetDistance(d)
                    if !best || (outdoors && !bestOutdoors) || (outdoors == bestOutdoors && dist < bestD)
                        best = d
                        bestD = dist
                        bestOutdoors = outdoors
                    endIf
                endIf
            endIf
        endIf
        i += 1
    endWhile
    Debug.Trace("WOSK_WorkerAlias: SAIDA-PORTA " + akWorker + " doors around=" + doors.Length + " chosen=" + best + " dist=" + bestD as Int + " outdoors=" + bestOutdoors as Int)
    return best
EndFunction

; Fase 30 (D245): the hunter who loads while he is working (the player walked up to
; the site) has the bow drawn; equipment the player gave while he was unloaded goes on.
Event OnLoad()
    Actor worker = GetActorRef()
    if !worker
        return
    endIf
    WOSK_Outfits.Probe(worker, "OnLoad")
    WOSK_Outfits.Guard(worker, "OnLoad")
    _GuardLater(worker)
    if _WorkerProfession(worker) != "hunter"
        return
    endIf
    WOSK_Outfits.Reconcile(worker, "hunter")
    if StorageUtil.GetStringValue(worker, "WOSK_Contract", CONTRACT_IDLE) == CONTRACT_WORKING
        WOSK_Gear.DrawAtWork(worker)
    endIf
EndEvent

; Fase 33 etapa 1 (probe, gate item 4): the cell attach and the unequip of a piece the
; mod put on are the two moments the default outfit would come back. Reading only.
Event OnCellAttach()
    Actor worker = GetActorRef()
    if worker
        WOSK_Outfits.Probe(worker, "OnCellAttach")
        WOSK_Outfits.Guard(worker, "OnCellAttach")
        _GuardLater(worker)
    endIf
EndEvent

; Fase 33 etapa 1 (D259): the engine's own dressing arrives a moment after the 3D, so the
; guard runs once more 1.5 s later. The cook is left out: his OnUpdate is the cooking probe
; and he is dressed by the house, not walked out of town. The single update this registers
; is shared with the two polls (departure, arrival); they re-arm themselves.
Function _GuardLater(Actor akWorker)
    if StorageUtil.GetStringValue(akWorker, WOSK_Outfits.KeyPieces(), "") == ""
        return
    endIf
    ; Fase 33 etapa 2 (D264, V065 "allOn=False" twice on the new cook): EquipItem lands a
    ; moment after the call, so the pass that ran right at the 3D read the pieces as not
    ; on, and nothing looked again because the cook was left out here. He is in now while
    ; no contract runs; during one his OnUpdate is the cooking probe (it re-arms with its
    ; own intervals, a 1.5 s update in between would eat a probe number).
    if _WorkerProfession(akWorker) == "cook" && StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE) != CONTRACT_IDLE \
        && StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE) != CONTRACT_AWAITING_PICKUP
        return
    endIf
    RegisterForSingleUpdate(1.5)
EndFunction

Event OnObjectEquipped(Form akBaseObject, ObjectReference akReference)
    Actor worker = GetActorRef()
    if worker && akBaseObject && WOSK_Outfits.IsDefaultPiece(worker, akBaseObject)
        WOSK_Outfits.Probe(worker, "OnObjectEquipped", akBaseObject)
        WOSK_Outfits.Guard(worker, "OnObjectEquipped", akBaseObject)
    endIf
EndEvent

Event OnObjectUnequipped(Form akBaseObject, ObjectReference akReference)
    Actor worker = GetActorRef()
    if worker && akBaseObject && WOSK_Outfits.IsOutfitPiece(worker, akBaseObject)
        WOSK_Outfits.Probe(worker, "OnObjectUnequipped", akBaseObject)
        if !WOSK_Outfits.IsDefaultPiece(worker, akBaseObject)
            WOSK_Outfits.Guard(worker, "OnObjectUnequipped", akBaseObject)
        endIf
    endIf
EndEvent

Event OnUpdateGameTime()
    Actor worker = GetActorRef()
    if !worker
        return
    endIf
    string contract = StorageUtil.GetStringValue(worker, "WOSK_Contract", CONTRACT_IDLE)

    if contract == CONTRACT_AWAITING_PICKUP
        ; 7 days without pickup deposits the batch and frees the worker.
        ; RegisterForSingleUpdateGameTime(7 days) was armed when
        ; AWAITING_PICKUP started (_ResolveContractCompletion below); reaching
        ; here means the timeout elapsed with no PickUp() call.
        _DepositToShipmentChestAndFree(worker)
        return
    endIf

    _RunContractLegs(worker, contract)
EndEvent

; 2026-09-21 (Parte 2): the contract used to advance ONE leg per firing, each
; leg armed relative to the moment the previous one fired. A single 24 h wait
; therefore closed one leg and threw the surplus away - the maintainer needed three
; separate waits (24 h + 12 h + 4 h) to get a 24 h contract back. The legs are
; now read off the time elapsed since the contract was issued, so one long wait
; closes every leg it covers.
;
; Boundaries, in hours since issue: TRAVELING_TO ends at taskHours/3, WORKING at
; 2*taskHours/3, TRAVELING_BACK at taskHours.
;
; A contract issued before this build has no start stamp. It keeps the old
; one-leg-per-firing behaviour instead of resolving at once, which is what an
; unknown elapsed time honestly supports.
Function _RunContractLegs(Actor akWorker, string asContract)
    if StorageUtil.GetIntValue(akWorker, "WOSK_ExteriorRoute", 0) == 1
        _ExteriorRouteTick(akWorker)
        return
    endIf
    if StorageUtil.GetIntValue(akWorker, "WOSK_StumpRouteVersion", 0) >= 2
        _StumpRouteTick(akWorker)
        return
    endIf
    Float taskHours = _ContractTaskHours(akWorker)
    Float legHours = _LegOutHours(akWorker)
    Float workEnd = _WorkEndHours(akWorker)
    Float elapsed = _ContractElapsedHours(akWorker)
    Bool timed = (elapsed >= 0.0)

    string contract = asContract
    Bool advancing = true
    while advancing
        advancing = false

        if contract == CONTRACT_TRAVELING_TO
            if !timed || elapsed >= legHours
                _EnterWorking(akWorker)
                contract = CONTRACT_WORKING
                advancing = timed
            endIf

        elseIf contract == CONTRACT_WORKING
            if !timed || elapsed >= workEnd
                _EnterTravelingBack(akWorker)
                contract = CONTRACT_TRAVELING_BACK
                advancing = timed
            endIf

        elseIf contract == CONTRACT_TRAVELING_BACK
            if !timed || elapsed >= taskHours
                if _WorkerProfession(akWorker) == "cook"
                    WOSK_PlayerHouse.ProbeCooking(akWorker, "leg end")
                endIf
                ; Fase 35 etapa 11 (D320): a firewood worker the player is looking at is not moved home;
                ; he keeps walking (the travel package stays) and _ReturnHomeCore moves him once he is out of sight.
                if StorageUtil.GetIntValue(akWorker, "WOSK_ContractStump", 0) == 1 && _WorkerProfession(akWorker) != "cook" && WOSK_Guards.Seen(akWorker)
                    ; Fase 35 etapa 12 (D321, V107 item 6): the contract is NOT closed by the clock while he
                    ; is still walking in sight; _StumpHomeTick closes it on his arrival (or out of sight).
                    StorageUtil.SetIntValue(akWorker, "WOSK_StumpHomeWalk", 1)
                    Debug.Trace("WOSK_WorkerAlias: STUMP-VOLTA-A-PE " + akWorker + " seen (" + WOSK_Guards.SeenText(akWorker) + ") - clock estimate reached, not closed: he keeps walking " + _WhereString(akWorker))
                    RegisterForSingleUpdate(1.0)
                    return
                endIf
                ActorUtil.RemovePackageOverride(akWorker, _TravelPackage())
                WOSK_PlayerHouse.StopCooking(akWorker)
                _ResolveContractCompletion(akWorker)
                return
            endIf

        else
            ; IDLE or anything else: no leg to run, no timer to arm.
            return
        endIf
    endWhile

    _ArmContractTimer(akWorker, contract)
EndFunction

Function _EnterWorking(Actor akWorker)
    ; D253: a leg that ends counts as departed, whatever the probe saw.
    StorageUtil.SetIntValue(akWorker, "WOSK_Departed", 1)
    _AdvanceTo(akWorker, CONTRACT_WORKING)
    if _WorkerProfession(akWorker) == "cook"
        ; D234: the cook is already at his pot - nothing to swap.
        WOSK_PlayerHouse.ProbeCooking(akWorker, "leg working")
        return
    endIf
    ObjectReference block = None
    if StorageUtil.GetIntValue(akWorker, "WOSK_ContractStump", 0) == 1
        block = StorageUtil.GetFormValue(akWorker, "WOSK_ContractDestination", None) as ObjectReference
    endIf
    if !block
        ActorUtil.RemovePackageOverride(akWorker, _TravelPackage())
        ActorUtil.AddPackageOverride(akWorker, _SandboxPackage(), 30, 0)
        return
    endIf
    ; Fase 35 etapa 10 (D319): at the block he cuts the wood. Not seen and still far: put at the block.
    ; Fase 35 etapa 12 (D321): the cut is a package (WOSK_Stump.Use); the travel package stays on until
    ; he is at the block, so a worker walking in sight keeps walking; no sandbox on this leg.
    if block
        if block
            ; Fase 35 etapa 11 (D320): not there yet and out of sight (other world included): put at
            ; the block. Not there yet and in sight: he keeps walking, the work starts when he arrives.
            Bool same = _SameSpace(akWorker, block)
            Bool far = !same || akWorker.GetDistance(block) > 400.0
            Bool seen = WOSK_Guards.Seen(akWorker)
            Debug.Trace("WOSK_WorkerAlias: STUMP-CHEGADA " + akWorker + " far=" + far as Int + " sameSpace=" + same as Int + " " + WOSK_Guards.SeenText(akWorker) + " realSecondsSinceIssue=" + (Utility.GetCurrentRealTime() - StorageUtil.GetFloatValue(akWorker, "WOSK_IssueRealTime", 0.0)) + " dist=" + _DistText(akWorker, block))
            if far && seen
                StorageUtil.SetIntValue(akWorker, "WOSK_StumpWait", 1)
                StorageUtil.SetFloatValue(akWorker, "WOSK_StumpWaitFrom", Utility.GetCurrentRealTime())
                RegisterForSingleUpdate(5.0)
                Debug.Trace("WOSK_WorkerAlias: STUMP-ESPERA " + akWorker + " in sight and still walking - the work starts when he arrives")
                return
            endIf
            if far
                akWorker.MoveTo(block)
                Debug.Trace("WOSK_WorkerAlias: STUMP-POSTO " + akWorker + " not in sight and not there yet - put at the block " + block)
            endIf
            _StartCutting(akWorker, block)
        endIf
    endIf
EndFunction

; Fase 35 etapa 12 (D321): the travel package goes off and the chop package takes him to the block.
Function _StartCutting(Actor akWorker, ObjectReference akBlock)
    ActorUtil.RemovePackageOverride(akWorker, _TravelPackage())
    if StorageUtil.GetIntValue(akWorker, "WOSK_RouteClockVersion", 0) == 1
        _AcquireCutTick(akWorker, akBlock)
    else
        ; Already-issued legacy contracts keep their saved work clock.
        WOSK_Stump.Use(akWorker, akBlock)
    endIf
EndFunction

; Distance to a reference, or "other space" when it means nothing.
string Function _DistText(ObjectReference akA, ObjectReference akB)
    if _SameSpace(akA, akB)
        return "" + (akA.GetDistance(akB) as Int)
    endIf
    return "other space"
EndFunction

; Fase 35 etapa 12 (D321): the firewood worker walking home in the player's sight. Every 5 s: at home ->
; the contract closes (STUMP-FIM, with the delay over the estimate); out of sight -> the travel package
; goes off and the contract closes, which moves him home (never moved in sight).
Function _StumpHomeTick(Actor akWorker)
    if StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE) != CONTRACT_TRAVELING_BACK
        StorageUtil.UnsetIntValue(akWorker, "WOSK_StumpHomeWalk")
        return
    endIf
    Float late = _ContractElapsedHours(akWorker) - _ContractTaskHours(akWorker)
    if _IsAtHome(akWorker)
        StorageUtil.UnsetIntValue(akWorker, "WOSK_StumpHomeWalk")
        Debug.Trace("WOSK_WorkerAlias: STUMP-FIM " + akWorker + " arrived home on foot, " + late + " h after the estimate " + _WhereString(akWorker))
        _ArrivedHome(akWorker, 0)
        return
    endIf
    if !WOSK_Guards.Seen(akWorker)
        StorageUtil.UnsetIntValue(akWorker, "WOSK_StumpHomeWalk")
        ActorUtil.RemovePackageOverride(akWorker, _TravelPackage())
        Debug.Trace("WOSK_WorkerAlias: STUMP-FIM " + akWorker + " out of sight (" + WOSK_Guards.SeenText(akWorker) + "), " + late + " h after the estimate - closed, moved home")
        _ResolveContractCompletion(akWorker)
        return
    endIf
    RegisterForSingleUpdate(5.0)
EndFunction

; Fase 35 etapa 11 (D320): the wait for a worker who is walking to the block in the player's sight.
; Every 5 s: arrived -> cut; out of sight -> put at the block and cut; the ceiling (data, real
; seconds) -> cut where he stands, never moved in sight.
Function _StumpWaitTick(Actor akWorker)
    ObjectReference block = StorageUtil.GetFormValue(akWorker, "WOSK_ContractDestination", None) as ObjectReference
    if !block || StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE) != CONTRACT_WORKING
        StorageUtil.UnsetIntValue(akWorker, "WOSK_StumpWait")
        Debug.Trace("WOSK_WorkerAlias: STUMP-ESPERA ends - the contract is no longer working")
        return
    endIf
    Float waited = Utility.GetCurrentRealTime() - StorageUtil.GetFloatValue(akWorker, "WOSK_StumpWaitFrom", 0.0)
    Bool same = _SameSpace(akWorker, block)
    if same && akWorker.GetDistance(block) <= 400.0
        StorageUtil.UnsetIntValue(akWorker, "WOSK_StumpWait")
        Debug.Trace("WOSK_WorkerAlias: STUMP-ESPERA arrived after " + waited + " s - cutting")
        _StartCutting(akWorker, block)
    elseIf !WOSK_Guards.Seen(akWorker)
        StorageUtil.UnsetIntValue(akWorker, "WOSK_StumpWait")
        akWorker.MoveTo(block)
        Debug.Trace("WOSK_WorkerAlias: STUMP-POSTO " + akWorker + " out of sight after " + waited + " s - put at the block")
        _StartCutting(akWorker, block)
    elseIf waited >= WOSK_Stump.Param("waitcapseconds", 120.0)
        StorageUtil.UnsetIntValue(akWorker, "WOSK_StumpWait")
        Debug.Trace("WOSK_WorkerAlias: STUMP-TETO " + akWorker + " still walking after " + waited + " s, dist=" + _DistText(akWorker, block) + " - cutting where he stands")
        _StartCutting(akWorker, block)
    else
        RegisterForSingleUpdate(5.0)
    endIf
EndFunction

Function _EnterTravelingBack(Actor akWorker)
    if _WorkerProfession(akWorker) == "cook"
        ; D234: no way back for a cook; the package stays until the contract ends.
        _AdvanceTo(akWorker, CONTRACT_TRAVELING_BACK)
        WOSK_PlayerHouse.ProbeCooking(akWorker, "leg returning")
        return
    endIf
    WOSK_Stump.StopUse(akWorker)
    if _NativeHome(akWorker) && StorageUtil.GetIntValue(akWorker, "WOSK_ExteriorRoute", 0) != 1
        ; Fase 34 etapa 2 (D299): a follower of Whiterun goes home by the package he gets
        ; back when ours are cleared (V077 F34E1.5); there is no ref to travel to.
        ActorUtil.RemovePackageOverride(akWorker, _SandboxPackage())
        _AdvanceTo(akWorker, CONTRACT_TRAVELING_BACK)
        akWorker.EvaluatePackage()
        return
    endIf
    WOSK_Stump.StopUse(akWorker)
    ; Home becomes the target before the state changes, so the position line
    ; _AdvanceTo writes names where the worker is going now.
    ActorUtil.RemovePackageOverride(akWorker, _SandboxPackage())
    ObjectReference returnTarget = _HomeTarget(akWorker)
    if StorageUtil.GetIntValue(akWorker, "WOSK_StumpRouteVersion", 0) >= 2 || StorageUtil.GetIntValue(akWorker, "WOSK_ExteriorRoute", 0) == 1
        returnTarget = StorageUtil.GetFormValue(akWorker, "WOSK_StumpContractHome", None) as ObjectReference
    endIf
    _SetTravelTarget(akWorker, returnTarget)
    if StorageUtil.GetIntValue(akWorker, "WOSK_RouteClockVersion", 0) == 1
        WOSK_WorkerState.RouteMark(akWorker, "TRAVELING_BACK")
    endIf
    _AdvanceTo(akWorker, CONTRACT_TRAVELING_BACK)
    ActorUtil.AddPackageOverride(akWorker, _TravelPackage(), 30, 0)
    StorageUtil.SetIntValue(akWorker, "WOSK_ArriveProbeN", 0)
    if StorageUtil.GetIntValue(akWorker, "WOSK_StumpRouteVersion", 0) >= 2 || StorageUtil.GetIntValue(akWorker, "WOSK_ExteriorRoute", 0) == 1
        StorageUtil.UnsetFormValue(akWorker, "WOSK_ReturnObservedCell")
        StorageUtil.UnsetIntValue(akWorker, "WOSK_ReturnNearDoor")
        _TraceFirewoodReturn(akWorker, "travel-start")
    endIf
    RegisterForSingleUpdate(5.0)
EndFunction

; Arms the timer for what is LEFT of the leg the worker is in, measured from
; the contract's start - never a fresh full leg from "now".
Function _ArmContractTimer(Actor akWorker, string asContract)
    Float taskHours = _ContractTaskHours(akWorker)
    Float legHours = _LegOutHours(akWorker)
    Float dueAt = legHours
    if asContract == CONTRACT_WORKING
        dueAt = _WorkEndHours(akWorker)
    elseIf asContract == CONTRACT_TRAVELING_BACK
        dueAt = taskHours
    endIf

    Float remaining = legHours
    Float elapsed = _ContractElapsedHours(akWorker)
    if elapsed >= 0.0
        remaining = dueAt - elapsed
    endIf
    if remaining < 0.01
        remaining = 0.01
    endIf
    RegisterForSingleUpdateGameTime(remaining)
EndFunction

; Hours since the contract was issued, or -1.0 when there is no start stamp
; (a contract issued before the clock existed).
Float Function _ContractElapsedHours(Actor akWorker)
    if !StorageUtil.HasFloatValue(akWorker, "WOSK_ContractStartHours")
        return -1.0
    endIf
    Float start = StorageUtil.GetFloatValue(akWorker, "WOSK_ContractStartHours", 0.0)
    return Utility.GetCurrentGameTime() * 24.0 - start
EndFunction

; Queue item 11: what the Workers tab prints next to a running contract. It is
; the only piece of the row the controller cannot read straight out of
; StorageUtil, because the remaining time is a subtraction against the clock and
; the task length has a fallback path (_ContractTaskHours).
;
; -1.0 means "no number to print", and it covers three different cases on
; purpose: no contract running, a contract issued before the start stamp
; existed, and a task whose length could not be resolved. The tab prints nothing
; for all three, and inventing a 0.0 there would read as "arriving now".
Float Function ContractHoursLeft()
    Actor worker = GetActorRef()
    if !worker
        return -1.0
    endIf
    string contract = StorageUtil.GetStringValue(worker, "WOSK_Contract", CONTRACT_IDLE)
    if contract == CONTRACT_IDLE || contract == CONTRACT_AWAITING_PICKUP
        return -1.0
    endIf
    Float elapsed = _ContractElapsedHours(worker)
    if elapsed < 0.0
        return -1.0
    endIf
    Float left = _ContractTaskHours(worker) - elapsed
    if left < 0.0
        ; The timer has fired late, or the player slept past the return. The
        ; contract is still standing, so the row says "0" rather than a negative
        ; number that reads as a bug.
        return 0.0
    endIf
    return left
EndFunction

; Queue item 12, scope 1: one line about where this worker is, for the tracker
; [debug] worker_tracker_seconds turns on. "" when the slot is empty or no
; contract is running - the tracker exists for the wait, and a worker standing
; at home is not the one the maintainer loses sight of (V024: it could not be
; confirmed anywhere that the worker was on the road, and the only way to find out
; was to follow her).
;
; This is a TEST AID and reads like one: raw units, not a distance in steps the
; player would recognise. The engine's unit is the only length this mod has
; measured, and inventing a conversion to metres would be a number nobody
; checked.
string Function TrackerLine()
    Actor worker = GetActorRef()
    if !worker
        return ""
    endIf
    string contract = StorageUtil.GetStringValue(worker, "WOSK_Contract", CONTRACT_IDLE)
    if contract == CONTRACT_IDLE
        return ""
    endIf
    string lifecycle = StorageUtil.GetStringValue(worker, "WOSK_Lifecycle", LIFECYCLE_AVAILABLE)
    string line = worker.GetDisplayName() + ": " + WOSK_Names.StateLabelDeparted(lifecycle, contract, _WorkerProfession(worker), StorageUtil.GetStringValue(worker, "WOSK_House", ""), StorageUtil.GetIntValue(worker, "WOSK_Departed", 1))
    Float hoursLeft = ContractHoursLeft()
    if hoursLeft >= 0.0
        line += ", " + _TimeLeftText(hoursLeft)
    endIf
    return line + ", " + _WhereFromPlayer(worker)
EndFunction

; Whole hours and whole minutes, because a Papyrus Float prints six decimals
; and "2.100000h" in a notification reads as a machine talking to itself.
string Function _TimeLeftText(Float afHours)
    Int wholeHours = afHours as Int
    Int minutes = ((afHours - (wholeHours as Float)) * 60.0) as Int
    if wholeHours <= 0
        return minutes + " min left"
    endIf
    return wholeHours + "h " + minutes + "m left"
EndFunction

; How far and which way, from where the player is standing. Across worldspaces
; a distance is meaningless (_SameSpace), and there the place name is the only
; true thing left to say.
string Function _WhereFromPlayer(Actor akWorker)
    Actor player = Game.GetPlayer()
    if !player
        return _PlaceWords(akWorker)
    endIf
    if !_SameSpace(akWorker, player)
        return _PlaceWords(akWorker) + ", too far to point at"
    endIf
    Float dx = akWorker.GetPositionX() - player.GetPositionX()
    Float dy = akWorker.GetPositionY() - player.GetPositionY()
    return (akWorker.GetDistance(player) as Int) + " units " + WOSK_Names.BearingLabel(dx, dy)
EndFunction

Function _ClearContractClock(Actor akWorker)
    StorageUtil.UnsetIntValue(akWorker, "WOSK_ExteriorRoute")
    StorageUtil.UnsetStringValue(akWorker, "WOSK_StumpFailure")
    StorageUtil.UnsetIntValue(akWorker, "WOSK_StumpFailureReturn")
    WOSK_Stump.StopUse(akWorker)
    _ClearCutRecovery(akWorker)
    _ClearFirewoodExit(akWorker)
    StorageUtil.UnsetFormValue(akWorker, "WOSK_ReturnDoor")
    StorageUtil.UnsetFormValue(akWorker, "WOSK_ReturnObservedCell")
    StorageUtil.UnsetIntValue(akWorker, "WOSK_ReturnNearDoor")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_ReturnSampleReal")
    ObjectReference proxy = StorageUtil.GetFormValue(akWorker, "WOSK_StumpProxy", None) as ObjectReference
    StorageUtil.UnsetFormValue(akWorker, "WOSK_StumpProxy")
    if proxy
        proxy.Delete()
    endIf
    WOSK_WorkerState.RouteClear(akWorker)
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_ContractStartHours")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_ContractTaskHours")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_StumpLegOut")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_StumpWork")
EndFunction

; Fase 35 etapa 11 (D320): where the legs end, in hours since the issue. A firewood contract has
; its own (the way out, then the working hour); every other contract is thirds of its length.
Float Function _LegOutHours(Actor akWorker)
    Float own = StorageUtil.GetFloatValue(akWorker, "WOSK_StumpLegOut", -1.0)
    if own > 0.0 && StorageUtil.GetIntValue(akWorker, "WOSK_ContractStump", 0) == 1
        return own
    endIf
    return _ContractTaskHours(akWorker) / 3.0
EndFunction

Float Function _WorkEndHours(Actor akWorker)
    Float own = StorageUtil.GetFloatValue(akWorker, "WOSK_StumpWork", -1.0)
    if own > 0.0 && StorageUtil.GetFloatValue(akWorker, "WOSK_StumpLegOut", -1.0) > 0.0 && StorageUtil.GetIntValue(akWorker, "WOSK_ContractStump", 0) == 1
        return StorageUtil.GetFloatValue(akWorker, "WOSK_StumpLegOut", 0.0) + own
    endIf
    return _ContractTaskHours(akWorker) / 3.0 * 2.0
EndFunction

; abPush=false: the caller pushes the panel itself, later (OnDeath, which must
; free the alias before the slow push - V046 ENC06, D175).
Function _AdvanceTo(Actor akWorker, string asNewContractState, Bool abPush = true)
    string old = StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE)
    StorageUtil.SetStringValue(akWorker, "WOSK_Contract", asNewContractState)
    if asNewContractState != CONTRACT_WORKING
        WOSK_Stump.StopUse(akWorker)
    endIf
    ; Fase 26 conserto 1 (D233): the dialogue reads the state as a faction rank.
    WOSK_WorkerState.Mirror(akWorker, asNewContractState)
    Debug.Trace("WOSK_WorkerAlias: " + akWorker + " contract " + old + " -> " + asNewContractState)
    _TracePosition(akWorker, "contract now " + asNewContractState)
    ; Fase 25 (D227): every way out of a contract (delivery, timeout, retirement,
    ; death) lands on IDLE through here.
    if asNewContractState == CONTRACT_IDLE
        WOSK_Backpack.Strip(akWorker)
    endIf
    ; Fase 30 (D245): the hunter has the bow in hand at the work
    ; site and puts it away for the road and the town.
    if _WorkerProfession(akWorker) == "hunter"
        if asNewContractState == CONTRACT_WORKING
            WOSK_Gear.DrawAtWork(akWorker)
        else
            WOSK_Gear.PutAway(akWorker)
        endIf
    endIf
    ; Queue item 11: this is the single funnel every contract transition goes
    ; through, which is what makes the Workers tab live instead of a snapshot.
    if abPush
        WOSK_PanelBridgeScript.PushPanelState()
    endIf
EndFunction

; WORKING --(sucesso)--> AVAILABLE, --(leve)--> INJURED_MINOR, --(grave)-->
; RETIRED, --(morte)--> DEAD. Delivered batch/gold only apply on a lifecycle
; result that leaves the worker alive to hand it over - matches the
; reference model's apply_incident_to_lifecycle().
;
; Fase 35 etapa 6 (V096): a contract resolves ONCE. Three callers reach this (the clock, the
; arrival probe, the pickup) and the body has latent calls, so a second caller used to enter
; while the first was still inside (17:19:43 and 17:19:45, two "Injured" lines). Refused when the
; contract is already IDLE or AWAITING_PICKUP (resolved), and while another call is inside.
Function _ResolveContractCompletion(Actor akWorker)
    if StorageUtil.GetStringValue(akWorker, "WOSK_StumpFailure", "") != ""
        _StumpFailureReturnTick(akWorker)
        return
    endIf
    if StorageUtil.GetIntValue(akWorker, "WOSK_StumpRouteVersion", 0) >= 3 || StorageUtil.GetIntValue(akWorker, "WOSK_ExteriorRoute", 0) == 1
        ObjectReference homeRef = StorageUtil.GetFormValue(akWorker, "WOSK_StumpContractHome", None) as ObjectReference
        if StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE) != CONTRACT_TRAVELING_BACK || !homeRef
            return
        endIf
        if !_SameSpace(akWorker, homeRef) || akWorker.GetDistance(homeRef) > HOME_ARRIVAL_RADIUS_UNITS
            Debug.Trace("WOSK_WorkerAlias: STUMP-COMPLETION-HELD pickup=0 reason=home_arrival_not_observed " + _WhereString(akWorker))
            return
        endIf
    endIf
    string current = StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE)
    if current == CONTRACT_IDLE || current == CONTRACT_AWAITING_PICKUP
        Debug.Trace("WOSK_WorkerAlias: RESOLUCAO-DOBRO-RECUSADA " + akWorker + " - contract is already " + current)
        return
    endIf
    Float now = Utility.GetCurrentRealTime()
    Float since = StorageUtil.GetFloatValue(akWorker, "WOSK_ResolveSince", 0.0)
    if since > 0.0 && now >= since && now - since < 30.0
        Debug.Trace("WOSK_WorkerAlias: RESOLUCAO-DOBRO-RECUSADA " + akWorker + " - another call is resolving it (" + (now - since) + " s)")
        return
    endIf
    StorageUtil.SetFloatValue(akWorker, "WOSK_ResolveSince", now)
    _ResolveContractBody(akWorker)
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_ResolveSince")
EndFunction

Function _ResolveContractBody(Actor akWorker)
    ; V014 (D102): an encounter bandit still alive no longer decides anything.
    _UnwatchThreat(akWorker)
    StorageUtil.UnsetFormValue(akWorker, "WOSK_EncounterThreat")
    ; Fase 35 etapa 4 (D313, V088): the guard comes back with the worker and goes to his post;
    ; he is never left on the map.
    WOSK_Guards.Detach(akWorker, "contract resolved")
    ; The legs are over; the AWAITING_PICKUP timeout below is armed on its own.
    _ClearContractClock(akWorker)
    ; Fase 15: the gear multiplier stored at issue (1.0 for a contract issued
    ; before it existed, or without a bow).
    Float gearMultiplier = StorageUtil.GetFloatValue(akWorker, "WOSK_ContractGear", 1.0)
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_ContractGear")
    string outcome = StorageUtil.GetStringValue(akWorker, "WOSK_IncidentOutcome", OUTCOME_SUCCESS)
    ; Fase 34 etapa 4 (A2): a follower does not die of a contract result; death is a serious injury.
    if outcome == OUTCOME_DEATH && WOSK_Followers.IsFollower(akWorker)
        Debug.Trace("WOSK_WorkerAlias: " + akWorker + " is a follower - outcome DEATH becomes MAJOR")
        outcome = OUTCOME_MAJOR
    endIf
    string profession = _WorkerProfession(akWorker)
    string taskId = StorageUtil.GetStringValue(akWorker, "WOSK_TaskId", "")
    string tier = StorageUtil.GetStringValue(akWorker, "WOSK_Tier", "apprentice")
    Int taskIndex = _FindTaskIndex(profession, taskId)

    if outcome == OUTCOME_SUCCESS
        Float batchMin = WOSK_Registry.GetTaskFloat(profession, taskIndex, "batchMin", 0.0)
        Float batchMax = WOSK_Registry.GetTaskFloat(profession, taskIndex, "batchMax", 0.0)
        Float yieldMultiplier = WOSK_Registry.GetTierFloat(profession, tier, "yieldMultiplier", 1.0) * gearMultiplier
        Float roll = Utility.RandomFloat(0.0, 1.0)
        Int qty = Math.Floor((batchMin + roll * (batchMax - batchMin)) * yieldMultiplier) as Int
        if qty < 1
            qty = 1
        endIf
        Int rolledQty = qty
        ; D105 etapa 3: never more than the reserved veins hold; the veins not
        ; emptied go back to the source. A contract issued before etapa 3 has no
        ; reservation and keeps its rolled batch.
        Int reserved = StorageUtil.GetIntValue(akWorker, "WOSK_ContractVeins", -1)
        Int veinsUsed = -1
        if reserved >= 0
            string slotSource = StorageUtil.GetStringValue(akWorker, "WOSK_ContractSource", "")
            Float unitsPerVein = WOSK_DepletionScript.SourceUnitsPerSlot(SourceHold(), slotSource, profession, taskIndex)
            qty = WOSK_DepletionScript.CapDeliveredQty(qty, unitsPerVein, reserved)
            veinsUsed = WOSK_DepletionScript.VeinsUsed(qty, unitsPerVein, reserved)
        endIf
        Debug.Trace("WOSK_WorkerAlias: batch rolled - worker=" + akWorker + " task=" + taskId + " tier=" + tier + \
                    " batchMin=" + batchMin + " batchMax=" + batchMax + " roll=" + roll + \
                    " yieldMultiplier=" + yieldMultiplier + " gear=" + gearMultiplier + " rolled=" + rolledQty + " veinsReserved=" + reserved + \
                    " veinsUsed=" + veinsUsed + " qty=" + qty)
        StorageUtil.SetIntValue(akWorker, "WOSK_PendingDeliveryQty", qty)
        if reserved >= 0
            string sourceId = StorageUtil.GetStringValue(akWorker, "WOSK_ContractSource", "")
            string resourceType = StorageUtil.GetStringValue(akWorker, "WOSK_ContractResourceType", "")
            StorageUtil.UnsetIntValue(akWorker, "WOSK_ContractVeins")
            WOSK_DepletionScript.Settle(SourceHold(), sourceId, resourceType, reserved, veinsUsed)
        endIf

        Int completedSoFar = StorageUtil.GetIntValue(akWorker, "WOSK_ContractsCompleted", 0)
        StorageUtil.SetIntValue(akWorker, "WOSK_ContractsCompleted", completedSoFar + 1)
        StorageUtil.SetStringValue(akWorker, "WOSK_Lifecycle", LIFECYCLE_AVAILABLE)
        _MaybeAdvanceTier(akWorker)
        ; Fase 34 etapa 6 (D309, V088): the notice names the place he is at, after he is put there.
        _PlaceAtNativeHome(akWorker)
        Debug.Notification("Honest Work: " + akWorker.GetDisplayName() + " is back at " + HomePlaceName(akWorker) + " with " + qty + " units.")

    else
        _ReleaseContractVeins(akWorker, "outcome " + outcome)
    endIf

    if outcome == OUTCOME_MINOR
        Int priorMinorInjuries = StorageUtil.GetIntValue(akWorker, "WOSK_MinorInjuries", 0)
        StorageUtil.SetIntValue(akWorker, "WOSK_MinorInjuries", priorMinorInjuries + 1)
        StorageUtil.SetStringValue(akWorker, "WOSK_Lifecycle", LIFECYCLE_INJURED_MINOR)
        ; Fase 28 conserto 1 (D238, V060): says what the injury cost - the contract
        ; brought nothing - and that he takes no work until cured.
        Debug.Notification("Honest Work: " + akWorker.GetDisplayName() + " was injured. The contract brought nothing, and they cannot work until cured.")

    elseIf outcome == OUTCOME_MAJOR && WOSK_Followers.IsFollower(akWorker)
        ; Fase 34 etapa 4 (P5): no pension for a follower; he leaves the service at once (below).
        StorageUtil.SetStringValue(akWorker, "WOSK_Lifecycle", LIFECYCLE_AVAILABLE)
        Debug.Notification("Honest Work: " + akWorker.GetDisplayName() + " was badly hurt at work and is released from your service" + _HeadsBackTo(akWorker) + ". No pension is due.")

    elseIf outcome == OUTCOME_MAJOR
        StorageUtil.SetStringValue(akWorker, "WOSK_Lifecycle", LIFECYCLE_RETIRED)
        ; Fase 31 conserto 1 (D257, V063): the worker is named, and the notice says what
        ; it takes to free the place. He stays on the list until the player pays.
        Debug.Notification("Honest Work: " + akWorker.GetDisplayName() + " was badly hurt at work and has retired. Pay " + PensionFee() + " gold to release the place.")

    elseIf outcome == OUTCOME_DEATH
        StorageUtil.SetStringValue(akWorker, "WOSK_Lifecycle", LIFECYCLE_DEAD)
        Debug.Notification("Honest Work: your worker did not survive the contract.")
    endIf

    Debug.Trace("WOSK_WorkerAlias: contract resolved - worker=" + akWorker + " outcome=" + outcome)
    ; Fase 17 (D168): the panel's history. The batch is valued at the game's
    ; own price of the output (the reference price), read before the slot
    ; is cleared below.
    Int deliveredQty = 0
    Int deliveredValue = 0
    if outcome == OUTCOME_SUCCESS
        deliveredQty = StorageUtil.GetIntValue(akWorker, "WOSK_PendingDeliveryQty", 0)
        deliveredValue = Math.Floor(deliveredQty * _TaskUnitPrice(profession, taskIndex) + 0.5) as Int
        if deliveredValue < 0
            deliveredValue = 0
        endIf
    endIf
    WOSK_LedgerScript.RecordOutcome(akWorker, outcome, taskId, deliveredQty, deliveredValue)

    if outcome == OUTCOME_SUCCESS
        _AdvanceTo(akWorker, CONTRACT_AWAITING_PICKUP)
        _ReturnHomeIfConfigured(akWorker)
        RegisterForSingleUpdateGameTime(7.0 * 24.0)
    elseIf outcome == OUTCOME_MINOR
        _PlaceAtNativeHome(akWorker)
        ; Fase 28 conserto 1 (D238, V060): an injured contract has no batch, so there is
        ; nothing to wait for - straight to IDLE (Cure is a lifecycle order), never an
        ; AWAITING_PICKUP whose Collect hands over zero.
        _AdvanceTo(akWorker, CONTRACT_IDLE)
        _ReturnHomeIfConfigured(akWorker)
    elseIf outcome == OUTCOME_MAJOR && WOSK_Followers.IsFollower(akWorker)
        ; Fase 34 etapa 4 (P5): Fire() is the release (SendAway -> ReleaseFollower), free for him.
        _AdvanceTo(akWorker, CONTRACT_IDLE, false)
        Fire()
    elseIf outcome == OUTCOME_MAJOR
        ; Fase 31 conserto 1 (D257, V063): RETIRED no longer frees the slot nor sends the
        ; worker away. He keeps the place, takes no contract, goes home like an injured
        ; one, and leaves only when the player pays the pension (FireForFee), which ends
        ; in Fire(): SendAway BEFORE Clear, as D104 requires.
        _AdvanceTo(akWorker, CONTRACT_IDLE)
        _ReturnHomeIfConfigured(akWorker)
        WOSK_PanelBridgeScript.PushPanelState()
    else
        ; DEAD -> [slot liberado], no batch to pick up. A dead one leaves its body.
        _AdvanceTo(akWorker, CONTRACT_IDLE)
        Clear()
        ; After Clear(), not before: the list is built from the aliases that still hold an actor.
        WOSK_PanelBridgeScript.PushPanelState()
    endIf
EndFunction

; D149 (Fase 12, V029 p.4): housecarl path. Same as PickUp but delivers to
; akHousecarl's inventory instead of the player's. Caller must have verified
; Thane + housecarl alive; this function only validates the batch is ready
; and logs the housecarl FormID before AddItem (contract 6 before 7).
Bool Function CollectViaHousecarl(Actor akHousecarl)
    if !akHousecarl
        Debug.Trace("WOSK_WorkerAlias: CollectViaHousecarl refused - no housecarl")
        Debug.Notification("Honest Work: no housecarl assigned for this hold.")
        _Outcome("collect", "NO_HOUSECARL")
        return false
    endIf
    return _PickUpTo(akHousecarl)
EndFunction

; Player collects the batch (called externally, e.g. by
; WOSK_PanelBridgeScript). Returns false if there is nothing pending.
; D105 etapa 2 (2026-09-15): a refusal tells the player why - it used
; to be silent, and the panel always says "requested" - and a worker already
; home while TRAVELING_BACK has the contract resolved now instead of waiting
; for the clock. The rolled outcome stands; a road encounter not yet due is
; skipped, as it would be by the worker arriving.
;
; Fase 28 conserto 1 (D238, V060): abRequireNear is the panel's Collect - it
; works only with the worker and the player in the same cell (open ground: within
; NearPickupUnits). The dialogue's "I want to collect" passes false: speaking to the
; worker is already being near. The housecarl path never asks for it.
Bool Function PickUp(Bool abRequireNear = false)
    return _PickUpTo(Game.GetPlayer(), abRequireNear)
EndFunction

Float Function NearPickupUnits() global
    return 1500.0
EndFunction

; Same cell as the player; on open ground (a cell there is a 4096-unit square) the
; same worldspace within NearPickupUnits, the worker loaded. ASSUMPTION (D238): the
; outdoor radius is a guess at "close enough to walk up to"; the maintainer judges it.
Bool Function _IsNearPlayer(Actor akWorker)
    Actor player = Game.GetPlayer()
    if !akWorker || !player
        return false
    endIf
    Cell workerCell = akWorker.GetParentCell()
    if workerCell && workerCell == player.GetParentCell()
        return true
    endIf
    if akWorker.GetWorldSpace() && akWorker.Is3DLoaded() && _SameSpace(akWorker, player)
        return akWorker.GetDistance(player) <= NearPickupUnits()
    endIf
    return false
EndFunction

; What the Workers tab gets in the hours field (the DLL passes the float as it is):
; the running contract's hours left, or for a worker AWAITING_PICKUP a code below
; -1 that the page words (model.ts PICKUP_*): -2 collectable now, -3 too far from
; the player, -4 nothing to collect.
Float Function PanelHoursLeft()
    Actor worker = GetActorRef()
    if worker && StorageUtil.GetStringValue(worker, "WOSK_Contract", CONTRACT_IDLE) == CONTRACT_AWAITING_PICKUP
        if StorageUtil.GetIntValue(worker, "WOSK_PendingDeliveryQty", 0) <= 0
            return -4.0
        endIf
        if !_IsNearPlayer(worker)
            return -3.0
        endIf
        return -2.0
    endIf
    if worker && (StorageUtil.GetStringValue(worker, "WOSK_TaskId", "") == "labor_firewood" || StorageUtil.GetIntValue(worker, "WOSK_ExteriorRoute", 0) == 1) && StorageUtil.GetStringValue(worker, "WOSK_Contract", CONTRACT_IDLE) != CONTRACT_IDLE
        string phase = StorageUtil.GetStringValue(worker, "WOSK_Contract", CONTRACT_IDLE)
        if StorageUtil.GetIntValue(worker, "WOSK_RouteClockVersion", 0) == 1
            return WOSK_WorkerState.RouteHoursLeft(worker, phase)
        endIf
        ; A prior contract has no trustworthy out/back start. Preserve its saved
        ; work clock when present, but never migrate or restart it from now.
        Float workStart = StorageUtil.GetFloatValue(worker, "WOSK_StumpWorkStart", -1.0)
        Float workBudget = StorageUtil.GetFloatValue(worker, "WOSK_StumpWork", -1.0)
        if phase == CONTRACT_WORKING && workStart >= 0.0 && workBudget > 0.0
            Float left = workBudget - (Utility.GetCurrentGameTime() * 24.0 - workStart)
            if left <= 0.0
                return -5.0
            endIf
            return left
        endIf
        return -6.0
    endIf
    return ContractHoursLeft()
EndFunction

Bool Function _PickUpTo(ObjectReference akTarget, Bool abRequireNear = false)
    Actor worker = GetActorRef()
    if !worker
        Debug.Trace("WOSK_WorkerAlias: PickUp refused - slot " + GetID() + " is empty")
        Debug.Notification("Honest Work: nobody is hired in slot " + GetID() + ".")
        _Outcome("collect", "EMPTY")
        return false
    endIf
    string contract = StorageUtil.GetStringValue(worker, "WOSK_Contract", CONTRACT_IDLE)
    if contract == CONTRACT_TRAVELING_BACK && _IsAtHome(worker)
        Debug.Trace("WOSK_WorkerAlias: " + worker + " already home while TRAVELING_BACK, contract resolved on pickup " + _WhereString(worker))
        UnregisterForUpdateGameTime()
        ActorUtil.RemovePackageOverride(worker, _TravelPackage())
        WOSK_PlayerHouse.StopCooking(worker)
        _ResolveContractCompletion(worker)
        if GetActorRef() != worker
            ; RETIRED/DEAD: resolved, alias cleared, nothing to hand over.
            _Outcome("collect", "RESOLVED")
            return false
        endIf
        contract = StorageUtil.GetStringValue(worker, "WOSK_Contract", CONTRACT_IDLE)
        if contract == CONTRACT_IDLE
            ; An injury ended it: no batch, and the injury was already said.
            _Outcome("collect", "RESOLVED")
            return false
        endIf
    endIf
    if contract != CONTRACT_AWAITING_PICKUP
        string reason = " has no batch to pick up."
        if contract == CONTRACT_TRAVELING_TO
            reason = " is still on the way to the source."
        elseIf contract == CONTRACT_WORKING
            reason = " is still working at the source."
        elseIf contract == CONTRACT_TRAVELING_BACK
            reason = " is still on the way back."
        endIf
        Debug.Trace("WOSK_WorkerAlias: PickUp refused - " + worker + " contract=" + contract + " " + _WhereString(worker))
        Debug.Notification("Honest Work: " + worker.GetDisplayName() + reason)
        _Outcome("collect", "NOT_READY", contract)
        return false
    endIf
    Int qty = StorageUtil.GetIntValue(worker, "WOSK_PendingDeliveryQty", 0)
    string taskId = StorageUtil.GetStringValue(worker, "WOSK_TaskId", "")
    if qty <= 0
        ; Fase 28 conserto 1 (D238): a Collect that hands over zero is never silent. A
        ; contract that left no batch (a save from before the injured contract went to
        ; IDLE) is closed here, and the player is told.
        Debug.Trace("WOSK_WorkerAlias: PickUp with no batch - " + worker + " task=" + taskId + " qty=" + qty + ", contract closed")
        Debug.Notification("Honest Work: " + worker.GetDisplayName() + " has nothing to hand over.")
        StorageUtil.UnsetIntValue(worker, "WOSK_PendingDeliveryQty")
        _AdvanceTo(worker, CONTRACT_IDLE)
        _ReturnHomeIfConfigured(worker)
        _Outcome("collect", "NO_BATCH")
        return false
    endIf
    if abRequireNear && !_IsNearPlayer(worker)
        Debug.Trace("WOSK_WorkerAlias: PickUp refused - " + worker + " is not near the player " + _WhereString(worker) + " playerCell=" + Game.GetPlayer().GetParentCell())
        Debug.Notification("Honest Work: " + worker.GetDisplayName() + " is too far away. Go to them to collect.")
        _Outcome("collect", "TOO_FAR")
        return false
    endIf
    Int taskIndex = _FindTaskIndex(_WorkerProfession(worker), taskId)
    ; Claim before AddItem: UI, timeout and dismissal cannot hand the same batch twice.
    qty = StorageUtil.PluckIntValue(worker, "WOSK_PendingDeliveryQty", 0)
    if qty <= 0
        return false
    endIf
    if taskId == "labor_sawlog"
        akTarget = Game.GetPlayer()
    endIf
    ObjectReference dest = akTarget
    ; Housecarl path logs FormID explicitly (D149).
    if akTarget != Game.GetPlayer()
        Debug.Trace("WOSK_WorkerAlias: PickUp delivering to housecarl - " + worker + " task=" + taskId + " qty=" + qty + " housecarl=" + akTarget + " housecarlFormID=" + (akTarget as Actor).GetFormID())
        dest = akTarget
    else
        dest = _DeliveryTargetOr(worker, Game.GetPlayer())
        Debug.Trace("WOSK_WorkerAlias: PickUp delivering - " + worker + " task=" + taskId + " qty=" + qty + " to=" + dest)
    endIf
    if qty > 0 && taskIndex >= 0
        _DeliverTaskOutputs(dest, _WorkerProfession(worker), taskIndex, qty)
    endIf
    _AdvanceTo(worker, CONTRACT_IDLE)
    _ReturnHomeIfConfigured(worker)
    if akTarget != Game.GetPlayer()
        Debug.Notification("Honest Work: " + qty + " units delivered to your housecarl.")
        _Outcome("collect", "COLLECTED", "HOUSECARL", qty)
    else
        _Outcome("collect", "COLLECTED", "", qty)
    endIf
    return true
EndFunction

Function _DepositToShipmentChestAndFree(Actor akWorker)
    ; "Deposita o lote num bau de remessa" - no shipment chest reference
    ; exists yet in this project; the batch is handed to the delivery
    ; target configured for this hold (D078), or, if
    ; none was set, straight to the worker's own inventory (default,
    ; unchanged since Fase 5) - either way the player can still recover it.
    Int qty = StorageUtil.PluckIntValue(akWorker, "WOSK_PendingDeliveryQty", 0)
    string taskId = StorageUtil.GetStringValue(akWorker, "WOSK_TaskId", "")
    string profession = _WorkerProfession(akWorker)
    Int taskIndex = _FindTaskIndex(profession, taskId)
    if qty > 0 && taskIndex >= 0
        _DeliverTaskOutputs(_DeliveryTargetOr(akWorker, akWorker), profession, taskIndex, qty)
    endIf
    _AdvanceTo(akWorker, CONTRACT_IDLE)
    _ReturnHomeIfConfigured(akWorker)
EndFunction

; Hands a waiting batch over on dismissal and returns the sentence to append
; to the dismissal notification - "" when there is nothing waiting. The target
; is the hold's configured delivery target (D078) or the player,
; never the worker: see the comment on Fire() for why this does not reuse
; _DepositToShipmentChestAndFree.
string Function _HandOverPendingBatch(Actor akWorker)
    Int qty = StorageUtil.PluckIntValue(akWorker, "WOSK_PendingDeliveryQty", 0)
    if qty <= 0
        return ""
    endIf
    string taskId = StorageUtil.GetStringValue(akWorker, "WOSK_TaskId", "")
    string profession = _WorkerProfession(akWorker)
    Int taskIndex = _FindTaskIndex(profession, taskId)
    if taskIndex < 0
        Debug.Trace("WOSK_WorkerAlias: dismissal with qty=" + qty + " but task '" + taskId + \
                    "' is unknown to profession '" + profession + "' - nothing to hand over")
        return ""
    endIf
    ObjectReference target = _DeliveryTargetOr(akWorker, Game.GetPlayer())
    Debug.Trace("WOSK_WorkerAlias: dismissal handing over - " + akWorker + " task=" + taskId + \
                " qty=" + qty + " to=" + target)
    _DeliverTaskOutputs(target, profession, taskIndex, qty)
    return " " + qty + " units handed over."
EndFunction

Function Cure()
    Actor worker = GetActorRef()
    if worker && StorageUtil.GetStringValue(worker, "WOSK_Lifecycle", "") == LIFECYCLE_INJURED_MINOR
        StorageUtil.SetStringValue(worker, "WOSK_Lifecycle", LIFECYCLE_AVAILABLE)
        Debug.Trace("WOSK_WorkerAlias: " + worker + " cured, back to AVAILABLE")
        ; Lifecycle changes do not pass through _AdvanceTo, so the Workers tab
        ; is pushed here too - it prints the lifecycle over the contract state.
        WOSK_PanelBridgeScript.PushPanelState()
        _Outcome("cure", "CURED")
    elseIf worker
        _Outcome("cure", "NOT_INJURED", StorageUtil.GetStringValue(worker, "WOSK_Lifecycle", ""))
    else
        _Outcome("cure", "EMPTY")
    endIf
EndFunction

; 2026-09-21 (Parte 2 em jogo): dismissing a worker used to be completely
; silent - no notification at all - and it dropped WOSK_PendingDeliveryQty on
; the floor. The batch never exists as an item (only PickUp's
; _DeliverTaskOutputs creates one), so firing a worker sitting in
; AWAITING_PICKUP made the units AND the gold that paid for them vanish with
; nothing written anywhere. The 7-day timeout already answers the same
; situation - batch ready, nobody collected - by handing it over
; (_DepositToShipmentChestAndFree), so dismissal answers it the same way.
; _DepositToShipmentChestAndFree itself is NOT reusable here: its fallback
; target is the worker's own inventory, and a dismissed worker is disabled
; and (when run-time created) deleted, which would destroy the batch instead
; of delivering it. The fallback here is the player, as in PickUp().
Function Fire()
    Actor worker = GetActorRef()
    Int workerFormId = 0
    string handedOver = ""
    if worker
        workerFormId = worker.GetFormID()
        Debug.Trace("WOSK_WorkerAlias: " + worker + " dismissed")
        ActorUtil.ClearPackageOverride(worker)
        ; D223: a dismissed worker no longer lives in the player's house.
        WOSK_PlayerHouse.ClearHouse(worker)
        ; Fase 25 (D227): a dismissed worker does not keep the backpack.
        WOSK_Backpack.Strip(worker)
        UnregisterForUpdateGameTime()
        _UnwatchThreat(worker)
        StorageUtil.UnsetFormValue(worker, "WOSK_EncounterThreat")
        _ReleaseContractVeins(worker, "dismissed")
        _ClearContractClock(worker)
        handedOver = _HandOverPendingBatch(worker)
        if StorageUtil.GetStringValue(worker, "WOSK_Lifecycle", "") == LIFECYCLE_RETIRED
            Debug.Notification("Honest Work: " + worker.GetDisplayName() + " has been pensioned off." + handedOver)
        elseIf WOSK_Followers.IsFollower(worker)
            Debug.Notification("Honest Work: " + worker.GetDisplayName() + " is released" + _HeadsBackTo(worker) + "." + handedOver)
        else
            Debug.Notification("Honest Work: " + worker.GetDisplayName() + " has been dismissed." + handedOver)
        endIf
        if StorageUtil.GetStringValue(worker, "WOSK_Lifecycle", "") == LIFECYCLE_RETIRED
            _Outcome("dismiss", "PENSIONED", worker.GetDisplayName())
        else
            _Outcome("dismiss", "DISMISSED", worker.GetDisplayName())
        endIf
    endIf
    ; D104: a dismissed worker leaves the game. SendAway runs BEFORE Clear():
    ; the filled alias is the only persistence anchor of a run-time actor, so
    ; clearing it first frees the form and every call after that finds no
    ; native object bound - the CTD measured in 2026-09-21, Parte 2.
    WOSK_PanelBridgeScript.GetController().SendAway(worker, workerFormId)
    Clear()
    ; After Clear(), not before: the row has to disappear from the tab, and the
    ; list is built by reading which aliases still hold an actor.
    WOSK_PanelBridgeScript.PushPanelState()
EndFunction

; Fase 31 (D248): what dismissing this worker costs, in gold. A fraction of the tier's
; hiringFee, high on the day of the hire and falling linearly to a floor after
; dismissFeeDays days of service (all three in professions\*.json). A worker with no
; hire day on record (hired before this version) is read as long in service: the floor.
; A contract in progress is neither refunded nor charged extra: the fee is only this.
Int Function DismissalFee()
    Actor worker = GetActorRef()
    if !worker
        return 0
    endIf
    ; Fase 31 conserto 1 (D257): a worker retired by an accident is released for the
    ; pension, not for the dismissal fee; the panel reads this one number for both.
    if StorageUtil.GetStringValue(worker, "WOSK_Lifecycle", "") == LIFECYCLE_RETIRED
        return PensionFee()
    endIf
    ; Fase 34 etapa 2 (A4): releasing a follower is free.
    if WOSK_Followers.IsFollower(worker)
        return 0
    endIf
    string profession = StorageUtil.GetStringValue(worker, "WOSK_Profession", "miner")
    string tier = StorageUtil.GetStringValue(worker, "WOSK_Tier", "apprentice")
    Float hiring = WOSK_Registry.GetTierInt(profession, tier, "hiringFee", 0) as Float
    Float startFrac = WOSK_Registry.GetTierFloat(profession, tier, "dismissFeeStart", 0.0)
    Float floorFrac = WOSK_Registry.GetTierFloat(profession, tier, "dismissFeeFloor", 0.0)
    Float span = WOSK_Registry.GetTierInt(profession, tier, "dismissFeeDays", 1) as Float
    if span < 1.0
        span = 1.0
    endIf
    Float served = span
    if StorageUtil.HasFloatValue(worker, "WOSK_HiredDay")
        served = Utility.GetCurrentGameTime() - StorageUtil.GetFloatValue(worker, "WOSK_HiredDay", 0.0)
    endIf
    if served < 0.0
        served = 0.0
    endIf
    Float t = served / span
    if t > 1.0
        t = 1.0
    endIf
    Float frac = startFrac - (startFrac - floorFrac) * t
    return Math.Floor(hiring * frac + 0.5)
EndFunction

; Fase 31 conserto 1 (D257, V063): what releasing a worker retired by a MAJOR accident
; costs - the tier's hiringFee times pensionMultiplier (3.0 by default, per tier in
; professions\*.json, the maintainer tunes it there). A contract in progress does not exist
; for him: a retired worker has none.
Int Function PensionFee()
    Actor worker = GetActorRef()
    if !worker
        return 0
    endIf
    string profession = StorageUtil.GetStringValue(worker, "WOSK_Profession", "miner")
    string tier = StorageUtil.GetStringValue(worker, "WOSK_Tier", "apprentice")
    Float hiring = WOSK_Registry.GetTierInt(profession, tier, "hiringFee", 0) as Float
    Float mult = WOSK_Registry.GetTierFloat(profession, tier, "pensionMultiplier", 3.0)
    Int fee = Math.Floor(hiring * mult + 0.5)
    if fee < 0
        fee = 0
    endIf
    return fee
EndFunction

; The dismissal the player asks for - the panel and the dialogue both come here. Without
; the fee in the pocket it is refused and the worker stays (D248, alternative dropped:
; charging "what there is"). Fire() itself stays free: it is the clean-up every other
; path and the tests use. Returns true when the worker was dismissed.
Bool Function FireForFee()
    Actor worker = GetActorRef()
    if !worker
        return false
    endIf
    Int fee = DismissalFee()
    Bool pension = StorageUtil.GetStringValue(worker, "WOSK_Lifecycle", "") == LIFECYCLE_RETIRED
    string what = "dismissing "
    if pension
        what = "pensioning off "
    endIf
    if fee > 0
        Actor player = Game.GetPlayer()
        Form goldForm = Game.GetFormFromFile(0x0000000F, "Skyrim.esm")
        Int have = player.GetItemCount(goldForm)
        if have < fee
            Debug.Trace("WOSK_WorkerAlias: " + what + "refused, fee " + fee + " gold, player has " + have)
            Debug.Notification("Honest Work: " + what + worker.GetDisplayName() + " costs " + fee + " gold; you carry " + have + ".")
            if pension
                _Outcome("dismiss", "PENSION_GOLD", "" + have, fee)
            else
                _Outcome("dismiss", "GOLD", "" + have, fee)
            endIf
            return false
        endIf
        player.RemoveItem(goldForm, fee, true)
        Debug.Trace("WOSK_WorkerAlias: " + what + "fee " + fee + " gold paid for " + worker)
        if pension
            ; The totals count it as gold spent, and the statement says it by name.
            StorageUtil.AdjustIntValue(None, "WOSK_StatGoldSpent", fee)
            WOSK_LedgerScript.RecordEvent("PENSIONED", worker, "", 0, fee)
        endIf
    elseIf pension
        WOSK_LedgerScript.RecordEvent("PENSIONED", worker, "", 0, 0)
    endIf
    Fire()
    return true
EndFunction

; ---------------------------------------------------------------------------
; Encounter on the road
; ---------------------------------------------------------------------------

Function CheckEncounter()
    Actor worker = GetActorRef()
    if !worker
        return
    endIf
    if StorageUtil.GetIntValue(worker, "WOSK_EncounterResolved", 0) != 0
        return
    endIf
    string outcome = StorageUtil.GetStringValue(worker, "WOSK_IncidentOutcome", OUTCOME_SUCCESS)
    if outcome == OUTCOME_SUCCESS
        return
    endIf
    if !StorageUtil.HasFloatValue(worker, "WOSK_IncidentEventGameTime")
        return
    endIf
    Float eventTime = StorageUtil.GetFloatValue(worker, "WOSK_IncidentEventGameTime", 0.0)
    Float nowHours = Utility.GetCurrentGameTime() * 24.0
    if nowHours < eventTime || nowHours > eventTime + ENCOUNTER_WINDOW_HOURS
        return
    endIf

    Actor player = Game.GetPlayer()
    if player.GetDistance(worker) > ENCOUNTER_RADIUS_UNITS
        return
    endIf

    StorageUtil.SetIntValue(worker, "WOSK_EncounterResolved", 1)
    Debug.Trace("WOSK_WorkerAlias: encounter triggered for " + worker)
    worker.EnableAI(true)
    ActorBase threatBase = Game.GetFormFromFile(0x000F62D7, "Skyrim.esm") as ActorBase
    ; // ASSUMPTION: no spec pins down a threat "conforme tier da tarefa" -
    ; one generic confirmed-real leveled bandit (LvlBanditMeleeAnyAggro1536)
    ; is used for every tier for now, not a per-tier roster.
    if threatBase
        ; V014 (D102): kept so OnActorKilled can tell this bandit's death apart
        ; from any other kill in the game.
        Actor threat = worker.PlaceActorAtMe(threatBase)
        StorageUtil.SetFormValue(worker, "WOSK_EncounterThreat", threat)
        _WatchThreat(threat)
    endIf
EndFunction

; Fase 21 (D216): the DLL (WOSK_Native) tells this alias when the stored
; encounter bandit dies; the mod event registration lives in the save, the
; DLL's watch list does not (RestoreTravelTarget watches again on load).
Function _WatchThreat(Actor akThreat)
    RegisterForModEvent("WOSK_EncounterThreatKilled", "OnEncounterThreatKilled")
    WOSK_Native.WatchEncounterThreat(akThreat)
EndFunction

; Call BEFORE the stored threat is unset: it is what tells the DLL which
; bandit to stop watching.
Function _UnwatchThreat(Actor akWorker)
    UnregisterForModEvent("WOSK_EncounterThreatKilled")
    Actor threat = StorageUtil.GetFormValue(akWorker, "WOSK_EncounterThreat", None) as Actor
    if threat
        WOSK_Native.UnwatchEncounterThreat(threat)
    endIf
EndFunction

; V014 (D102): the road-encounter bandit dying while the worker
; is alive saves the contract - whoever killed it, the rolled outcome is
; annulled into SUCCESS. The DLL only sends this for the bandit it was told to
; watch; the check against the stored bandit stays as a guard. asKillerId is
; the killer's FormID in decimal ("0": no killer).
Event OnEncounterThreatKilled(string asEventName, string asKillerId, float afNum, Form akSender)
    Actor worker = GetActorRef()
    if !worker
        return
    endIf
    Actor threat = StorageUtil.GetFormValue(worker, "WOSK_EncounterThreat", None) as Actor
    if !threat || akSender != threat
        return
    endIf
    _UnwatchThreat(worker)
    StorageUtil.UnsetFormValue(worker, "WOSK_EncounterThreat")
    if worker.IsDead()
        return
    endIf
    StorageUtil.SetStringValue(worker, "WOSK_IncidentOutcome", OUTCOME_SUCCESS)
    ; Fase 35 etapa 4 (B8): a bodyguard who kills the bandit counts like anyone who does.
    Actor guardKiller = WOSK_Guards.GuardOf(worker)
    Bool byGuard = guardKiller && asKillerId == guardKiller.GetFormID() as string
    Debug.Trace("WOSK_WorkerAlias: encounter bandit " + akSender + " killed (killer id " + asKillerId + ", by the bodyguard=" + byGuard as Int + ") with " + worker + " alive, outcome overridden to SUCCESS")
EndEvent

; V014 (D102): the worker dying is DEATH whoever the killer is - the old rule
; turned "the player killed the worker" into SUCCESS - and it is applied at
; once, with or without a contract running, so the slot is freed.
; D105 etapa 2 (test 2026-09-15): the player is told right away - until then a
; worker killed in the field only reached the log.
Event OnDeath(Actor akKiller)
    Actor worker = GetActorRef()
    if !worker
        return
    endIf
    Debug.Trace("WOSK_WorkerAlias: " + worker + " died (killer=" + akKiller + "), outcome DEATH, slot freed")
    _TracePosition(worker, "died")
    Debug.Notification("Honest Work: your worker " + worker.GetDisplayName() + " has died.")
    ; The ledger line goes in HERE, before the teardown below, and the order is
    ; the whole reason this is not two lines lower: _ReleaseContractVeins()
    ; unsets the contract keys, Clear() releases the alias, and after either one
    ; the where and the owning quest are gone. The notification above tells the
    ; player it happened; this is what he can still read tomorrow.
    WOSK_LedgerScript.RecordDeath(GetOwningQuest(), worker.GetDisplayName(), _PlaceWords(worker), \
                                  Utility.GetCurrentGameTime(), _KillerName(akKiller))
    ; Fase 17 (D168): the statement and the worker's own history. A death
    ; settled by _ResolveContractCompletion never reaches here alive, so this
    ; does not record the same death twice.
    WOSK_LedgerScript.RecordOutcome(worker, OUTCOME_DEATH, StorageUtil.GetStringValue(worker, "WOSK_TaskId", ""), 0, 0)
    UnregisterForUpdateGameTime()
    _UnwatchThreat(worker)
    ; Fase 35 etapa 4 (D313): the worker is dead, the guard does not follow a corpse.
    WOSK_Guards.Detach(worker, "worker died")
    ActorUtil.ClearPackageOverride(worker)
    ; Fase 27 (D232): the trade's outfit goes back to the original one.
    ; Fase 30 (D244): a dead hunter keeps what the player gave him (on the corpse).
    WOSK_Outfits.Restore(worker, false)
    StorageUtil.UnsetFormValue(worker, "WOSK_EncounterThreat")
    _ReleaseContractVeins(worker, "death")
    _ClearContractClock(worker)
    StorageUtil.SetStringValue(worker, "WOSK_IncidentOutcome", OUTCOME_DEATH)
    StorageUtil.SetStringValue(worker, "WOSK_Lifecycle", LIFECYCLE_DEAD)
    ; D175 (V046, ENC06): the panel push inside _AdvanceTo takes about 3 s of real
    ; time (the source list is rebuilt), and Clear() came after it, so for those
    ; seconds a dead worker still held the slot: the harness read slot 0 full
    ; 5 s after the kill, and a hire in that window would have been refused.
    ; The slot is freed first now; the one push below shows the empty row.
    _AdvanceTo(worker, CONTRACT_IDLE, false)
    WOSK_WorkerState.Clear(worker)
    ; Fase 34 etapa 4 (P10): a follower who really dies leaves like any worker (ledger,
    ; alias cleared, body stays); his marks go so nothing reads him as a worker again.
    WOSK_Followers.ForgetFollower(worker)
    Clear()
    Debug.Trace("WOSK_WorkerAlias: death - alias cleared, now holds " + GetActorRef())
    WOSK_PanelBridgeScript.PushPanelState()
EndEvent

; V023 (probe, measures only): a worker caught near a fight crouched and walked
; the rest of the route sneaking. The packages have no sneak flag (read in
; Skyrim.esm), so this logs what the actor itself reports when combat starts
; and ends, and again 10 and 60 seconds after it ends, to show whether the
; sneak or the alert state sticks. aeCombatState: 0 none, 1 combat, 2 searching.
Event OnCombatStateChanged(Actor akTarget, int aeCombatState)
    Actor worker = GetActorRef()
    if !worker
        return
    endIf
    _TraceCombat(worker, "combat state " + aeCombatState + " (target=" + akTarget + ")")
    if aeCombatState != 0
        return
    endIf
    Utility.Wait(10.0)
    if GetActorRef() == worker && !worker.IsDead()
        _TraceCombat(worker, "10s after leaving combat")
    endIf
    Utility.Wait(50.0)
    if GetActorRef() == worker && !worker.IsDead()
        _TraceCombat(worker, "60s after leaving combat")
    endIf
EndEvent

; ---------------------------------------------------------------------------
; Helpers - professions.json lookups, tier math, package selection, resource
; item delivery.
; ---------------------------------------------------------------------------

; (D078): the id a worker was hired
; under. Not settable from here on purpose - hiring flow assignment is out
; of MVP scope ("outras profissoes ... fora do escopo
; do MVP"); the default keeps every MVP worker exactly "miner", unchanged
; behavior. WOSK_ControllerScript.GetWorkerProfession() reads the same key.
string Function _WorkerProfession(Actor akWorker)
    return StorageUtil.GetStringValue(akWorker, "WOSK_Profession", "miner")
EndFunction

; -1 when the profession or the task id does not exist. Both are matched
; ignoring case, in C++ (B003, D099).
Int Function _FindTaskIndex(string asProfession, string asTaskId)
    return WOSK_Registry.FindTaskIndex(asProfession, asTaskId)
EndFunction

Int Property TIER_APPRENTICE_RANK = 0 Auto Hidden
Int Property TIER_WORKER_RANK = 1 Auto Hidden
Int Property TIER_VETERAN_RANK = 2 Auto Hidden
Int Property TIER_MASTER_RANK = 3 Auto Hidden

Int Function _TierRank(string asTierId)
    if asTierId == "worker"
        return TIER_WORKER_RANK
    elseIf asTierId == "veteran"
        return TIER_VETERAN_RANK
    elseIf asTierId == "master"
        return TIER_MASTER_RANK
    endIf
    return TIER_APPRENTICE_RANK
EndFunction

Bool Function _MeetsMinTier(string asWorkerTier, string asTaskMinTier)
    return _TierRank(asWorkerTier) >= _TierRank(asTaskMinTier)
EndFunction

; chance_final formula, verbatim from the reference model's
; compute_incident_chance().
Float Function _ComputeIncidentChance(Float afBaseChance, Float afTierModifier, Int aiPreviousMinorInjuries, Float afArmorValueTotal)
    Float modificadorFerimentos = 0.01 * (aiPreviousMinorInjuries as Float)
    Float armorReduction = afArmorValueTotal / 2000.0
    if armorReduction > 0.15
        armorReduction = 0.15
    endIf
    Float chance = afBaseChance + afTierModifier + modificadorFerimentos - armorReduction
    if chance < 0.01
        chance = 0.01
    elseIf chance > 0.60
        chance = 0.60
    endIf
    return chance
EndFunction

; (D078): outcome table lookup,
; replacing the fixed 0.55/0.85 thresholds with data read from
; contract_types/*.json (merged). "upTo" rows are cumulative upper bounds in
; ascending order (mirrors the old strict "<" chain exactly - the MVP's only
; contract type, "collection", ships the same 0.55/0.85/1.01 breakpoints, so
; behavior is unchanged, only the mechanism is now data-driven).
string Function _ResolveOutcome(string asContractType, Float afRoll2)
    Int count = WOSK_Registry.CountOutcomeRows(asContractType)
    Int i = 0
    while i < count
        Float upTo = WOSK_Registry.GetOutcomeRowFloat(asContractType, i, "upTo", 1.01)
        if afRoll2 < upTo
            return WOSK_Registry.GetOutcomeRowString(asContractType, i, "outcome", OUTCOME_DEATH)
        endIf
        i += 1
    endwhile
    ; No contract_types/*.json shipped or the type is unknown - fall back to
    ; the MVP's own fixed table rather than silently returning SUCCESS,
    ; which would hide a real incident (never fail silently into
    ; "nothing happened").
    if afRoll2 < 0.55
        return OUTCOME_MINOR
    elseIf afRoll2 < 0.85
        return OUTCOME_MAJOR
    endIf
    return OUTCOME_DEATH
EndFunction

; The hours the contract was SOLD for - never what is left of it. The old name
; (_RemainingTaskHours) said the opposite of what the body does, and the caller
; that divided it by 3 every firing is exactly how the legs stopped adding up
; (2026-09-21). The stamp written at issue time wins; the registry lookup is the
; fallback for a contract issued before the stamp existed.
Float Function _ContractTaskHours(Actor akWorker)
    Float stored = StorageUtil.GetFloatValue(akWorker, "WOSK_ContractTaskHours", -1.0)
    if stored > 0.0
        return stored
    endIf
    string profession = _WorkerProfession(akWorker)
    string taskId = StorageUtil.GetStringValue(akWorker, "WOSK_TaskId", "")
    Int taskIndex = _FindTaskIndex(profession, taskId)
    if taskIndex < 0
        return 24.0
    endIf
    return WOSK_Registry.GetTaskFloat(profession, taskIndex, "hours", 24.0)
EndFunction

; Tier advances by contracts completed alive, never regresses.
Function _MaybeAdvanceTier(Actor akWorker)
    string profession = _WorkerProfession(akWorker)
    string current = StorageUtil.GetStringValue(akWorker, "WOSK_Tier", "apprentice")
    Int completed = StorageUtil.GetIntValue(akWorker, "WOSK_ContractsCompleted", 0)
    string best = current
    string[] tiers = new string[4]
    tiers[0] = "apprentice"
    tiers[1] = "worker"
    tiers[2] = "veteran"
    tiers[3] = "master"
    Int i = 0
    while i < 4
        Int minContracts = WOSK_Registry.GetTierInt(profession, tiers[i], "minContracts", 0)
        if completed >= minContracts && _TierRank(tiers[i]) >= _TierRank(best)
            best = tiers[i]
        endIf
        i += 1
    endwhile
    if best != current
        StorageUtil.SetStringValue(akWorker, "WOSK_Tier", best)
        Debug.Trace("WOSK_WorkerAlias: " + akWorker + " tier " + current + " -> " + best)
    endIf
EndFunction

; D105 etapa 3: gives back to the source every vein a contract reserved and did
; not empty. Called when the contract ends without a batch (incident, death,
; dismissal); a no-op once the reservation was settled.
Function _ReleaseContractVeins(Actor akWorker, string asWhy)
    Int reserved = StorageUtil.GetIntValue(akWorker, "WOSK_ContractVeins", -1)
    if reserved < 0
        return
    endIf
    string sourceId = StorageUtil.GetStringValue(akWorker, "WOSK_ContractSource", "")
    string resourceType = StorageUtil.GetStringValue(akWorker, "WOSK_ContractResourceType", "")
    StorageUtil.UnsetIntValue(akWorker, "WOSK_ContractVeins")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_ContractGear")
    if sourceId == "" || resourceType == ""
        return
    endIf
    Debug.Trace("WOSK_WorkerAlias: " + akWorker + " releases " + reserved + " vein(s) of " + resourceType + " at " + sourceId + " (" + asWhy + ")")
    WOSK_DepletionScript.Settle(SourceHold(), sourceId, resourceType, reserved, 0)
EndFunction

; (D078, D149): moves akWorker to the
; hold's configured home - the inn of the hold. Rule, not coincidence:
; outside an active contract (IDLE/AWAITING_PICKUP after pickup or deposit,
; or after Fire/Clear), the worker is at the inn. Resolution order:
; WOSK_WorkerHome (Fase 24, the player's house he lives in) -> HoldHome_0
; (SetWorkerHome) -> WOSK_HomeMarker (candidate spot saved at
; hire, each marker is in WhiterunBanneredMare 0x0001605E, D074 anchor
; ACHR 0x0001A671 etc + offset 80) -> marker 0x01000810 (fallback).
; So even without an explicit SetWorkerHome call the worker returns to
; the inn via HomeMarker/_HomeTarget.
Function _ReturnHomeIfConfigured(Actor akWorker)
    _ReturnHomeCore(akWorker)
    ; Fase 34 etapa 5 (D308, V086): where the follower stands after EVERY send home.
    if WOSK_Followers.IsFollower(akWorker)
        LogHomeState("after send home")
    endIf
EndFunction

; Fase 34 etapa 5 (D308): hiring a follower sends him home at once - the same path as every
; other send (Mare + sandbox, or his own package). Skipped for a cook (MoveIn did it).
Function SendHomeOnHire()
    Actor worker = GetActorRef()
    if !worker || worker.IsDead()
        return
    endIf
    Debug.Trace("WOSK_WorkerAlias: " + worker + " hired - sending him home now " + _WhereString(worker))
    _ReturnHomeIfConfigured(worker)
EndFunction

; Fase 34 etapa 5 (D308, V086): one line with cell, position, distance to the home marker, the
; running package, Is3DLoaded and IsDisabled. The maintainer did not find the Belrand in the Mare
; though the log put him there; this is the line that says where he really is.
Function LogHomeState(string asWhy)
    Actor w = GetActorRef()
    if !w
        return
    endIf
    ObjectReference home = _HomeTarget(w)
    string dist = "n/a"
    if home && _SameSpace(w, home)
        dist = "" + (w.GetDistance(home) as Int)
    endIf
    Debug.Trace("WOSK_WorkerAlias: HOME-STATE " + asWhy + " - worker=" + w + " cell=" + w.GetParentCell() + " pos=(" + (w.GetPositionX() as Int) + "," +                 (w.GetPositionY() as Int) + "," + (w.GetPositionZ() as Int) + ") home=" + home + " distHome=" + dist + " package=" + w.GetCurrentPackage() +                 " loaded=" + w.Is3DLoaded() + " disabled=" + w.IsDisabled() + " nativeHome=" + _NativeHome(w) as Int)
EndFunction

Function _ReturnHomeCore(Actor akWorker)
    if _NativeHome(akWorker)
        ; Fase 34 etapa 2 (D299): nothing to move to; his own package takes him home.
        akWorker.EvaluatePackage()
        return
    endIf
    ObjectReference home = _HomeTarget(akWorker)
    if home && WOSK_Followers.IsFollower(akWorker) && _WorkerProfession(akWorker) != "cook"
        ; Follower (not a cook: he lives in the house like any cook) at the Mare fallback: an X offset so two do not share one point.
        Float offX = StorageUtil.GetFloatValue(akWorker, WOSK_Followers.KeyHomeOffset(), 0.0)
        akWorker.MoveTo(home, offX, 0.0, 0.0)
        Debug.Trace("WOSK_WorkerAlias: follower " + akWorker + " sent home to " + home + " offsetX=" + offX)
        _AfterMove(akWorker, home, "follower sent home")
        ; Fase 34 etapa 4 (D306, V083 F34E3.4): the same sandbox at the Mare marker as in the
        ; player's house. Without it his own routine (Solitude) walked the Belrand out of
        ; the inn five times in a row. Taken off by LeaveHome at the next contract and by
        ; ClearPackageOverride when he is released. Removed first so it is never stacked twice.
        ActorUtil.RemovePackageOverride(akWorker, WOSK_PlayerHouse.HomeSandbox())
        ActorUtil.AddPackageOverride(akWorker, WOSK_PlayerHouse.HomeSandbox(), 30, 0)
        akWorker.EvaluatePackage()
        Debug.Trace("WOSK_WorkerAlias: follower " + akWorker + " holds the home sandbox at " + home)
    elseIf home && _WorkerProfession(akWorker) == "cook" && _SameSpace(akWorker, home)
        ; D234: the cook is already in his house, at the pot; no jump back to the marker.
        Debug.Trace("WOSK_WorkerAlias: " + akWorker + " is already in his house - not moved")
        WOSK_PlayerHouse.StayHome(akWorker)
    elseIf home
        akWorker.MoveTo(home)
        Debug.Trace("WOSK_WorkerAlias: " + akWorker + " sent home to " + home + " (inn rule D149)")
        ; D223: a worker who lives in the player's house stays inside it.
        WOSK_PlayerHouse.StayHome(akWorker)
        ; Fase 33 etapa 2 (D263, V065): the line after the move, and a recheck when it did not land.
        _AfterMove(akWorker, home, "sent home")
    endIf
EndFunction

; Fase 33 etapa 2 (D263, V065): the line after EVERY MoveTo that sends a worker home - the
; cell he is in now, the cell of the marker, whether his 3D is up and the distance. The
; round-9 hunter was "sent home" from the open road after a load and was never seen in the
; Drunken Huntsman; nothing recorded where the move left her. Returns true when he is in
; the marker's cell. A marker whose cell does not read counts as landed (it cannot be
; checked; the line says so) so an unreadable cell cannot make a loop.
Bool Function _AfterMove(Actor akWorker, ObjectReference akHome, string asWhy)
    Cell homeCell = akHome.GetParentCell()
    Cell nowCell = akWorker.GetParentCell()
    Bool landed = true
    string verdict = "landed"
    if !homeCell
        verdict = "unchecked (marker cell does not read)"
    elseIf nowCell != homeCell
        landed = false
        verdict = "NOT LANDED"
    endIf
    string dist = "n/a (other space)"
    if _SameSpace(akWorker, akHome)
        dist = "" + (akWorker.GetDistance(akHome) as Int)
    endIf
    Debug.Trace("WOSK_WorkerAlias: AFTER-MOVE " + asWhy + " - worker=" + akWorker + " " + verdict + " cell=" + nowCell + " homeCell=" + homeCell + \
                " loaded=" + akWorker.Is3DLoaded() + " dist=" + dist + " contract=" + StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE))
    if !landed
        StorageUtil.SetIntValue(akWorker, "WOSK_HomeRecheck", 1)
        RegisterForSingleUpdate(3.0)
    endIf
    return landed
EndFunction

; Fase 33 etapa 2 (D263, V065): "who comes back, arrives". A worker with no running contract
; (IDLE, or AWAITING_PICKUP) is in the cell of his home marker; if he is not, he is sent
; home again. Called at every game load (RestoreTravelTarget), at every cell load of the
; player (the home cell loaded is the one move that cannot fail), when a panel opens, and
; 3 s after a move that did not land (asWhy "recheck", at most 4 in a row). Returns true when
; he is, or ends up, in the cell. The harness turns it off with the player key WOSK_NoHomeFix.
Bool Function EnsureAtHome(string asWhy)
    Actor worker = GetActorRef()
    if !worker || worker.IsDead()
        return false
    endIf
    ; Fase 34 etapa 4 (D306, V078 achado): the dialogue "team up again" of the framework cannot
    ; be closed (its conditions are in a .pex of the NFF, not measured); recruiting him by it
    ; releases him from the mod instead. Seen here, at every load, cell load and panel.
    if WOSK_Followers.IsFollower(worker) && worker.IsPlayerTeammate()
        Debug.Trace("WOSK_WorkerAlias: " + worker + " was recruited by his framework (" + asWhy + ") - released from the mod")
        Debug.Notification("Honest Work: " + worker.GetDisplayName() + " rejoined you and no longer works here.")
        Fire()
        return false
    endIf
    string contract = StorageUtil.GetStringValue(worker, "WOSK_Contract", CONTRACT_IDLE)
    if contract != CONTRACT_IDLE && contract != CONTRACT_AWAITING_PICKUP
        return false
    endIf
    if StorageUtil.GetIntValue(Game.GetPlayer(), "WOSK_NoHomeFix", 0) == 1
        return false
    endIf
    ObjectReference home = _HomeTarget(worker)
    if !home
        return false
    endIf
    Cell homeCell = home.GetParentCell()
    if !homeCell
        return false
    endIf
    if worker.GetParentCell() == homeCell
        StorageUtil.UnsetIntValue(worker, "WOSK_HomeFixN")
        return true
    endIf
    Int n = StorageUtil.GetIntValue(worker, "WOSK_HomeFixN", 0)
    if asWhy == "recheck"
        if n >= 4
            Debug.Trace("WOSK_WorkerAlias: " + worker + " still not home after " + n + " rechecks - waits for the next load or cell load of the player " + _WhereString(worker))
            return false
        endIf
        StorageUtil.SetIntValue(worker, "WOSK_HomeFixN", n + 1)
    else
        StorageUtil.UnsetIntValue(worker, "WOSK_HomeFixN")
    endIf
    Debug.Trace("WOSK_WorkerAlias: " + worker + " is not in his home cell (" + asWhy + ", contract=" + contract + ") - sending him home " + _WhereString(worker))
    _ReturnHomeIfConfigured(worker)
    return worker.GetParentCell() == homeCell
EndFunction

; Returns the hold's configured delivery target (D078) if SetDeliveryTarget() was ever called for it, or
; akDefault otherwise (Game.GetPlayer() from PickUp(), the worker itself
; from the AWAITING_PICKUP timeout path - both unchanged pre-D078 defaults).
; aiHoldID is hardcoded 0 (Whiterun, the MVP's only hold); the parameter exists ahead of a second hold.
ObjectReference Function _DeliveryTargetOr(Actor akWorker, ObjectReference akDefault)
    if StorageUtil.GetStringValue(akWorker, "WOSK_TaskId", "") == "labor_sawlog"
        return Game.GetPlayer()
    endIf
    Form target = StorageUtil.GetFormValue(Game.GetPlayer(), "WOSK_HoldDeliveryTarget_" + WOSK_ControllerScript.HoldIndex(WOSK_ControllerScript.WorkerHold(akWorker)), None)
    if target
        return target as ObjectReference
    endIf
    return akDefault
EndFunction

; Resolves a task's "outputs" array (replaces the
; old hardcoded resourceType if/elseIf switch of literal vanilla FormIDs) and
; adds aiQty units, each one drawn by the output weights (Fase 33 etapa 6, D276; it was
; a fixed floor() split with the rest to the last output until then). A single output
; keeps the whole quantity (weight 100 in HonestWork/professions/00_core.json).
Function _DeliverTaskOutputs(ObjectReference akTarget, string asProfession, Int aiTaskIndex, Int aiQty)
    Int count = WOSK_Registry.CountTaskOutputs(asProfession, aiTaskIndex)
    if count <= 0
        return
    endIf

    Float totalWeight = 0.0
    Int i = 0
    while i < count
        totalWeight += WOSK_Registry.GetTaskOutputFloat(asProfession, aiTaskIndex, i, "weight", 0.0)
        i += 1
    endwhile
    if totalWeight <= 0.0
        return
    endIf

    ; Fase 33 etapa 6 (D276, V069 A2): each unit of the batch is drawn on its own by the
    ; weights, so every configured item comes out over a few batches (the fixed split
    ; gave a lot of 3 the same 1 + 0 + 2 every time). The quantity does not change.
    Int[] counts = new Int[16]
    Int used = count
    if used > 16
        used = 16
    endIf
    if asProfession == "laborer" && WOSK_Registry.GetTaskString(asProfession, aiTaskIndex, "id", "") == "labor_building_materials"
        counts = BuildingMaterialCounts(aiQty)
    endIf
    Int u = 0
    while u < aiQty && !(asProfession == "laborer" && WOSK_Registry.GetTaskString(asProfession, aiTaskIndex, "id", "") == "labor_building_materials")
        Int pick = PickOutputIndex(asProfession, aiTaskIndex, used, Utility.RandomFloat(0.0, 1.0))
        if pick >= 0
            counts[pick] = counts[pick] + 1
        endIf
        u += 1
    endwhile
    string drawn = ""
    i = 0
    while i < used
        Int thisQty = counts[i]
        if thisQty > 0
            string formRef = WOSK_Registry.GetTaskOutputString(asProfession, aiTaskIndex, i, "form", "")
            Form item = _ResolveFormRef(formRef)
            if item
                akTarget.AddItem(item, thisQty)
                drawn += " " + i + "x" + thisQty
            else
                Debug.Trace("WOSK_WorkerAlias: _DeliverTaskOutputs could not resolve form '" + formRef + "'")
            endIf
        endIf
        i += 1
    endwhile
    Debug.Trace("WOSK_WorkerAlias: batch drawn per unit - task=" + asProfession + "/" + aiTaskIndex + " qty=" + aiQty + " outputs(index x units)=" + drawn)
EndFunction

; Fase 33 etapa 6 (D276): the output one unit is, by weight. afRoll in [0, 1) times the
; total weight of the first aiCount outputs lands on one of them; weight 0 is never
; picked. -1 when no output has weight. Mirrors the development reference model pick_output_index.
Int Function PickOutputIndex(string asProfession, Int aiTaskIndex, Int aiCount, Float afRoll) global
    Float total = 0.0
    Int i = 0
    while i < aiCount
        total += WOSK_Registry.GetTaskOutputFloat(asProfession, aiTaskIndex, i, "weight", 0.0)
        i += 1
    endwhile
    if total <= 0.0
        return -1
    endIf
    Float point = afRoll * total
    Float run = 0.0
    Int last = -1
    i = 0
    while i < aiCount
        Float weight = WOSK_Registry.GetTaskOutputFloat(asProfession, aiTaskIndex, i, "weight", 0.0)
        if weight > 0.0
            last = i
            run += weight
            if point < run
                return i
            endIf
        endIf
        i += 1
    endwhile
    return last
EndFunction

; V006 (D103): the price per unit follows the game, not the JSON - the mean
; of each output's GetGoldValue(), weighted by the output weight, so a mod
; that changes ore value (WACCF) changes the contract price too. An output
; whose form does not resolve is left out; 0.0 when none resolves.
;
; Fase 33 etapa 9 (E1, V072, rule "ladder by the contract"): in EVERY profession the
; reference is not the game's value alone, which put the dearer tier's contract below the
; cheaper one's (fish, labour, hunt, herbs) and the master's dishes below the veteran's:
;   reference = max(game value, ingredients x ingredientMargin,
;                   (dearest average contract of the tier below x tierStep / batch
;                    - ingredients) / priceMultiplier)
; the average contract being batch x (reference x priceMultiplier + ingredients). It never
; goes below the game value. Same sum in C++ (ProfessionsRegistry.cpp TaskUnitPrice,
; Core/DishPrice.h) and in the development reference model price_reference; the vectors in
; plugin-skse/tests/fixtures/dish_price_vectors.txt hold all three to the same numbers. The
; item's value in the game does not change; the value delivered in the ledger
; (quantity x reference) follows the reference.
;
; Fase 33 etapa 11 (G1, D295, gold is always whole): there is no decimal
; in the game's money. The reference of one unit and the ingredients of one unit are WHOLE
; gold, rounded UP (WholeGold) where they are worked out, and the tier above is at least one
; gold over the dearest whole reference of the tier below (the +1, with the step):
;   reference = max(WholeGold(max(game value, ingredients x ingredientMargin,
;                                 (dearest contract below x tierStep / batch - ingredients)
;                                  / priceMultiplier)),
;                   dearest reference below + 1)
; the contract below being batch x (reference x priceMultiplier + ingredients) of whole
; figures. The value delivered (quantity x reference) is therefore whole by construction.
Float Function _TaskUnitPrice(string asProfession, Int aiTaskIndex)
    return TaskUnitPrice(asProfession, aiTaskIndex)
EndFunction

; Fase 33 etapa 11 (G1): a price rounded UP to whole gold, at least 1 for a positive one; 0
; (no price) and a negative (the -1 of an ingredient that does not resolve) pass through. The
; 0.001 keeps a figure that is whole in exact arithmetic (2.0000002 in float32) on the same
; side as the C++ (Core/DishPrice.h WholeGold), Python (core_model.whole_gold) and the
; panel (model.wholeGold); no real price sits within it of a whole number without being one.
Float Function WholeGold(Float afGold) global
    if afGold <= 0.0
        return afGold
    endIf
    Float whole = Math.Ceiling(afGold - 0.001)
    if whole < 1.0
        whole = 1.0
    endIf
    return whole
EndFunction

; Fase 33 etapa 10 (F1): what a contract of afUnits units costs the player, in gold:
;   ceil(units x (reference x multiplier + ingredients)).
; The one place the charge is worked out; the panel's estimate is this sum at the smallest and
; the largest lot. An ingredient cost below 0 (not resolved) counts as 0 here (the contract is
; refused before it gets this far).
Int Function ContractCost(Float afUnits, Float afReference, Float afMultiplier, Float afIngredients) global
    Float ingredients = afIngredients
    if ingredients < 0.0
        ingredients = 0.0
    endIf
    Float cost = afUnits * (afReference * afMultiplier + ingredients)
    return Math.Ceiling(cost) as Int
EndFunction

; The old V006 sum, alone: mean of GetGoldValue() of the outputs, by weight.
Float Function TaskGameValue(string asProfession, Int aiTaskIndex) global
    Int count = WOSK_Registry.CountTaskOutputs(asProfession, aiTaskIndex)
    Float totalWeight = 0.0
    Float weightedValue = 0.0
    Int i = 0
    while i < count
        string formRef = WOSK_Registry.GetTaskOutputString(asProfession, aiTaskIndex, i, "form", "")
        Float weight = WOSK_Registry.GetTaskOutputFloat(asProfession, aiTaskIndex, i, "weight", 0.0)
        Form item = WOSK_DepletionScript.ResolveFormRef(formRef)
        if item && weight > 0.0
            totalWeight += weight
            weightedValue += weight * item.GetGoldValue()
        else
            Debug.Trace("WOSK_WorkerAlias: TaskGameValue left out output '" + formRef + "' (weight=" + weight + ")")
        endIf
        i += 1
    endwhile
    if totalWeight <= 0.0
        return 0.0
    endIf
    return weightedValue / totalWeight
EndFunction

; The pure rule. margin and step 0 (or below 0) switch their term off, the +1 with the step;
; a game value of 0 stays 0, and an ingredient cost below 0 (not resolved) leaves the whole
; game value, as the contract is refused then. afIngredients is already whole gold
; (TaskIngredientCost); afBelowReference is the dearest whole reference of the tier below.
Float Function PriceReference(Float afGameValue, Float afIngredients, Float afMargin, Float afBelowContract, Float afBelowReference, Float afStep, Float afBatch, Float afMult) global
    if afGameValue <= 0.0
        return afGameValue
    endIf
    if afIngredients < 0.0
        return WholeGold(afGameValue)
    endIf
    Float reference = afGameValue
    if afMargin > 0.0 && afIngredients > 0.0 && afIngredients * afMargin > reference
        reference = afIngredients * afMargin
    endIf
    if afStep > 0.0 && afBelowContract > 0.0 && afBatch > 0.0 && afMult > 0.0
        Float needed = (afBelowContract * afStep / afBatch - afIngredients) / afMult
        if needed > reference
            reference = needed
        endIf
    endIf
    reference = WholeGold(reference)
    if afStep > 0.0 && afBelowReference > 0.0 && afBelowReference + 1.0 > reference
        reference = afBelowReference + 1.0
    endIf
    return reference
EndFunction

; The rank of the task's tier (the tier's minContracts); -1 when the tier is unknown.
Float Function TaskRank(string asProfession, Int aiTaskIndex) global
    return WOSK_Registry.GetTierFloat(asProfession, WOSK_Registry.GetTaskString(asProfession, aiTaskIndex, "minTier", ""), "minContracts", -1.0)
EndFunction

; N expected: the middle of batchMin / batchMax.
Float Function TaskBatch(string asProfession, Int aiTaskIndex) global
    return (WOSK_Registry.GetTaskFloat(asProfession, aiTaskIndex, "batchMin", 0.0) + WOSK_Registry.GetTaskFloat(asProfession, aiTaskIndex, "batchMax", 0.0)) / 2.0
EndFunction

; The contract at the middle of the batch: batch x (reference x multiplier + ingredients).
; An ingredient that does not resolve counts as 0; a task without a value is 0.
Float Function TaskAverageContract(string asProfession, Int aiTaskIndex) global
    Float reference = TaskUnitPrice(asProfession, aiTaskIndex)
    if reference <= 0.0
        return 0.0
    endIf
    Float ingredients = TaskIngredientCost(asProfession, aiTaskIndex)
    if ingredients < 0.0
        ingredients = 0.0
    endIf
    return TaskBatch(asProfession, aiTaskIndex) * (reference * WOSK_Registry.GetTaskFloat(asProfession, aiTaskIndex, "priceMultiplier", 1.0) + ingredients)
EndFunction

; What to climb over: the dearest average contract (index 0) and the dearest whole reference
; (index 1) among the profession's tasks at the nearest lower rank (minContracts) it has tasks
; at. Both 0 when there is no tier below, or the tier of this task is unknown. One pass, so the
; walk down the tiers is not done twice.
Float[] Function LadderBelow(string asProfession, Int aiTaskIndex) global
    Float[] below = new Float[2]
    below[0] = 0.0
    below[1] = 0.0
    Float mine = TaskRank(asProfession, aiTaskIndex)
    if mine < 0.0
        return below
    endIf
    Float belowRank = -1.0
    Int t = 0
    while t < 64 && WOSK_Registry.GetTaskString(asProfession, t, "id", "") != ""
        if t != aiTaskIndex
            Float rank = TaskRank(asProfession, t)
            if rank >= 0.0 && rank < mine && rank > belowRank
                belowRank = rank
            endIf
        endIf
        t += 1
    endwhile
    if belowRank < 0.0
        return below
    endIf
    t = 0
    while t < 64 && WOSK_Registry.GetTaskString(asProfession, t, "id", "") != ""
        if t != aiTaskIndex && TaskRank(asProfession, t) == belowRank
            Float reference = TaskUnitPrice(asProfession, t)
            if reference > 0.0
                Float ingredients = TaskIngredientCost(asProfession, t)
                if ingredients < 0.0
                    ingredients = 0.0
                endIf
                Float contract = TaskBatch(asProfession, t) * (reference * WOSK_Registry.GetTaskFloat(asProfession, t, "priceMultiplier", 1.0) + ingredients)
                if contract > below[0]
                    below[0] = contract
                endIf
                if reference > below[1]
                    below[1] = reference
                endIf
            endIf
        endIf
        t += 1
    endwhile
    return below
EndFunction

; The contract to climb over (LadderBelow, index 0).
Float Function ContractBelow(string asProfession, Int aiTaskIndex) global
    Float[] below = LadderBelow(asProfession, aiTaskIndex)
    return below[0]
EndFunction

; The reference price per unit of a task (see the header above). Global so the
; harness and the contract read the same number.
; Hearthfire uses GetValueInt for both the purchase cost and the delivered count.
Float Function SawlogPurchaseReference(Float afCost, Float afAmount) global
    if !(afCost >= 1.0 && afCost < 2147483000.0 && afAmount >= 1.0 && afAmount < 2147483000.0)
        return 0.0
    endIf
    Int cost = Math.Floor(afCost)
    Int amount = Math.Floor(afAmount)
    return (cost as Float) / (amount as Float)
EndFunction

Float Function TaskPriceBase(string asProfession, Int aiTaskIndex) global
    if asProfession != "laborer" || WOSK_Registry.GetTaskString(asProfession, aiTaskIndex, "id", "") != "labor_sawlog"
        return TaskGameValue(asProfession, aiTaskIndex)
    endIf
    if WOSK_Registry.CountTaskOutputs(asProfession, aiTaskIndex) != 1
        return 0.0
    endIf
    ; TODO-VERIFY: actual HearthFires.esm records, read offline; effective values read now.
    Form logs = Game.GetFormFromFile(0x00300E, "HearthFires.esm")
    Form output = WOSK_DepletionScript.ResolveFormRef(WOSK_Registry.GetTaskOutputString(asProfession, aiTaskIndex, 0, "form", ""))
    GlobalVariable cost = Game.GetFormFromFile(0x009569, "HearthFires.esm") as GlobalVariable
    GlobalVariable amount = Game.GetFormFromFile(0x00956A, "HearthFires.esm") as GlobalVariable
    if !logs || output != logs || !cost || !amount || WOSK_Registry.GetTaskOutputFloat(asProfession, aiTaskIndex, 0, "weight", 0.0) <= 0.0
        return 0.0
    endIf
    return SawlogPurchaseReference(cost.GetValue(), amount.GetValue())
EndFunction

Float Function TaskUnitPrice(string asProfession, Int aiTaskIndex) global
    Float gameValue = TaskPriceBase(asProfession, aiTaskIndex)
    if gameValue <= 0.0
        return 0.0
    endIf
    Float ingredients = TaskIngredientCost(asProfession, aiTaskIndex)
    if ingredients < 0.0
        return WholeGold(gameValue)
    endIf
    Float step = WOSK_Registry.GetTaskFloat(asProfession, aiTaskIndex, "tierStep", 0.0)
    Float below = 0.0
    Float belowReference = 0.0
    if step > 0.0
        Float[] ladder = LadderBelow(asProfession, aiTaskIndex)
        below = ladder[0]
        belowReference = ladder[1]
    endIf
    Float margin = WOSK_Registry.GetTaskFloat(asProfession, aiTaskIndex, "ingredientMargin", 0.0)
    Float reference = PriceReference(gameValue, ingredients, margin, below, belowReference, step, TaskBatch(asProfession, aiTaskIndex), WOSK_Registry.GetTaskFloat(asProfession, aiTaskIndex, "priceMultiplier", 1.0))
    if reference != gameValue
        Debug.Trace("WOSK_WorkerAlias: TaskUnitPrice " + asProfession + "#" + aiTaskIndex + " game " + gameValue + " ingredients " + ingredients + " contract below " + below + " reference below " + belowReference + " -> reference " + reference)
    endIf
    return reference
EndFunction

; Fase 15 (D159): what the ingredients of one unit of output cost the cook,
; sum of count x GetGoldValue() in game, rounded UP to whole gold (Fase 33 etapa 11, G1).
; 0.0 for a task without ingredients.
; -1.0 when an ingredient does not resolve: leaving it out would undercharge,
; so the contract is refused. Global so the harness reads the same number.
Float Function TaskIngredientCost(string asProfession, Int aiTaskIndex) global
    Int count = WOSK_Registry.CountTaskIngredients(asProfession, aiTaskIndex)
    Float total = 0.0
    Int i = 0
    while i < count
        string formRef = WOSK_Registry.GetTaskIngredientString(asProfession, aiTaskIndex, i, "form", "")
        Float perUnit = WOSK_Registry.GetTaskIngredientFloat(asProfession, aiTaskIndex, i, "count", 0.0)
        Form item = WOSK_DepletionScript.ResolveFormRef(formRef)
        if !item || perUnit <= 0.0
            Debug.Trace("WOSK_WorkerAlias: TaskIngredientCost - ingredient '" + formRef + "' not resolved (count=" + perUnit + ")")
            return -1.0
        endIf
        total += perUnit * item.GetGoldValue()
        i += 1
    endwhile
    return WholeGold(total)
EndFunction

; "plugin|formid" -> Form. D105 etapa 3: the parser moved to
; WOSK_DepletionScript.ResolveFormRef (global), so the source code can use it too.
Form Function _ResolveFormRef(string asFormRef)
    return WOSK_DepletionScript.ResolveFormRef(asFormRef)
EndFunction

; No PACK is ever generated by this project; behavior is
; ActorUtil.AddPackageOverride() (PapyrusUtil SE, confirmed real) against
; real vanilla packages only.
; D105 etapa 2: both packages go to the actor's LinkCustom02 linked reference -
; defaultTravelToLinkCustom02 (Travel template, PLDT near linked ref with that
; keyword) and DefaultSandboxLinkCustom02512 (Sandbox template, radius 512),
; read in Skyrim.esm. Until D105 this was Travel itself (0x00016FAA), a
; template whose location is the editor location - the worker never left.
Package Function _TravelPackage()
    return Game.GetFormFromFile(0x000235E2, "Skyrim.esm") as Package
EndFunction

Package Function _SandboxPackage()
    return Game.GetFormFromFile(0x000DD837, "Skyrim.esm") as Package
EndFunction

Keyword Function _TravelKeyword()
    return Game.GetFormFromFile(0x0005D5E7, "Skyrim.esm") as Keyword
EndFunction

; Points the packages above at akTarget (WOSK_Native.SetLinkedRef, D215).
Function _SetTravelTarget(Actor akWorker, ObjectReference akTarget)
    WOSK_Native.SetLinkedRef(akWorker, akTarget, _TravelKeyword())
    Debug.Trace("WOSK_WorkerAlias: " + akWorker + " travel target -> " + akTarget)
EndFunction

; V024 (log of 2026-09-15): right after loading a save with the worker WORKING,
; the LinkCustom02 reference set above was None. The package overrides
; (PapyrusUtil) kept working after that load; the target did not. Called by
; WOSK_ControllerScript on every load: puts the target back from what StorageUtil
; keeps - the source destination while going or working, home on the way back.
; The trace before any change is also the V024 measurement.
Function RestoreTravelTarget()
    Actor worker = GetActorRef()
    if !worker
        return
    endIf
    ; D216: the DLL forgets its watched bandit on every load.
    Actor encounterThreat = StorageUtil.GetFormValue(worker, "WOSK_EncounterThreat", None) as Actor
    if encounterThreat && !encounterThreat.IsDead()
        _WatchThreat(encounterThreat)
    endIf
    string contract = StorageUtil.GetStringValue(worker, "WOSK_Contract", CONTRACT_IDLE)
    ; Real-time origins are process-local. Keep the saved observation budget,
    ; but never compare this process with the sample timestamp of another one.
    StorageUtil.UnsetFloatValue(worker, "WOSK_CutPollReal")
    StorageUtil.UnsetIntValue(worker, "WOSK_CutObservation")
    if StorageUtil.GetStringValue(worker, "WOSK_StumpFailure", "") != ""
        ; Reinstall both overrides and the saved home link in the new process.
        StorageUtil.UnsetIntValue(worker, "WOSK_StumpFailureReturn")
        _StumpFailureReturnTick(worker)
        return
    endIf
    ; Fase 33 etapa 2 (D263, V065): the round-9 hunter loaded in TRAVELING_BACK, the contract
    ; resolved and sent her "home" from the road, and she never reached the inn. Every load
    ; checks that a worker without a running contract is in his home cell (the contract
    ; running at load is checked by the clock, and again by the cell load of the player).
    StorageUtil.UnsetIntValue(worker, "WOSK_HomeFixN")
    ; Fase 35 etapa 4 (D313): the link is lost on a load (V024): the guard's tick puts it back.
    if WOSK_Guards.GuardOf(worker)
        RegisterForSingleUpdate(6.0)
    endIf
    EnsureAtHome("load")
    ; Fase 26 conserto 1 (D233): a worker hired before the state faction existed,
    ; or whose rank was lost, gets it back from the key on every load.
    WOSK_WorkerState.Reconcile(worker)
    ; Fase 25 (D227): the backpack follows the contract across a load.
    ; Fase 27 (D232): the outfit first - a refresh of it can take the pack off.
    WOSK_Outfits.Reconcile(worker, _WorkerProfession(worker))
    WOSK_Backpack.Reconcile(worker, _WorkerProfession(worker), contract != CONTRACT_IDLE)
    ; Fase 28 (D234): a cook on a contract goes back to his pot (the link is lost
    ; on load, V024); also takes a contract of the previous build off the travel
    ; package. No pot: the home sandbox he was left on stands.
    if (contract == CONTRACT_TRAVELING_TO || contract == CONTRACT_WORKING || contract == CONTRACT_TRAVELING_BACK) && _WorkerProfession(worker) == "cook"
        Bool resumed = WOSK_PlayerHouse.StartCooking(worker)
        Debug.Trace("WOSK_WorkerAlias: " + worker + " cook on load - contract=" + contract + " resumedAtPot=" + resumed)
        return
    endIf
    if StorageUtil.GetIntValue(worker, "WOSK_ExteriorRoute", 0) == 1
        if contract == CONTRACT_TRAVELING_TO
            _SetTravelTarget(worker, StorageUtil.GetFormValue(worker, "WOSK_RouteDestination", None) as ObjectReference)
            ActorUtil.AddPackageOverride(worker, _TravelPackage(), 30, 0)
        elseIf contract == CONTRACT_WORKING
            ActorUtil.RemovePackageOverride(worker, _TravelPackage())
            ActorUtil.AddPackageOverride(worker, _SandboxPackage(), 30, 0)
        elseIf contract == CONTRACT_TRAVELING_BACK
            _SetTravelTarget(worker, StorageUtil.GetFormValue(worker, "WOSK_RouteReturn", None) as ObjectReference)
            ActorUtil.AddPackageOverride(worker, _TravelPackage(), 30, 0)
        endIf
        UnregisterForUpdateGameTime()
        _ExteriorRouteTick(worker)
        return
    endIf
    if StorageUtil.GetIntValue(worker, "WOSK_StumpRouteVersion", 0) >= 2
        StorageUtil.SetFloatValue(worker, "WOSK_ReturnSampleReal", -1.0)
        StorageUtil.UnsetFormValue(worker, "WOSK_ReturnObservedCell")
        if contract == CONTRACT_TRAVELING_TO && StorageUtil.GetIntValue(worker, "WOSK_ExitWalk", 0) == 1
            Int serial = StorageUtil.GetIntValue(worker, "WOSK_ExitSerial", 0)
            if StorageUtil.GetIntValue(worker, "WOSK_ExitCrossing_" + serial, 0) > 0
                StorageUtil.SetFloatValue(worker, "WOSK_ExitCrossingReal", Utility.GetCurrentRealTime())
                _TraceFirewoodExit(worker, "resume-crossing-pending")
                _ReconcileFirewoodCrossing(worker, serial)
                RegisterForSingleUpdate(2.0)
                return
            endIf
            if !worker.GetParentCell()
                _TraceFirewoodExit(worker, "resume-source-unavailable")
                RegisterForSingleUpdate(2.0)
                return
            endIf
            if worker.GetParentCell() != StorageUtil.GetFormValue(worker, "WOSK_IssueCell", None)
                _MarkDeparted(worker, "observed departure on load")
                RegisterForSingleUpdate(2.0)
                return
            endIf
        endIf
        if contract == CONTRACT_TRAVELING_TO && StorageUtil.GetIntValue(worker, "WOSK_Departed", 0) == 0 && (WOSK_Stump.HouseOfHome(_HomeTarget(worker)) == "tundra_homestead" || WOSK_Stump.IsHallHome(_HomeTarget(worker))) && worker.GetParentCell() && worker.GetParentCell() == StorageUtil.GetFormValue(worker, "WOSK_IssueCell", None)
            ObjectReference approach = _PrepareFirewoodExit(worker)
            StorageUtil.SetFloatValue(worker, "WOSK_IssueRealTime", Utility.GetCurrentRealTime())
            if approach
                _SetTravelTarget(worker, approach)
                WOSK_PlayerHouse.LeaveHome(worker)
                ActorUtil.AddPackageOverride(worker, _TravelPackage(), 30, 0)
                worker.EvaluatePackage()
            else
                ActorUtil.RemovePackageOverride(worker, _TravelPackage())
                _SetTravelTarget(worker, None)
                _TraceFirewoodExit(worker, "no-approach-package-skipped")
            endIf
            _TraceFirewoodExit(worker, "resume-target")
            RegisterForSingleUpdate(2.0)
            return
        elseIf contract == CONTRACT_TRAVELING_BACK
            _TraceFirewoodReturn(worker, "resume")
        endIf
    endIf
    ObjectReference expected = None
    if contract == CONTRACT_TRAVELING_TO || contract == CONTRACT_WORKING
        expected = StorageUtil.GetFormValue(worker, "WOSK_ContractDestination", None) as ObjectReference
    elseIf contract == CONTRACT_TRAVELING_BACK
        expected = _HomeTarget(worker)
        if StorageUtil.GetIntValue(worker, "WOSK_StumpRouteVersion", 0) >= 2
            expected = StorageUtil.GetFormValue(worker, "WOSK_StumpContractHome", None) as ObjectReference
        endIf
    endIf
    if StorageUtil.GetIntValue(worker, "WOSK_RouteFinishing", 0) == 1 && contract == CONTRACT_WORKING
        expected = StorageUtil.GetFormValue(worker, "WOSK_StumpContractHome", None) as ObjectReference
    endIf
    if !expected
        return
    endIf
    if StorageUtil.GetIntValue(worker, "WOSK_StumpRouteVersion", 0) >= 2
        RegisterForSingleUpdate(2.0)
    endIf
    ObjectReference current = worker.GetLinkedRef(_TravelKeyword())
    Debug.Trace("WOSK_WorkerAlias: " + worker + " travel target on load - contract=" + contract + \
                " current=" + current + " expected=" + expected)
    if current == expected
        return
    endIf
    _SetTravelTarget(worker, expected)
    ; The package may already have been picked with no target during the load.
    worker.EvaluatePackage()
    _TracePosition(worker, "travel target restored")
EndFunction

; Where the worker goes back to: his own home (Fase 24, D223 - the player's house
; for a worker who lives there, WOSK_PlayerHouse), else the hold's configured
; home (SetWorkerHome), else the candidate marker of the spot the worker was
; hired from, else the inn's first candidate marker (a worker hired before D105
; etapa 2 has no spot saved).
ObjectReference Function _FollowerHouseMarker(Actor akWorker)
    if !WOSK_Followers.IsFollower(akWorker)
        return None
    endIf
    string house = WOSK_PlayerHouse.ChosenHouse()
    if house == ""
        return None
    endIf
    return WOSK_PlayerHouse.HomeMarker(house)
EndFunction

; Fase 34 etapa 7 (D310, V090): " and heads back to <place>" for a follower leaving the service, the
; place being his own home (the one ReleaseFollower sends him to); "" when the game names none.
string Function _HeadsBackTo(Actor akWorker)
    string place = WOSK_Followers.OwnHomeName(akWorker)
    if place == ""
        return ""
    endIf
    return " and heads back to " + place
EndFunction

Bool Function _NativeHome(Actor akWorker)
    if StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE) != CONTRACT_IDLE
        ObjectReference frozen = _HomeTarget(akWorker)
        return StorageUtil.GetIntValue(akWorker, "WOSK_ContractNativeHome", 0) == 1 && !frozen
    endIf
    if _WorkerProfession(akWorker) != "cook" && WOSK_ControllerScript.HallHome(WOSK_ControllerScript.WorkerHold(akWorker))
        return false
    endIf
    return StorageUtil.GetIntValue(akWorker, WOSK_Followers.KeyNativeHome(), 0) == 1
EndFunction

ObjectReference Function _HomeTarget(Actor akWorker)
    string contract = StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE)
    if contract != CONTRACT_IDLE
        if StorageUtil.GetIntValue(akWorker, "WOSK_ContractHomeFrozen", 0) == 0
            ; A 1.2 contract keeps its original return and clocks until collection.
            StorageUtil.SetFormValue(akWorker, "WOSK_ContractHome", _LegacyHomeTarget(akWorker))
            StorageUtil.SetIntValue(akWorker, "WOSK_ContractNativeHome", StorageUtil.GetIntValue(akWorker, WOSK_Followers.KeyNativeHome(), 0))
            StorageUtil.SetStringValue(akWorker, "WOSK_ContractHold", WOSK_ControllerScript.WorkerHold(akWorker))
            StorageUtil.SetIntValue(akWorker, "WOSK_ContractHomeFrozen", 1)
            Debug.Trace("WOSK_WorkerAlias: active contract return frozen; clocks, route, pending batch unchanged")
        endIf
        return StorageUtil.GetFormValue(akWorker, "WOSK_ContractHome", None) as ObjectReference
    endIf
    ; A linked kitchen/home remains the cook's workplace, wait and delivery point.
    if _WorkerProfession(akWorker) == "cook"
        return _LegacyHomeTarget(akWorker)
    endIf
    string hold = WOSK_ControllerScript.WorkerHold(akWorker)
    ObjectReference hall = WOSK_ControllerScript.HallHome(hold)
    if hall
        return hall
    endIf
    ObjectReference regional = WOSK_ControllerScript.RegionalMarker(hold, 1)
    if regional
        return regional
    endIf
    return _LegacyHomeTarget(akWorker)
EndFunction

; D105 etapa 2 (test 2026-09-15): where the worker is, for the log - so a tester
; can let time pass and still know where the worker went. Distance to the travel
; target only when both are in the same worldspace, or the same interior cell;
; across spaces GetDistance means nothing.
; Where the worker IS, in words the player recognises - not the coordinates
; _WhereString() logs. The three fallbacks are ordered by how much they tell
; him: a named Location, then the cell, then the place he sent the worker to.
;
; Named _DeathPlace until queue item 12, when the tracker started calling it
; for a worker who is very much alive. The function never had anything to do
; with dying; the ledger's death line was just its only caller.
string Function _PlaceWords(Actor akWorker)
    Location loc = akWorker.GetCurrentLocation()
    if loc && loc.GetName() != ""
        return "at " + loc.GetName()
    endIf
    Cell parentCell = akWorker.GetParentCell()
    if parentCell && parentCell.GetName() != ""
        return "at " + parentCell.GetName()
    endIf
    ; Open ground away from anything named - and that is most of the route. The
    ; contract's own source is the only place name left, and it is the one he
    ; picked himself.
    string sourceId = StorageUtil.GetStringValue(akWorker, "WOSK_ContractSource", "")
    if sourceId != ""
        return "on the road to " + sourceId
    endIf
    return "in an unnamed place"
EndFunction

; OnDeath hands over None for a trap, a fall, drowning or a scripted kill.
; Saying that outright is the answer; "unknown killer" would read as a hole in
; the record, and the maintainer already lost a worker to a trap at Halted Stream
; Camp with nothing written down.
string Function _KillerName(Actor akKiller)
    if !akKiller
        return "no killer - a trap, a fall or the cold"
    endIf
    string name = akKiller.GetDisplayName()
    if name == ""
        return "killed by something with no name"
    endIf
    return "killed by " + name
EndFunction

Function _TracePosition(Actor akWorker, string asWhy)
    Debug.Trace("WOSK_WorkerAlias: " + akWorker + " position (" + asWhy + ") " + _WhereString(akWorker))
EndFunction

Function _TraceCombat(Actor akWorker, string asWhy)
    Debug.Trace("WOSK_WorkerAlias: " + akWorker + " " + asWhy + " - combatState=" + akWorker.GetCombatState() + \
                " sneaking=" + akWorker.IsSneaking() + " alerted=" + akWorker.IsAlerted() + \
                " package=" + akWorker.GetCurrentPackage() + \
                " contract=" + StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE) + " " + _WhereString(akWorker))
EndFunction

string Function _WhereString(Actor akWorker)
    WorldSpace space = akWorker.GetWorldSpace()
    Cell parentCell = akWorker.GetParentCell()
    string where = "gameDay=" + Utility.GetCurrentGameTime() + " world=" + space + " cell=" + parentCell + \
                   " pos=(" + (akWorker.GetPositionX() as Int) + "," + (akWorker.GetPositionY() as Int) + "," + \
                   (akWorker.GetPositionZ() as Int) + ") loaded=" + akWorker.Is3DLoaded()
    ObjectReference target = akWorker.GetLinkedRef(_TravelKeyword())
    if !target
        return where + " target=None"
    endIf
    where += " target=" + target
    if _SameSpace(akWorker, target)
        return where + " dist=" + (akWorker.GetDistance(target) as Int)
    endIf
    return where + " dist=n/a (other space)"
EndFunction

; Same worldspace, or the same interior cell - the only cases where
; GetDistance between the two means anything.
Bool Function _SameSpace(ObjectReference akA, ObjectReference akB)
    WorldSpace space = akA.GetWorldSpace()
    if space
        return akB.GetWorldSpace() == space
    endIf
    Cell parentCell = akA.GetParentCell()
    if !parentCell
        return false
    endIf
    return akB.GetParentCell() == parentCell
EndFunction

; Fase 34 etapa 6 (D309, V088): the place the worker's home is, in words, for the notice and the
; panel. A follower of Whiterun: the location of his own home (his editor location, e.g. The
; Drunken Huntsman for Jenassa); any other worker: the cell of his home marker (The Bannered
; Mare, or the player's house). "home" only when nothing reads.
string Function HomePlaceName(Actor akWorker)
    if _NativeHome(akWorker)
        Location own = akWorker.GetEditorLocation()
        if own && own.GetName() != ""
            return own.GetName()
        endIf
        return "home"
    endIf
    ObjectReference home = _HomeTarget(akWorker)
    if home
        Cell homeCell = home.GetParentCell()
        if homeCell && homeCell.GetName() != ""
            return homeCell.GetName()
        endIf
    endIf
    return "home"
EndFunction

; Fase 34 etapa 6 (D309, V088): "back" only when he is there. A follower of Whiterun has no marker
; (D299): his own package is meant to take him home, but the clock can end the leg before he
; arrives (V088: Jenassa on the open map, the panel said "back home"). When the leg ends and he
; is not in his own home location, he is put at his editor location, as the non-native worker
; is put at his marker (_ReturnHomeCore). Called before AWAITING_PICKUP; HOME-STATE after.
Function _PlaceAtNativeHome(Actor akWorker)
    if !_NativeHome(akWorker)
        return
    endIf
    Location own = akWorker.GetEditorLocation()
    if !own
        Debug.Trace("WOSK_WorkerAlias: " + akWorker + " has no editor location - not placed at his home")
        return
    endIf
    if akWorker.IsInLocation(own)
        Debug.Trace("WOSK_WorkerAlias: " + akWorker + " is already in his home location " + own.GetName())
        return
    endIf
    Debug.Trace("WOSK_WorkerAlias: " + akWorker + " not in his home location when the leg ended - placed at " + own.GetName() + " " + _WhereString(akWorker))
    akWorker.MoveToMyEditorLocation()
    akWorker.EvaluatePackage()
    LogHomeState("leg ended, placed at home")
EndFunction

Bool Function _IsAtHome(Actor akWorker)
    ObjectReference home = _HomeTarget(akWorker)
    if !home || !_SameSpace(akWorker, home)
        return false
    endIf
    return akWorker.GetDistance(home) <= HOME_ARRIVAL_RADIUS_UNITS
EndFunction

; Fase 15: a task with bowMultiplier > 1.0 (the hunter's) multiplies
; the batch when the worker has a bow equipped at issue. One read of the
; equipped weapon, at issue; 1.0 for every other task, or without a bow.
; ASSUMPTION: a hired NPC may never have a bow equipped (Fase 15 A).
Float Function _GearMultiplier(Actor akWorker, string asProfession, Int aiTaskIndex)
    Float bow = WOSK_Registry.GetTaskFloat(asProfession, aiTaskIndex, "bowMultiplier", 1.0)
    if bow <= 1.0
        return 1.0
    endIf
    ; Fase 30 (D243): the multiplier is the tier value of the bow he carries
    ; (WOSK_Gear.BowMultiplier -> hunter tiers, bowGearMultiplier), no longer the
    ; task's fixed one (bow here is only the fallback and the "this task uses a bow"
    ; marker). The mod's own hunting bow still pays nothing (D238).
    Weapon equipped = akWorker.GetEquippedWeapon(false)
    Float gear = WOSK_Gear.BowMultiplier(akWorker, asProfession, bow)
    Debug.Trace("WOSK_WorkerAlias: bow read at issue - worker=" + akWorker + " weapon=" + equipped + " bowTier=" + WOSK_Gear.EquippedBowTier(akWorker) + " gear=" + gear)
    return gear
EndFunction

; Legacy 1.1 issue path, superseded by the default distance route in F37E2.
;     ; Fase 35 etapa 10 (D319): the firewood is cut at the nearest chopping block; the source above
;     ; stays (veins, price), only the place changes. No block: the sawmill of the source, as before.
;     Bool atStump = false
;     Float stumpDist = 0.0
;     Bool stumpOn = WOSK_Stump.Enabled()
;     if WOSK_Guards.TaskHasNoEscort(asTaskId)
;         Debug.Trace("WOSK_WorkerAlias: STUMP-CHAVE task=" + asTaskId + " stumpenabled=" + (stumpOn as Int) + " (0 = fixed hours, selection probe only)")
;         if !stumpOn
;             WOSK_Stump.ProbeSelection(_HomeTarget(worker))
;         endIf
;     endIf
;     if stumpOn && WOSK_Guards.TaskHasNoEscort(asTaskId)
;         ObjectReference home = _HomeTarget(worker)
;         ObjectReference stumpRef = WOSK_Stump.Pick(worker, home)
;         stumpDist = StorageUtil.GetFloatValue(worker, "WOSK_StumpDist", -1.0)
;         Bool selectedByData = stumpDist >= 0.0
;         ; A selected row can be unresolved. Only an absent selection allows the legacy search.
;         if !stumpRef && !selectedByData
;             stumpRef = WOSK_Stump.Nearest(worker, home)
;             if stumpRef
;                 stumpDist = WOSK_Stump.DistanceFor(worker, home, stumpRef, stumpDist)
;             endIf
;         endIf
;         if stumpRef
;             Debug.Trace("WOSK_WorkerAlias: STUMP-ESCOLHIDO task=" + asTaskId + " block=" + stumpRef + " selectedByData=" + (selectedByData as Int) + " travelDist=" + (stumpDist as Int) + " sawmill=" + destination)
;             destination = stumpRef
;             atStump = true
;         else
;             Debug.Trace("WOSK_WorkerAlias: STUMP-SEM-CEPO task=" + asTaskId + " no chopping block reachable - the sawmill of the source stands: " + destination)
;         endIf
;     endIf
;

; Superseded in F37E3: resolution used to gate issue; quotes had no request identity.
;     if !destination
;         Debug.Trace("WOSK_WorkerAlias: IssueContract refused, source '" + sourceId + "' of " + resourceType + \
;                      " has no destination that resolves (task=" + asTaskId + ")")
;         _Outcome("issue", "NO_DESTINATION")
;         return false
;     endIf
;     ; The same estimate is sent before issue and applied here, before any charge.
;     Bool atStump = false
;     Float stumpDist = 0.0
;     Float[] stumpEstimate = new Float[5]
;     if WOSK_Guards.TaskHasNoEscort(asTaskId)
;         stumpEstimate = FirewoodEstimate()
;         if stumpEstimate[0] < 0.0
;             Debug.Trace("WOSK_WorkerAlias: STUMP-REFUSED reason=no_selection fixedHoursFallback=none")
;             Debug.Notification("Honest Work: no chopping block can be selected for this home. No gold charged.")
;             _Outcome("issue", "NO_DESTINATION")
;             return false
;         endIf
;         ObjectReference stumpRef = WOSK_Stump.ResolveBlock(stumpEstimate[0] as Int)
;         if !stumpRef
;             Debug.Trace("WOSK_WorkerAlias: STUMP-REFUSED reason=chosen_reference_unavailable fixedHoursFallback=none")
;             Debug.Notification("Honest Work: the chosen chopping block is unavailable. Visit its area and try again. No gold charged.")
;             _Outcome("issue", "NO_DESTINATION")
;             return false
;         endIf
;         stumpDist = stumpEstimate[1]
;         destination = stumpRef
;         atStump = true
;         Debug.Trace("WOSK_WorkerAlias: STUMP-ESCOLHIDO build=F37E2 task=" + asTaskId + " block=" + stumpRef + " travelDist=" + stumpDist + " legacySwitchIgnored=1")
;     endIf
;
; ; A quote uses the existing outcome transport; it never issues or charges a contract.
; Function PushFirewoodQuote(Int aiSlot)
;     Float[] estimate = FirewoodEstimate()
;     Int minutes = 0
;     string code = "NO_SELECTION"
;     if estimate[0] >= 0.0
;         minutes = Math.Ceiling(estimate[4] * 60.0) as Int
;         code = "READY"
;         if !WOSK_Stump.ResolveBlock(estimate[0] as Int)
;             code = "UNAVAILABLE"
;         endIf
;     endIf
;     string parts = estimate[1] + "|" + estimate[2] + "|" + estimate[3] + "|" + estimate[4]
;     Debug.Trace("WOSK_WorkerAlias: STUMP-QUOTE build=F37E2 slot=" + aiSlot + " status=" + code + " unit=game_hours parts=" + parts + " displayMinutes=" + minutes)
;     WOSK_Panel.SetOutcome("firewoodquote", aiSlot, code, parts, minutes)
; EndFunction
;

; F37E6: retired interaction/native candidate and unguarded crossing.
; ObjectReference Function _PrepareFirewoodExit(Actor akWorker)
;     _ClearFirewoodExit(akWorker)
;     StorageUtil.SetIntValue(akWorker, "WOSK_ExitWalk", 1)
;     StorageUtil.SetIntValue(akWorker, "WOSK_ExitStep", 2)
;     StorageUtil.SetIntValue(akWorker, "WOSK_ExitProgress", 0)
;     StorageUtil.SetFloatValue(akWorker, "WOSK_ExitProgressReal", Utility.GetCurrentRealTime())
;     ObjectReference exitDoor = _FindExitDoor(akWorker)
;     StorageUtil.SetFormValue(akWorker, "WOSK_ExitDoor", exitDoor)
;     if !exitDoor || exitDoor.GetParentCell() != akWorker.GetParentCell()
;         _TraceFirewoodExit(akWorker, "door-unavailable")
;         return None
;     endIf
;     ObjectReference outside = PO3_SKSEFunctions.GetDoorDestination(exitDoor)
;     StorageUtil.SetFormValue(akWorker, "WOSK_ReturnDoor", outside)
;     ObjectReference homeRef = _HomeTarget(akWorker)
;     ObjectReference marker = homeRef.PlaceAtMe(homeRef.GetBaseObject(), 1, true, false)
;     if !marker
;         _TraceFirewoodExit(akWorker, "marker-unavailable")
;         return None
;     endIf
;     marker.MoveToInteractionLocation(exitDoor)
;     Debug.Trace("WOSK_WorkerAlias: EXIT-POINT phase=interaction door=" + exitDoor + " cell=" + marker.GetParentCell() + " x=" + marker.GetPositionX() + " y=" + marker.GetPositionY() + " z=" + marker.GetPositionZ())
;     PO3_SKSEFunctions.MoveToNearestNavmeshLocation(marker)
;     Debug.Trace("WOSK_WorkerAlias: EXIT-POINT phase=navmesh-candidate door=" + exitDoor + " cell=" + marker.GetParentCell() + " x=" + marker.GetPositionX() + " y=" + marker.GetPositionY() + " z=" + marker.GetPositionZ() + " navigationConfirmed=0")
;     if marker.GetParentCell() != akWorker.GetParentCell() || marker.GetDistance(exitDoor) >= 220.0 || marker.GetDistance(exitDoor) <= 8.0
;         marker.Delete()
;         _TraceFirewoodExit(akWorker, "approach-unavailable")
;         return None
;     endIf
;     StorageUtil.SetFormValue(akWorker, "WOSK_ExitApproach", marker)
;     StorageUtil.SetFloatValue(akWorker, "WOSK_ExitBestDistance", akWorker.GetDistance(marker))
;     StorageUtil.SetFloatValue(akWorker, "WOSK_ExitStartX", akWorker.GetPositionX())
;     StorageUtil.SetFloatValue(akWorker, "WOSK_ExitStartY", akWorker.GetPositionY())
;     return marker
; EndFunction
;
; Function _FirewoodExitTick(Actor akWorker)
;     ObjectReference marker = StorageUtil.GetFormValue(akWorker, "WOSK_ExitApproach", None) as ObjectReference
;     ObjectReference exitDoor = StorageUtil.GetFormValue(akWorker, "WOSK_ExitDoor", None) as ObjectReference
;     Float nowReal = Utility.GetCurrentRealTime()
;     Float lastProgress = StorageUtil.GetFloatValue(akWorker, "WOSK_ExitProgressReal", nowReal)
;     if nowReal < lastProgress
;         lastProgress = nowReal
;         StorageUtil.SetFloatValue(akWorker, "WOSK_ExitProgressReal", nowReal)
;     endIf
;     Bool nearDoor = false
;     if marker && exitDoor && akWorker.Is3DLoaded() && _SameSpace(akWorker, marker) && _SameSpace(akWorker, exitDoor)
;         Float dist = akWorker.GetDistance(marker)
;         Float dx = akWorker.GetPositionX() - StorageUtil.GetFloatValue(akWorker, "WOSK_ExitStartX", akWorker.GetPositionX())
;         Float dy = akWorker.GetPositionY() - StorageUtil.GetFloatValue(akWorker, "WOSK_ExitStartY", akWorker.GetPositionY())
;         Float best = StorageUtil.GetFloatValue(akWorker, "WOSK_ExitBestDistance", dist)
;         if dist <= best - 16.0 && dx * dx + dy * dy >= 1024.0
;             StorageUtil.SetIntValue(akWorker, "WOSK_ExitProgress", 1)
;             StorageUtil.SetFloatValue(akWorker, "WOSK_ExitBestDistance", dist)
;             StorageUtil.SetFloatValue(akWorker, "WOSK_ExitProgressReal", nowReal)
;             lastProgress = nowReal
;             _TraceFirewoodExit(akWorker, "walk-progress")
;         endIf
;         nearDoor = dist <= 96.0 && akWorker.GetDistance(exitDoor) < 220.0
;     endIf
;     if !nearDoor && nowReal - lastProgress < 90.0
;         if StorageUtil.GetIntValue(akWorker, "WOSK_DepartProbeN", 0) % 5 == 0
;             _TraceFirewoodExit(akWorker, "approach-sample")
;         endIf
;         return
;     endIf
;     ObjectReference outside = None
;     if exitDoor
;         outside = PO3_SKSEFunctions.GetDoorDestination(exitDoor)
;     endIf
;     if !outside
;         _TraceFirewoodExit(akWorker, "crossing-target-unavailable")
;         return
;     endIf
;     if nearDoor
;         _TraceFirewoodExit(akWorker, "near-door-crossing")
;     else
;         _TraceFirewoodExit(akWorker, "emergency-no-progress-90s")
;     endIf
;     ; This is a scripted crossing after approach, or an explicitly logged rescue.
;     ; It is never counted as walking. No move to the chopping block is used here.
;     akWorker.MoveTo(outside)
;     _TraceFirewoodExit(akWorker, "crossing-after-move")
;     if akWorker.GetParentCell() && akWorker.GetParentCell() != StorageUtil.GetFormValue(akWorker, "WOSK_IssueCell", None)
;         _MarkDeparted(akWorker, "F37E5 door crossing; see EXIT-WALK for walking/rescue")
;     endIf
; EndFunction

; Work starts at observed use of the selected furniture, after package setup.
; The budget stops the activity; it never grants the lot or ends a journey.
Function _TickRouteWork(Actor akWorker)
    if StorageUtil.GetStringValue(akWorker, "WOSK_StumpFailure", "") != ""
        _StumpFailureReturnTick(akWorker)
        return
    endIf
    ObjectReference blockRef = StorageUtil.GetFormValue(akWorker, "WOSK_ContractDestination", None) as ObjectReference
    if StorageUtil.GetIntValue(akWorker, "WOSK_RouteFinishing", 0) == 1
        if akWorker.GetFurnitureReference() != blockRef
            _TraceFirewoodReturn(akWorker, "cut-end")
            _EnterTravelingBack(akWorker)
        endIf
        return
    endIf
    if !StorageUtil.HasFloatValue(akWorker, "WOSK_RouteStart_WORKING")
        if !_AcquireCutTick(akWorker, blockRef)
            return
        endIf
    endIf
    if WOSK_WorkerState.RouteHoursLeft(akWorker, "WORKING") == -5.0
        StorageUtil.SetIntValue(akWorker, "WOSK_RouteFinishing", 1)
        Debug.Trace("WOSK-TIME phase=finishing gameHours=" + Utility.GetCurrentGameTime() * 24.0 + " work=" + StorageUtil.GetFloatValue(akWorker, "WOSK_RouteWork", -1.0))
        WOSK_Stump.StopUse(akWorker)
        ActorUtil.RemovePackageOverride(akWorker, _SandboxPackage())
        _SetTravelTarget(akWorker, StorageUtil.GetFormValue(akWorker, "WOSK_StumpContractHome", None) as ObjectReference)
        ActorUtil.AddPackageOverride(akWorker, _TravelPackage(), 30, 0)
        akWorker.EvaluatePackage()
        WOSK_PanelBridgeScript.PushPanelState()
    endIf
EndFunction

string Function PanelPhaseLabel(string asDefault)
    Actor worker = GetActorRef()
    string failure = StorageUtil.GetStringValue(worker, "WOSK_StumpFailure", "")
    if failure != ""
        if StorageUtil.GetIntValue(worker, "WOSK_StumpFailureReturn", 0) == 2
            return "Return blocked: " + failure + "; release to cancel"
        endIf
        return "Returning after failure: " + failure
    endIf
    if StorageUtil.GetIntValue(worker, "WOSK_RouteClockVersion", 0) == 1 && StorageUtil.GetStringValue(worker, "WOSK_Contract", CONTRACT_IDLE) == CONTRACT_WORKING
        if StorageUtil.GetIntValue(worker, "WOSK_RouteFinishing", 0) == 1 || WOSK_WorkerState.RouteHoursLeft(worker, "WORKING") == -5.0
            return "Finishing work"
        elseIf !StorageUtil.HasFloatValue(worker, "WOSK_RouteStart_WORKING")
            return "Preparing to cut"
        endIf
    endIf
    return asDefault
EndFunction

; Replaced timing expressions retained for review/compatibility history, F37E7.
;     return WOSK_Stump.Estimate(_HomeTarget(worker), multiplier)
;             elseIf _firewoodQuoteParts[0] != stumpEstimate[0] || _firewoodQuoteParts[4] != stumpEstimate[4]
;         StorageUtil.SetFormValue(worker, "WOSK_StumpContractHome", _HomeTarget(worker))
; " legBack=" + stumpEstimate[2] + " total="
;  + chosen + "|" + problem
;     Debug.Trace("WOSK_WorkerAlias: STUMP-QUOTE
;             StorageUtil.SetFloatValue(akWorker, "WOSK_StumpWorkStart", Utility.GetCurrentGameTime() * 24.0)
;         Float start = StorageUtil.GetFloatValue(akWorker, "WOSK_StumpWorkStart", -1.0)
;         if start >= 0.0 && Utility.GetCurrentGameTime() * 24.0 - start >= StorageUtil.GetFloatValue(akWorker, "WOSK_StumpWork", 1.0)
;             _TraceFirewoodReturn(akWorker, "home-arrived")
;             _ArrivedHome
;     _SetTravelTarget(akWorker, returnTarget)
;     _AdvanceTo(akWorker, CONTRACT_TRAVELING_BACK)
;     StorageUtil.UnsetFloatValue(akWorker, "WOSK_ContractStartHours")
;     return ContractHoursLeft()
; EndFunction
;
; Bool Function _PickUpTo
;     if !expected
;         return
;     endIf
;     if StorageUtil.GetIntValue(worker, "WOSK_StumpRouteVersion", 0) >= 2

; The existing route tick supplies live game time, including while the panel is
; open. Do not leave a stale positive number visible after an estimate expires.
Function _PushRouteClockIfChanged(Actor akWorker)
    string phase = StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE)
    Float left = PanelHoursLeft()
    Int minute = left as Int
    if left > 0.0
        minute = Math.Ceiling(left * 60.0)
    endIf
    if StorageUtil.GetIntValue(akWorker, "WOSK_RouteDisplayMinute", -999) != minute || StorageUtil.GetStringValue(akWorker, "WOSK_RouteDisplayPhase", "") != phase
        StorageUtil.SetIntValue(akWorker, "WOSK_RouteDisplayMinute", minute)
        StorageUtil.SetStringValue(akWorker, "WOSK_RouteDisplayPhase", phase)
        WOSK_PanelBridgeScript.PushPanelState()
    endIf
EndFunction


Function _TraceCutProbe(Actor akWorker, ObjectReference akBlock, string asPhase)
    if !akWorker || !akBlock
        return
    endIf
    Cell blockCell = akBlock.GetParentCell()
    ActorBase ownerActor = akBlock.GetActorOwner()
    Faction ownerFaction = akBlock.GetFactionOwner()
    ActorBase cellActor = None
    Faction cellFaction = None
    if blockCell
        cellActor = blockCell.GetActorOwner()
        cellFaction = blockCell.GetFactionOwner()
    endIf
    ObjectReference currentFurniture = akWorker.GetFurnitureReference()
    Keyword linkKey = Game.GetFormFromFile(0x0005D5E7, "Skyrim.esm") as Keyword
    ObjectReference actualLink = akWorker.GetLinkedRef(linkKey)
    ObjectReference expectedLink = StorageUtil.GetFormValue(akWorker, "WOSK_CutLinked", None) as ObjectReference
    Bool usePhysical = akBlock.IsFurnitureInUse(true)
    Bool useReserved = akBlock.IsFurnitureInUse(false)
    Package actualPackage = akWorker.GetCurrentPackage()
    Debug.Trace("WOSK-CUT-PROBE build=F37E13 phase=" + asPhase + " worker=" + akWorker + " block=" + akBlock + " base=" + akBlock.GetBaseObject() + " ownerActor=" + ownerActor + " ownerFaction=" + ownerFaction + " cell=" + blockCell + " cellActor=" + cellActor + " cellFaction=" + cellFaction)
    Debug.Trace("WOSK-CUT-PROBE phase=" + asPhase + " usePhysical=" + usePhysical + " useReserved=" + useReserved + " furniture=" + currentFurniture + " expectedPackage=" + WOSK_Stump.ChopPackage() + " actualPackage=" + actualPackage + " expectedLink=" + expectedLink + " actualLink=" + actualLink + " distance=" + akWorker.GetDistance(akBlock) + " attempt=" + StorageUtil.GetIntValue(akWorker, "WOSK_CutAttempts", 0) + " poll=" + StorageUtil.GetIntValue(akWorker, "WOSK_CutPolls", 0))
    if usePhysical && currentFurniture != akBlock
        Actor[] nearby = PO3_SKSEFunctions.GetActorsByProcessingLevel(0)
        Int i = 0
        Int found = 0
        while i < nearby.Length
            Actor candidate = nearby[i]
            if candidate && candidate.GetFurnitureReference() == akBlock
                found += 1
                Debug.Trace("WOSK-CUT-PROBE occupant=" + candidate + " block=" + akBlock + " player=" + (candidate == Game.GetPlayer()) + " occupantFurniture=" + candidate.GetFurnitureReference() + " occupantContract=" + StorageUtil.GetStringValue(candidate, "WOSK_Contract", CONTRACT_IDLE))
            endIf
            i += 1
        endwhile
        Debug.Trace("WOSK-CUT-PROBE occupantMatches=" + found + " block=" + akBlock + " intervention=not-delivered")
    endIf
EndFunction

Function _ClearCutWindow(Actor akWorker)
    StorageUtil.UnsetIntValue(akWorker, "WOSK_CutPolls")
    StorageUtil.UnsetIntValue(akWorker, "WOSK_CutAttempts")
    StorageUtil.UnsetIntValue(akWorker, "WOSK_CutObservation")
    StorageUtil.UnsetIntValue(akWorker, "WOSK_CutAlternativesDeferred")
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_CutPollReal")
EndFunction

Function _ClearCutRecovery(Actor akWorker)
    _ClearCutWindow(akWorker)
    StorageUtil.IntListClear(akWorker, "WOSK_CutTried")
EndFunction

; 13 loaded samples, >=1.5 real seconds apart: normally 12 two-second
; intervals. An initial occupied phase may be followed by one free phase.
; Missing references/cells consume no samples. Save/load keeps counts.
Bool Function _AcquireCutTick(Actor akWorker, ObjectReference akBlock)
    if StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE) != CONTRACT_WORKING || StorageUtil.GetStringValue(akWorker, "WOSK_StumpFailure", "") != ""
        return false
    endIf
    if StorageUtil.HasFloatValue(akWorker, "WOSK_RouteStart_WORKING")
        return true
    endIf
    Cell workerCell = akWorker.GetParentCell()
    Cell blockCell = None
    if akBlock
        blockCell = akBlock.GetParentCell()
    endIf
    if !akBlock || !workerCell || !blockCell || !workerCell.IsAttached() || !blockCell.IsAttached() || !akWorker.Is3DLoaded() || !akBlock.Is3DLoaded()
        if StorageUtil.GetIntValue(akWorker, "WOSK_CutObservation", -99) != -1
            Debug.Trace("WOSK-CUT observation=inconclusive worker=" + akWorker + " block=" + akBlock + " workerCell=" + workerCell + " blockCell=" + blockCell)
            StorageUtil.SetIntValue(akWorker, "WOSK_CutObservation", -1)
        endIf
        StorageUtil.UnsetFloatValue(akWorker, "WOSK_CutPollReal")
        return false
    endIf
    if akBlock != StorageUtil.GetFormValue(akWorker, "WOSK_ContractDestination", None)
        return false
    endIf
    Float nowReal = Utility.GetCurrentRealTime()
    Float lastReal = StorageUtil.GetFloatValue(akWorker, "WOSK_CutPollReal", -1.0)
    if lastReal >= 0.0 && nowReal >= lastReal && nowReal - lastReal < 1.5
        return false
    endIf
    StorageUtil.SetFloatValue(akWorker, "WOSK_CutPollReal", nowReal)
    Int polls = StorageUtil.AdjustIntValue(akWorker, "WOSK_CutPolls", 1)
    if polls > 13
        polls = 13
        StorageUtil.SetIntValue(akWorker, "WOSK_CutPolls", polls)
    endIf
    if WOSK_Native.CurrentChopPermit(akWorker) > 0
        WOSK_Stump.Use(akWorker, akBlock)
    endIf
    Bool used = akBlock.IsFurnitureInUse(true)
    Bool busy = akBlock.IsFurnitureInUse(false)
    ObjectReference currentFurniture = akWorker.GetFurnitureReference()
    Package current = akWorker.GetCurrentPackage()
    Package chop = WOSK_Stump.ChopPackage()
    Int observation = 0
    if used
        observation += 1
    endIf
    if busy
        observation += 2
    endIf
    if currentFurniture == akBlock
        observation += 4
    endIf
    if current == chop
        observation += 8
    endIf
    _TraceCutProbe(akWorker, akBlock, "sample")
    if StorageUtil.GetIntValue(akWorker, "WOSK_CutObservation", -99) != observation
        StorageUtil.SetIntValue(akWorker, "WOSK_CutObservation", observation)
        Debug.Trace("WOSK-CUT observation=loaded chosen=" + StorageUtil.GetStringValue(akWorker, "WOSK_StumpIdentity", "") + " block=" + akBlock + " useIgnoringReserved=" + used + " useIncludingReserved=" + busy + " reservationOnly=" + (busy && !used) + " furniture=" + currentFurniture + " package=" + current + " poll=" + polls)
    endIf
    ; Reservation/furniture pointer alone is not physical use.
    if used && chop && currentFurniture == akBlock && current == chop && WOSK_Native.ChopPermitActive(akWorker, akBlock)
        _TraceCutProbe(akWorker, akBlock, "physical-entry")
        WOSK_WorkerState.RouteMark(akWorker, "WORKING")
        StorageUtil.SetFloatValue(akWorker, "WOSK_StumpWorkStart", StorageUtil.GetFloatValue(akWorker, "WOSK_RouteStart_WORKING", -1.0))
        Debug.Trace("WOSK-CUT started chosen=" + StorageUtil.GetStringValue(akWorker, "WOSK_StumpIdentity", "") + " block=" + akBlock + " attempts=" + StorageUtil.GetIntValue(akWorker, "WOSK_CutAttempts", 0))
        WOSK_PanelBridgeScript.PushPanelState()
        return true
    endIf
    Int fid = StorageUtil.GetIntValue(akWorker, "WOSK_StumpFormID", 0)
    if fid <= 0
        _StumpRouteFailed(akWorker, "acquisition_identity_unavailable")
        return false
    endIf
    if StorageUtil.IntListFind(akWorker, "WOSK_CutTried", fid) < 0
        if StorageUtil.IntListAdd(akWorker, "WOSK_CutTried", fid, false) < 0
            _StumpRouteFailed(akWorker, "acquisition_storage_unavailable")
            return false
        endIf
    endIf
    Int attempts = StorageUtil.GetIntValue(akWorker, "WOSK_CutAttempts", 0)
    if !busy && (attempts == 0 || (attempts == 1 && polls >= 5))
        if !chop
            _StumpRouteFailed(akWorker, "chop_package_unavailable")
            return false
        endIf
        StorageUtil.SetIntValue(akWorker, "WOSK_CutAttempts", attempts + 1)
        if attempts == 0
            polls = 1
            StorageUtil.SetIntValue(akWorker, "WOSK_CutPolls", polls)
        endIf
        Debug.Trace("WOSK-CUT attempt=" + (attempts + 1) + " block=" + akBlock + " poll=" + polls + " worker=" + akWorker)
        _TraceCutProbe(akWorker, akBlock, "sandbox-before")
        WOSK_Stump.Use(akWorker, akBlock)
        _TraceCutProbe(akWorker, akBlock, "sandbox-after")
    endIf
    if polls >= 13
        _NextCutDestination(akWorker)
    endIf
    return false
EndFunction

Function _NextCutDestination(Actor akWorker)
    _TraceCutProbe(akWorker, StorageUtil.GetFormValue(akWorker, "WOSK_ContractDestination", None) as ObjectReference, "switch-or-return")
    if StorageUtil.HasFloatValue(akWorker, "WOSK_RouteStart_WORKING") || StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE) != CONTRACT_WORKING
        return
    endIf
    if StorageUtil.IntListCount(akWorker, "WOSK_CutTried") >= 3
        _StumpRouteFailed(akWorker, "acquisition_limit_reached")
        return
    endIf
    ObjectReference homeRef = StorageUtil.GetFormValue(akWorker, "WOSK_StumpContractHome", None) as ObjectReference
    Int next = WOSK_Stump.NextBlock(akWorker, homeRef)
    if next == -2
        if StorageUtil.GetIntValue(akWorker, "WOSK_CutAlternativesDeferred", 0) != 1
            Debug.Trace("WOSK-CUT alternatives=inconclusive nearest_reference_unavailable worker=" + akWorker)
            StorageUtil.SetIntValue(akWorker, "WOSK_CutAlternativesDeferred", 1)
        endIf
        return
    endIf
    if next < 0
        _StumpRouteFailed(akWorker, "acquisition_exhausted")
        return
    endIf
    ObjectReference destination = WOSK_Stump.ResolveBlock(next, false)
    if !destination
        return
    endIf
    Float[] legs = WOSK_Stump.RecoveryLegs(akWorker, homeRef, next)
    WOSK_Stump.StopUse(akWorker)
    ActorUtil.RemovePackageOverride(akWorker, _TravelPackage())
    _ClearCutWindow(akWorker)
    StorageUtil.SetIntValue(akWorker, "WOSK_StumpChoicePlusOne", next + 1)
    StorageUtil.SetIntValue(akWorker, "WOSK_StumpFormID", JsonUtil.IntListGet(WOSK_Stump.DataFile(), "stumpformid", next))
    StorageUtil.SetStringValue(akWorker, "WOSK_StumpIdentity", JsonUtil.StringListGet(WOSK_Stump.DataFile(), "stumplabel", next))
    StorageUtil.SetFormValue(akWorker, "WOSK_ContractDestination", destination)
    StorageUtil.SetFormValue(akWorker, "WOSK_RouteDestination", destination)
    StorageUtil.SetFloatValue(akWorker, "WOSK_RouteOut", legs[0])
    StorageUtil.SetFloatValue(akWorker, "WOSK_RouteBack", legs[1])
    StorageUtil.SetFloatValue(akWorker, "WOSK_StumpLegOut", legs[0])
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_RouteStart_TRAVELING_TO")
    WOSK_WorkerState.RouteMark(akWorker, "TRAVELING_TO")
    _SetTravelTarget(akWorker, destination)
    _AdvanceTo(akWorker, CONTRACT_TRAVELING_TO)
    ActorUtil.AddPackageOverride(akWorker, _TravelPackage(), 30, 0)
    akWorker.EvaluatePackage()
    Debug.Trace("WOSK-CUT switch chosen=" + StorageUtil.GetStringValue(akWorker, "WOSK_StumpIdentity", "") + " destination=" + destination + " tried=" + StorageUtil.IntListCount(akWorker, "WOSK_CutTried") + " out=" + legs[0] + " back=" + legs[1] + " work=" + StorageUtil.GetFloatValue(akWorker, "WOSK_RouteWork", -1.0))
    WOSK_PanelBridgeScript.PushPanelState()
EndFunction


; Superseded by bounded acquisition recovery, F37E11.
; Function _StartCutting(Actor akWorker, ObjectReference akBlock)
;     ActorUtil.RemovePackageOverride(akWorker, _TravelPackage())
;     WOSK_Stump.Use(akWorker, akBlock)
; EndFunction

; Superseded by bounded acquisition recovery, F37E11.
; Function _TickRouteWork(Actor akWorker)
;     ObjectReference blockRef = StorageUtil.GetFormValue(akWorker, "WOSK_ContractDestination", None) as ObjectReference
;     if !blockRef
;         return
;     endIf
;     if StorageUtil.GetIntValue(akWorker, "WOSK_RouteFinishing", 0) == 1
;         if akWorker.GetFurnitureReference() != blockRef
;             _TraceFirewoodReturn(akWorker, "cut-end")
;             _EnterTravelingBack(akWorker)
;         endIf
;         return
;     endIf
;     if !StorageUtil.HasFloatValue(akWorker, "WOSK_RouteStart_WORKING")
;         if akWorker.GetFurnitureReference() != blockRef || akWorker.GetCurrentPackage() != WOSK_Stump.ChopPackage()
;             return
;         endIf
;         WOSK_WorkerState.RouteMark(akWorker, "WORKING")
;         StorageUtil.SetFloatValue(akWorker, "WOSK_StumpWorkStart", StorageUtil.GetFloatValue(akWorker, "WOSK_RouteStart_WORKING", -1.0))
;         WOSK_PanelBridgeScript.PushPanelState()
;     endIf
;     if WOSK_WorkerState.RouteHoursLeft(akWorker, "WORKING") == -5.0
;         StorageUtil.SetIntValue(akWorker, "WOSK_RouteFinishing", 1)
;         Debug.Trace("WOSK-TIME phase=finishing gameHours=" + Utility.GetCurrentGameTime() * 24.0 + " work=" + StorageUtil.GetFloatValue(akWorker, "WOSK_RouteWork", -1.0))
;         WOSK_Stump.StopUse(akWorker)
;         ActorUtil.RemovePackageOverride(akWorker, _SandboxPackage())
;         _SetTravelTarget(akWorker, StorageUtil.GetFormValue(akWorker, "WOSK_StumpContractHome", None) as ObjectReference)
;         ActorUtil.AddPackageOverride(akWorker, _TravelPackage(), 30, 0)
;         akWorker.EvaluatePackage()
;         WOSK_PanelBridgeScript.PushPanelState()
;     endIf
; EndFunction

; Replaced F37E11 failure teardown, retained for mechanism history.
; ; A route failure holds the contract and its batch. Releasing the worker is the explicit
; ; cancellation path; passing an estimated deadline never creates a deliverable lot.
; Function _StumpRouteFailed(Actor akWorker, string asReason)
;     WOSK_Stump.StopUse(akWorker)
;     ActorUtil.RemovePackageOverride(akWorker, _TravelPackage())
;     _SetTravelTarget(akWorker, None)
;     _ClearCutRecovery(akWorker)
;     akWorker.EvaluatePackage()
;     if StorageUtil.GetIntValue(akWorker, "WOSK_ExitWalk", 0) == 1
;         ActorUtil.RemovePackageOverride(akWorker, _TravelPackage())
;         _ClearFirewoodExit(akWorker)
;         _SetTravelTarget(akWorker, None)
;     endIf
;     if StorageUtil.GetStringValue(akWorker, "WOSK_StumpFailure", "") == ""
;         StorageUtil.SetStringValue(akWorker, "WOSK_StumpFailure", asReason)
;         string milestone = StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE)
;         Debug.Trace("WOSK_WorkerAlias: STUMP-FAILED reason=" + asReason + " lastMilestone=" + milestone + " chosen=" + StorageUtil.GetStringValue(akWorker, "WOSK_StumpIdentity", "") + " pickup=0 " + _WhereString(akWorker))
;         Debug.Notification("Honest Work: firewood route failed (" + asReason + "). No batch is ready. The worker can be released to cancel.")
;         _Outcome("route", "FAILED", asReason)
;     endIf
; EndFunction
;

; Exterior pilot: share the phase clock and transition/settlement funnels, not
; furniture use. No plants are activated, and no loot is available in transit.
Function _ExteriorRouteTick(Actor akWorker)
    if GetActorRef() != akWorker || akWorker.IsDead()
        return
    endIf
    string phase = StorageUtil.GetStringValue(akWorker, "WOSK_Contract", CONTRACT_IDLE)
    if phase != CONTRACT_TRAVELING_TO && phase != CONTRACT_WORKING && phase != CONTRACT_TRAVELING_BACK
        return
    endIf
    if StorageUtil.GetStringValue(akWorker, "WOSK_StumpFailure", "") != ""
        _StumpFailureReturnTick(akWorker)
        return
    endIf
    ObjectReference destination = StorageUtil.GetFormValue(akWorker, "WOSK_RouteDestination", None) as ObjectReference
    ObjectReference homeRef = StorageUtil.GetFormValue(akWorker, "WOSK_RouteReturn", None) as ObjectReference
    if !destination || destination.IsDeleted() || destination.IsDisabled() || !homeRef || homeRef.IsDeleted() || homeRef.IsDisabled()
        _StumpRouteFailed(akWorker, "exterior_target_unavailable")
        return
    endIf
    if WOSK_Guards.GuardOf(akWorker)
        WOSK_Guards.Tick(akWorker)
    endIf
    ; ASSUMPTION: after 72 game hours on either travel leg, cancel the batch
    ; and attempt a safe return. No teleport or clock-only success is allowed.
    Float start = StorageUtil.GetFloatValue(akWorker, "WOSK_RouteStart_" + phase, -1.0)
    if phase != CONTRACT_WORKING && start >= 0.0 && Utility.GetCurrentGameTime() * 24.0 - start >= 72.0
        _StumpRouteFailed(akWorker, "exterior_path_timeout")
        return
    endIf
    if phase == CONTRACT_TRAVELING_TO
        _DepartureProbe(akWorker)
        if _SameSpace(akWorker, destination) && akWorker.GetDistance(destination) <= 400.0
            WOSK_WorkerState.RouteMark(akWorker, CONTRACT_WORKING)
            _EnterWorking(akWorker)
            Debug.Trace("WOSK-ROUTE pilot=herb_common phase=WORKING arrival=observed action=zone_simulation pickup=0")
        endIf
    elseIf phase == CONTRACT_WORKING
        if WOSK_WorkerState.RouteHoursLeft(akWorker, CONTRACT_WORKING) == -5.0
            _EnterTravelingBack(akWorker)
            Debug.Trace("WOSK-ROUTE pilot=herb_common phase=TRAVELING_BACK pickup=0")
        endIf
    elseIf _SameSpace(akWorker, homeRef) && akWorker.GetDistance(homeRef) <= HOME_ARRIVAL_RADIUS_UNITS
        WOSK_WorkerState.RouteMark(akWorker, CONTRACT_AWAITING_PICKUP)
        Debug.Trace("WOSK-ROUTE pilot=herb_common phase=AWAITING_PICKUP arrival=observed")
        _ArrivedHome(akWorker, 0)
        return
    endIf
    _PushRouteClockIfChanged(akWorker)
    RegisterForSingleUpdate(2.0)
EndFunction

ObjectReference Function _LegacyHomeTarget(Actor akWorker)
    if StorageUtil.GetIntValue(akWorker, WOSK_Followers.KeyNativeHome(), 0) == 1
        return None
    endIf
    Form home = StorageUtil.GetFormValue(akWorker, "WOSK_WorkerHome", None)
    if !home
        ; Fase 34 etapa 2, conserto P6 (D300): a follower from outside Whiterun goes to the
        ; player's house when he owns one NOW (read at every return, so a house bought later
        ; counts from the next contract); else the inn as before.
        home = _FollowerHouseMarker(akWorker)
    endIf
    if !home
        home = StorageUtil.GetFormValue(Game.GetPlayer(), "WOSK_HoldHome_0", None)
    endIf
    if !home
        home = StorageUtil.GetFormValue(akWorker, "WOSK_HomeMarker", None)
    endIf
    if !home
        home = Game.GetFormFromFile(0x00000810, "HonestWork.esp")
    endIf
    return home as ObjectReference
EndFunction

string Function SourceHold()
    Actor worker = GetActorRef()
    if worker && StorageUtil.GetStringValue(worker, "WOSK_Contract", CONTRACT_IDLE) != CONTRACT_IDLE
        return StorageUtil.GetStringValue(worker, "WOSK_ContractHold", WOSK_ControllerScript.WorkerHold(worker))
    endIf
    return WOSK_ControllerScript.WorkerHold(worker)
EndFunction

Bool Function TaskAvailableInVersion(string asTaskId) global
    return asTaskId != "labor_building_materials" && asTaskId != "labor_sawlog"
EndFunction

Bool Function RegionalLaborAllowed(string asTaskId, string asHold) global
    if asTaskId != "labor_building_materials" && asTaskId != "labor_sawlog"
        return true
    endIf
    return asHold == "The Pale" || asHold == "Hjaalmarch" || asHold == "Falkreath"
EndFunction

Bool Function BuildingOutputsValid(Int aiTaskIndex)
    if WOSK_Registry.CountTaskOutputs("laborer", aiTaskIndex) != 4
        return false
    endIf
    Int[] ids = new Int[4]
    ids[0] = 0x300F
    ids[1] = 0x3035
    ids[2] = 0x3011
    ids[3] = 0x3012
    Int i = 0
    while i < 4
        Form item = Game.GetFormFromFile(ids[i], "HearthFires.esm")
        if !item || _ResolveFormRef(WOSK_Registry.GetTaskOutputString("laborer", aiTaskIndex, i, "form", "")) != item || WOSK_Registry.GetTaskOutputFloat("laborer", aiTaskIndex, i, "weight", 0.0) <= 0.0
            return false
        endIf
        i += 1
    endwhile
    return true
EndFunction

Int[] Function BuildingMaterialCounts(Int aiQty) global
    Int[] counts = new Int[16]
    if aiQty < 7
        return counts
    endIf
    counts[3] = 1
    if aiQty >= 35
        counts[3] = 2
    endIf
    Int rest = aiQty - counts[3]
    counts[2] = Math.Floor(rest * 0.18)
    if counts[2] < 1
        counts[2] = 1
    endIf
    counts[1] = Math.Floor(rest * 0.28)
    if counts[1] <= counts[2]
        counts[1] = counts[2] + 1
    endIf
    counts[0] = rest - counts[1] - counts[2]
    return counts
EndFunction
