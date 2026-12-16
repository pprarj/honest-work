; Copyright (C) 2026 Awrawra
; SPDX-License-Identifier: GPL-3.0-only
; This file is part of Honest Work - Workers of Skyrim, free software under the
; GNU General Public License, version 3. See the LICENSE file at the repository root.

ScriptName WOSK_Pale Hidden

; HearthFires BYOHHousePale, checked against the quest and BuyProperty source.
; bOwnProperty is set by the real purchase, independently of the local title.
; TODO-VERIFY: 010BEE (HearthFires.esm) - Heljarchen Hall house record read offline; not yet confirmed in game.
BYOHHouseScript Function Estate() global
    if !Game.IsPluginInstalled("HearthFires.esm")
        return None
    endIf
    return Game.GetFormFromFile(0x010BEE, "HearthFires.esm") as BYOHHouseScript
EndFunction

Bool Function OwnsEstate() global
    BYOHHouseScript estateQuest = Estate()
    return estateQuest && estateQuest.bOwnProperty
EndFunction

; Quest alias 3 is HouseInteriorMarker, forced to HearthFires 016E05.
; TODO-VERIFY: 016E05, 016A56 (HearthFires.esm) - hall marker and interior cell read offline; not yet confirmed in game.
ObjectReference Function HouseMarker() global
    if !Game.IsPluginInstalled("HearthFires.esm")
        return None
    endIf
    ObjectReference marker = Game.GetFormFromFile(0x016E05, "HearthFires.esm") as ObjectReference
    Cell inside = Game.GetFormFromFile(0x016A56, "HearthFires.esm") as Cell
    ; F40 etapa 14 (D445): the marker is persistent (0x400 in HearthFires.esm); with
    ; the hall unloaded its parent cell may read None, which is not another cell.
    Cell markerCell = None
    if marker
        markerCell = marker.GetParentCell()
    endIf
    if marker && inside && (markerCell == inside || !markerCell) && !marker.IsDisabled() && !marker.IsDeleted()
        return marker
    endIf
    return None
EndFunction

; F40 etapa 14 (D445): the kitchen exists when the player owns the estate and one
; of the three kitchen variants is built. Judged by the variants' enable parents,
; which are persistent (0xC00 in HearthFires.esm: 016A7E, 016CEA, 016DC0), and not
; by the pots, which are not (016EF4 flags 0) and do not resolve with the hall
; unloaded - read in 20261209-035448, a built kitchen refused away from the hall.
; TODO-VERIFY: 016A7E, 016CEA, 016DC0 (HearthFires.esm) read offline as persistent
; with the initially-disabled flag; their enabled state is the kitchen built.
Bool Function KitchenBuilt() global
    if !OwnsEstate()
        return false
    endIf
    Int[] parents = new Int[3]
    parents[0] = 0x016A7E
    parents[1] = 0x016CEA
    parents[2] = 0x016DC0
    Int i = 0
    while i < 3
        ObjectReference parentRef = Game.GetFormFromFile(parents[i], "HearthFires.esm") as ObjectReference
        if parentRef && !parentRef.IsDisabled() && !parentRef.IsDeleted()
            return true
        endIf
        i += 1
    endwhile
    return false
EndFunction

; F40 etapa 14 (D449): where a Pale source is, for the "Out of sight" line. An id,
; worded on the page; "" when the place is the hold itself.
; TODO-VERIFY: 1081BB (Skyrim.esm, salmon spawn, DawnstarExterior04) and 06564D
; (AngasMillWorkMarkerREF) read offline as the places of the two zones.
string Function ColdPlace(string asResourceType) global
    if asResourceType == "pale_salmon"
        return "dawnstar_water"
    elseIf asResourceType == "pale_goat"
        return "angas_mill"
    elseIf asResourceType == "herb_common"
        return "dawnstar_fields"
    elseIf StringUtil.Find(asResourceType, "cook_") == 0
        return "heljarchen_hall"
    endIf
    return ""
EndFunction

; Each physical kitchen variant has its own enable parent. Never pick a
; disabled pot just because the player owns the land or another house.
; TODO-VERIFY: 016EF4, 017235, 017363, 016A7E, 016CEA, 016DC0, 016A56 (HearthFires.esm) and 1010B3 - pots, their enable parents and cell, read offline; not yet confirmed in game.
ObjectReference Function CookingPot() global
    if !OwnsEstate()
        return None
    endIf
    Int[] pots = new Int[3]
    Int[] parents = new Int[3]
    pots[0] = 0x016EF4
    pots[1] = 0x017235
    pots[2] = 0x017363
    parents[0] = 0x016A7E
    parents[1] = 0x016CEA
    parents[2] = 0x016DC0
    Cell inside = Game.GetFormFromFile(0x016A56, "HearthFires.esm") as Cell
    Int i = 0
    while i < 3
        ObjectReference pot = Game.GetFormFromFile(pots[i], "HearthFires.esm") as ObjectReference
        ObjectReference parentRef = Game.GetFormFromFile(parents[i], "HearthFires.esm") as ObjectReference
        if pot && parentRef && inside && pot.GetParentCell() == inside && pot.GetBaseObject() == Game.GetFormFromFile(0x1010B3, "Skyrim.esm") && pot.GetEnableParent() == parentRef && PlayerMayUse(pot) && !parentRef.IsDisabled() && !parentRef.IsDeleted() && !pot.IsDisabled() && !pot.IsDeleted()
            return pot
        endIf
        i += 1
    endwhile
    return None
EndFunction

; F40 etapa 14 (D445): a built kitchen is ready without its pot loaded; the pot is
; looked for when the cook goes to work (WOSK_PlayerHouse.StartCooking).
Bool Function KitchenReady() global
    return WOSK_Registry.CountHoldSources("The Pale", "cook_simple") > 0 && KitchenBuilt() && HouseMarker() && WOSK_PlayerHouse.CookPackage()
EndFunction

; TODO-VERIFY: 010FCE, 00C3C6, 003055 (HearthFires.esm) - material chest, its site and base, read offline; not yet confirmed in game.
ObjectReference Function MaterialChest() global
    ; One trace per refusal branch, with the reason and what was read. The
    ; panel asks on every refresh: a line is written when the answer changes
    ; (ColdChanged), not per call; a success resets it.
    BYOHHouseScript estateQuest = Estate()
    if !estateQuest || !estateQuest.bOwnProperty
        if ColdChanged("materialchest", 1)
            Debug.Trace("WOSK-PALE MaterialChest refused reason=not_owned estate=" + estateQuest)
        endIf
        return None
    endIf
    ObjectReference chest = Game.GetFormFromFile(0x010FCE, "HearthFires.esm") as ObjectReference
    ObjectReference site = Game.GetFormFromFile(0x00C3C6, "HearthFires.esm") as ObjectReference
    if !Live(chest) || !Live(site) || chest.IsLocked()
        if ColdChanged("materialchest", 2)
            Debug.Trace("WOSK-PALE MaterialChest refused reason=chest_or_site_unavailable chest=" + chest + " site=" + site + " chestLive=" + Live(chest) + " siteLive=" + Live(site))
        endIf
        return None
    endIf
    ; The real exterior crafting chest, never HouseHoldingChest in the utility
    ; cell. Purchase, actual parent, base, site and ownership must all agree.
    if chest.GetBaseObject() != Game.GetFormFromFile(0x003055, "HearthFires.esm") || chest.GetEnableParent() != site || estateQuest.SiteEnableMarker != site
        if ColdChanged("materialchest", 3)
            Debug.Trace("WOSK-PALE MaterialChest refused reason=identity chest=" + chest + " base=" + chest.GetBaseObject() + " enableParent=" + chest.GetEnableParent() + " site=" + site + " siteEnableMarker=" + estateQuest.SiteEnableMarker)
        endIf
        return None
    endIf
    ; The chest is persistent: with its exterior unloaded the engine gives no
    ; parent cell (None), which is not a different place. Identity above
    ; (base, enable parent, site of the purchased estate) already names the
    ; chest; only a cell that is there and is an interior refuses.
    Cell outside = chest.GetParentCell()
    if outside && outside.IsInterior()
        if ColdChanged("materialchest", 4)
            Debug.Trace("WOSK-PALE MaterialChest refused reason=parent_cell chest=" + chest + " cell=" + outside + " loaded=" + chest.Is3DLoaded())
        endIf
        return None
    endIf
    ; Ownership is read on the reference itself (its own owner fields), which
    ; does not need the cell. With the cell None, the cell's owner is not read:
    ; the purchase and the identity above stand for it, and an explicit owner on
    ; the chest that is not the player still refuses.
    if !PlayerMayUse(chest)
        if ColdChanged("materialchest", 5)
            Debug.Trace("WOSK-PALE MaterialChest refused reason=ownership chest=" + chest + " actorOwner=" + chest.GetActorOwner() + " factionOwner=" + chest.GetFactionOwner() + " cell=" + outside + " loaded=" + chest.Is3DLoaded())
        endIf
        return None
    endIf
    if !outside
        if ColdChanged("materialchest", 6)
            Debug.Trace("WOSK-PALE MaterialChest accepted cell=None chest=" + chest + " actorOwner=" + chest.GetActorOwner() + " factionOwner=" + chest.GetFactionOwner() + " loaded=" + chest.Is3DLoaded())
        endIf
        return chest
    endIf
    ColdChanged("materialchest", 0)
    return chest
EndFunction

Bool Function DeliveryReady() global
    return SawlogReady() && MaterialChest()
EndFunction

; Sawlogs retain the vanilla player-inventory credit. The exterior materials
; chest is not a prerequisite for this task.
; TODO-VERIFY: 010FC0, 010DDB (HearthFires.esm) - sawlog pile and its enable parent, read offline; not yet confirmed in game.
Bool Function SawlogReady() global
    if !OwnsEstate()
        return false
    endIf
    ObjectReference pile = Game.GetFormFromFile(0x010FC0, "HearthFires.esm") as ObjectReference
    ObjectReference parentRef = Game.GetFormFromFile(0x010DDB, "HearthFires.esm") as ObjectReference
    return Live(pile) && Live(parentRef) && pile.GetEnableParent() == parentRef
EndFunction

Bool Function TaskDeliveryReady(string asTaskId) global
    if asTaskId == "labor_sawlog"
        return SawlogReady()
    endIf
    return DeliveryReady()
EndFunction

Bool Function Live(ObjectReference akRef) global
    return akRef && !akRef.IsDisabled() && !akRef.IsDeleted()
EndFunction

; Missing reference ownership alone is insufficient: callers must also prove
; the purchased estate. A conflicting explicit owner always refuses access.
Bool Function PlayerMayUse(ObjectReference akRef) global
    if !akRef
        return false
    endIf
    ActorBase owner = akRef.GetActorOwner()
    Faction factionOwner = akRef.GetFactionOwner()
    Actor player = Game.GetPlayer()
    return (!owner || owner == player.GetActorBase()) && (!factionOwner || player.IsInFaction(factionOwner))
EndFunction

; TODO-VERIFY: 1081BB, 0A38EB, 10EE1E, 10638E (Skyrim.esm) and 00089B (ccbgssse001-fish.esm) - salmon spawn, shore, loot list and bases, read offline; not yet confirmed in game.
Bool Function SalmonReady() global
    if !Game.IsPluginInstalled("ccbgssse001-fish.esm")
        if ColdChanged("salmon", 1024)
            Debug.Trace("WOSK-COLD SalmonReady ready=0 dependency=ccbgssse001-fish.esm absent=1")
        endIf
        return false
    endIf
    ObjectReference spawn = Game.GetFormFromFile(0x1081BB, "Skyrim.esm") as ObjectReference
    ObjectReference shore = Game.GetFormFromFile(0x0A38EB, "Skyrim.esm") as ObjectReference
    FormList loot = Game.GetFormFromFile(0x10EE1E, "Skyrim.esm") as FormList
    Form salmon = Game.GetFormFromFile(0x00089B, "ccbgssse001-fish.esm")
    ; F40 etapa 18 (D465): the spawn 1081BB is not persistent and reads None while its
    ; cell is unloaded (after a load with the player away). Unloaded, the persistent shore
    ; and the loot list stand for it; loaded, the spawn is checked as before.
    Bool spawnOk = !spawn || (Live(spawn) && spawn.GetBaseObject() == Game.GetFormFromFile(0x10638E, "Skyrim.esm"))
    Bool ready = spawnOk && Live(shore) && loot && loot.GetSize() == 1 && salmon && loot.GetAt(0) == salmon
    ; One line per change of this signature, not per panel refresh. Each bit is
    ; one condition of the decision above; 3D load is left out (it changes as
    ; the player walks and does not decide readiness). The reads are not an
    ; atomic runtime snapshot; None means unresolved here, not proof of absence.
    Int sig = Flag(spawn != None, 1) + Flag(Live(spawn), 2) + Flag(spawn && spawn.GetBaseObject() == Game.GetFormFromFile(0x10638E, "Skyrim.esm"), 4)
    sig += Flag(shore != None, 8) + Flag(Live(shore), 16) + Flag(loot != None, 32) + Flag(loot && loot.GetSize() == 1, 64)
    sig += Flag(salmon != None, 128) + Flag(loot && salmon && loot.GetSize() > 0 && loot.GetAt(0) == salmon, 256) + Flag(!spawn, 512)
    if ColdChanged("salmon", sig)
        Debug.Trace("WOSK-COLD SalmonReady ready=" + ready + " sig=" + sig + " nonAtomic=1 spawnUnloaded=" + (!spawn) as Int + " spawn=" + spawn + " shore=" + shore + " loot=" + loot + " salmon=" + salmon)
    endIf
    return ready
EndFunction

; TODO-VERIFY: 07AB7E, 02EBE2 (Skyrim.esm) - goat actor and its leveled base, read offline; not yet confirmed in game.
; TODO-VERIFY: 0131FA (Skyrim.esm) GoatRace - race of 02EBE2, read offline; compared through GetRace, never as a literal.
Bool Function GoatReady() global
    Actor prey = Game.GetFormFromFile(0x07AB7E, "Skyrim.esm") as Actor
    ; The reference is a leveled spawn (base 0422B2, template 0422A2, whose
    ; only entry is 02EBE2, with the Traits flag): the base the engine gives
    ; back is a temporary one, never 02EBE2 itself. Identity is the race of
    ; 02EBE2, which the template passes down; any other animal has another race.
    ; The StartsDead deer 016429 never enters this path, and a dead spawn
    ; cannot support a new order.
    ActorBase goat = Game.GetFormFromFile(0x02EBE2, "Skyrim.esm") as ActorBase
    Race expected = None
    if goat
        expected = goat.GetRace()
    endIf
    Race actual = None
    if prey
        actual = prey.GetRace()
    endIf
    Bool isGoat = expected && actual == expected
    ; F40 etapa 18 (D465): the goat 07AB7E is not persistent; unloaded it reads None and the
    ; catalog stands for it (a goat of the grounds). Loaded, a dead goat is NOT_READY as before.
    Bool ready = (!prey && expected) || (Live(prey) && !prey.IsDead() && isGoat)
    ; One line per change of the signature (SalmonReady explains the bits).
    Int sig = Flag(prey != None, 1) + Flag(Live(prey), 2) + Flag(prey && !prey.IsDead(), 4) + Flag(isGoat, 8) + Flag(!prey, 16)
    if ColdChanged("goat", sig)
        ActorBase leveled = None
        if prey
            leveled = prey.GetLeveledActorBase()
        endIf
        Debug.Trace("WOSK-COLD GoatReady ready=" + ready + " sig=" + sig + " nonAtomic=1 preyUnloaded=" + (!prey) as Int + " prey=" + prey + " leveledBase=" + leveled + " race=" + actual + " expectedRace=" + expected + " expectedFrom=" + goat)
    endIf
    return ready
EndFunction

; Quarry work reuses zone simulation. Never Activate these nodes or their
; furniture: MineOreScript.giveOre credits the player, duplicating our batch.
; TODO-VERIFY: 00306B, 0E2BC7, 00A511, 0613A6, 0613A7, 017673 - quarry bases and furniture, read offline in HearthFires.esm and the master; not yet confirmed in game.
Bool Function QuarryReady(Int aiSource, Int aiDestination, Bool abClay) global
    if !Game.IsPluginInstalled("HearthFires.esm")
        if ColdChanged("quarry", 1024)
            Debug.Trace("WOSK-COLD QuarryReady ready=0 dependency=HearthFires.esm absent=1")
        endIf
        return false
    endIf
    ObjectReference node = Game.GetFormFromFile(aiSource, "HearthFires.esm") as ObjectReference
    ObjectReference destination = Game.GetFormFromFile(aiDestination, "HearthFires.esm") as ObjectReference
    Int baseId = 0x00306B
    Int furnitureId = 0x0E2BC7
    if abClay
        baseId = 0x00A511
        furnitureId = 0x0613A6
    elseIf aiDestination == 0x017673
        furnitureId = 0x0613A7
    endIf
    Bool ready = Live(node) && Live(destination) && node.GetBaseObject() == Game.GetFormFromFile(baseId, "HearthFires.esm") && destination.GetBaseObject() == Game.GetFormFromFile(furnitureId, "Skyrim.esm") && node.GetLinkedRef() == destination
    ; One line per change of the signature (SalmonReady explains the bits).
    Int sig = Flag(node != None, 1) + Flag(Live(node), 2) + Flag(destination != None, 4) + Flag(Live(destination), 8)
    sig += Flag(node && node.GetBaseObject() == Game.GetFormFromFile(baseId, "HearthFires.esm"), 16)
    sig += Flag(destination && destination.GetBaseObject() == Game.GetFormFromFile(furnitureId, "Skyrim.esm"), 32)
    sig += Flag(node && destination && node.GetLinkedRef() == destination, 64)
    if ColdChanged("quarry" + aiSource, sig)
        Debug.Trace("WOSK-COLD QuarryReady ready=" + ready + " sig=" + sig + " nonAtomic=1 sourceId=" + aiSource + " destinationId=" + aiDestination + " clay=" + abClay + " node=" + node + " destination=" + destination)
    endIf
    return ready
EndFunction

; 0 when abOn is false, aiWeight when it is true: one bit of a readiness signature.
Int Function Flag(Bool abOn, Int aiWeight) global
    if abOn
        return aiWeight
    endIf
    return 0
EndFunction

; True when the readiness signature of asKey differs from the last one traced,
; and records it. The panel asks every source on each refresh; the trace is
; written once per change, and again after a load only if the state changed.
Bool Function ColdChanged(string asKey, Int aiSig) global
    string storeKey = "WOSK_ColdTrace_" + asKey
    if StorageUtil.GetIntValue(None, storeKey, -1) == aiSig
        return false
    endIf
    StorageUtil.SetIntValue(None, storeKey, aiSig)
    return true
EndFunction

; TODO-VERIFY: the quarry source/destination pairs below (HearthFires.esm), read offline; not yet confirmed in game.
Bool Function SourceReady(string asSource) global
    if asSource == "dawnstar_common_flowers"
        return FlowerRouteReady()
    elseIf asSource == "pale_salmon_zone"
        return SalmonReady()
    elseIf asSource == "pale_goat_zone"
        return GoatReady()
    elseIf asSource == "heljarchen_hall_kitchen"
        return KitchenBuilt() && HouseMarker() && WOSK_PlayerHouse.CookPackage()
    elseIf asSource == "pale_quarry_000a66"
        return QuarryReady(0x000A66, 0x000A65, true)
    elseIf asSource == "pale_quarry_000a6a"
        return QuarryReady(0x000A6A, 0x000A69, true)
    elseIf asSource == "pale_quarry_000abf"
        return QuarryReady(0x000ABF, 0x000ABE, false)
    elseIf asSource == "pale_quarry_000acc"
        return QuarryReady(0x000ACC, 0x000ACD, false)
    elseIf asSource == "pale_quarry_000ace"
        return QuarryReady(0x000ACE, 0x000ACF, false)
    elseIf asSource == "pale_quarry_00c3a2"
        return OwnsEstate() && QuarryReady(0x00C3A2, 0x0167A3, true)
    elseIf asSource == "pale_quarry_00c3ac"
        return OwnsEstate() && QuarryReady(0x00C3AC, 0x0167A4, true)
    elseIf asSource == "pale_quarry_00c3ad"
        return OwnsEstate() && QuarryReady(0x00C3AD, 0x0167A5, true)
    elseIf asSource == "pale_quarry_0167a7"
        return OwnsEstate() && QuarryReady(0x0167A7, 0x017673, false)
    endIf
    return true
EndFunction

; Whether every reference a cold source needs resolves now. Persistence flags
; read in the masters (F40 etapa 2B): the shore 0A38EB and the quarry furniture
; are persistent; the salmon spawn 1081BB, the goat 07AB7E, the quarry nodes and
; the three flowers are not (the flowers only through HonestWork_F40Sources.esp,
; whose override can lose to a later plugin).
; ASSUMPTION: GetFormFromFile returns None for a non-persistent reference whose
; cell is not loaded; not measured in game (TESTPLAN F40.2B.1).
; TODO-VERIFY: 1081BB, 0A38EB, 07AB7E (Skyrim.esm) and the quarry pairs below (HearthFires.esm) - read offline; not yet confirmed in game.
; TODO-VERIFY: 016E05, 016A56 (HearthFires.esm) - the kitchen's hall marker and interior cell (D394).
Bool Function SourceResolves(string asSource) global
    if asSource == "dawnstar_common_flowers"
        return Flower(2) || Flower(0)
    elseIf asSource == "pale_salmon_zone"
        ; F40 etapa 18 (D465): only persistent references decide resolution - the
        ; shore marker 0A38EB; the spawn is checked by SalmonReady when loaded.
        return Game.GetFormFromFile(0x0A38EB, "Skyrim.esm") != None
    elseIf asSource == "pale_goat_zone"
        ; F40 etapa 18 (D465): the persistent work marker of the grounds, 06564D.
        return Game.GetFormFromFile(0x06564D, "Skyrim.esm") != None
    elseIf asSource == "pale_quarry_000a66"
        return QuarryResolves(0x000A66, 0x000A65)
    elseIf asSource == "pale_quarry_000a6a"
        return QuarryResolves(0x000A6A, 0x000A69)
    elseIf asSource == "pale_quarry_000abf"
        return QuarryResolves(0x000ABF, 0x000ABE)
    elseIf asSource == "pale_quarry_000acc"
        return QuarryResolves(0x000ACC, 0x000ACD)
    elseIf asSource == "pale_quarry_000ace"
        return QuarryResolves(0x000ACE, 0x000ACF)
    elseIf asSource == "pale_quarry_00c3a2"
        return QuarryResolves(0x00C3A2, 0x0167A3)
    elseIf asSource == "pale_quarry_00c3ac"
        return QuarryResolves(0x00C3AC, 0x0167A4)
    elseIf asSource == "pale_quarry_00c3ad"
        return QuarryResolves(0x00C3AD, 0x0167A5)
    elseIf asSource == "pale_quarry_0167a7"
        return QuarryResolves(0x0167A7, 0x017673)
    elseIf asSource == "heljarchen_hall_kitchen"
        ; D394: the kitchen is a catalog source too; without HearthFires its
        ; marker and cell do not resolve and the panel shows it unresolved.
        return Game.GetFormFromFile(0x016E05, "HearthFires.esm") && Game.GetFormFromFile(0x016A56, "HearthFires.esm")
    endIf
    return true
EndFunction

Bool Function QuarryResolves(Int aiSource, Int aiDestination) global
    if !Game.IsPluginInstalled("HearthFires.esm")
        return true
    endIf
    return Game.GetFormFromFile(aiSource, "HearthFires.esm") && Game.GetFormFromFile(aiDestination, "HearthFires.esm")
EndFunction

; Hire admission: a source whose references cannot be resolved from where the
; player stands may still hold work, so it does not refuse the hire; the
; contract refuses it before any gold (RefusalCode). A source whose dependency
; plugin is absent can never be ready, so it never counts as cold.
Bool Function SourceCold(string asSource) global
    if asSource == "pale_salmon_zone" && !Game.IsPluginInstalled("ccbgssse001-fish.esm")
        return false
    endIf
    if asSource == "heljarchen_hall_kitchen" && !Game.IsPluginInstalled("HearthFires.esm")
        return false
    endIf
    return !SourceResolves(asSource)
EndFunction

; The refusal code of a Pale source that is not ready. COLD_UNRESOLVED means a
; reference it needs could not be resolved from where the player stands; it is
; said, and it is refused before any gold changes hands, like every other code.
; NOT_READY: every reference resolved and the source still is not ready (a
; dead or missing goat, a harvested plant, a disabled node); the reason is
; said here, because "no source" would be false.
string Function RefusalCode(string asSource) global
    if SourceResolves(asSource)
        string code = NotReadyCode(asSource)
        Debug.Trace("WOSK-PALE RefusalCode source=" + asSource + " code=" + code + " resolves=1")
        if code == "UNREACHABLE"
            Debug.Notification("Honest Work: no plant for this work is within a worker's reach now. No gold was charged.")
        elseIf asSource == "pale_goat_zone"
            Debug.Notification("Honest Work: the goats of these grounds are gone or dead for now. No gold was charged.")
        else
            Debug.Notification("Honest Work: the grounds for this work are not ready now. No gold was charged.")
        endIf
        return code
    endIf
    Debug.Notification("Honest Work: the grounds for this work cannot be checked from here. Go near them and ask again - no gold was charged.")
    return "COLD_UNRESOLVED"
EndFunction

; TODO-VERIFY: 0972D3, 0972D9, 083CEE (Skyrim.esm) - flower references read offline; not yet confirmed in game.
ObjectReference Function Flower(Int aiIndex) global
    ObjectReference plant = None
    if aiIndex == 0
        plant = Game.GetFormFromFile(0x0972D3, "Skyrim.esm") as ObjectReference
    elseIf aiIndex == 1
        plant = Game.GetFormFromFile(0x0972D9, "Skyrim.esm") as ObjectReference
    elseIf aiIndex == 2
        plant = Game.GetFormFromFile(0x083CEE, "Skyrim.esm") as ObjectReference
    else
        return None
    endIf
    if plant
        return plant
    endIf
    ; F40 etapa 17 (D462): a later plugin that overrides the plant without the
    ; persistent flag leaves the lookup empty. With its cell loaded, the same kind
    ; of plant is searched at the position of the master record (Skyrim.esm).
    Form base = FlowerBase(aiIndex)
    if !base
        return None
    endIf
    if aiIndex == 0
        return Game.FindClosestReferenceOfType(base, 25936.658, 96150.766, -12847.817, FlowerSearchRadius())
    elseIf aiIndex == 1
        return Game.FindClosestReferenceOfType(base, 25940.246, 99079.664, -13156.66, FlowerSearchRadius())
    endIf
    return Game.FindClosestReferenceOfType(base, 27109.926, 97536.875, -12924.401, FlowerSearchRadius())
EndFunction

; ASSUMPTION: 512 units covers the height a landscape overhaul gives the same
; plant (up to 22 units read) without reaching another plant of the route.
Float Function FlowerSearchRadius() global
    return 512.0
EndFunction

; TODO-VERIFY: 077E1C, 077E1E (Skyrim.esm) - flower ingredients read offline; not yet confirmed in game.
Form Function FlowerItem(Int aiIndex) global
    if aiIndex >= 0 && aiIndex < 2
        return Game.GetFormFromFile(0x077E1C, "Skyrim.esm")
    elseIf aiIndex == 2
        return Game.GetFormFromFile(0x077E1E, "Skyrim.esm")
    endIf
    return None
EndFunction

; An absent or already-harvested plant cannot support a paid order.
; TODO-VERIFY: these TREE bases and PFIG ingredients were read in the master.
; Runtime winners and physical activation still require an in-game check.
Form Function FlowerBase(Int aiIndex) global
    if aiIndex == 0
        return Game.GetFormFromFile(0x0BCF3D, "Skyrim.esm")
    elseIf aiIndex == 1
        return Game.GetFormFromFile(0x0BCF3F, "Skyrim.esm")
    elseIf aiIndex == 2
        return Game.GetFormFromFile(0x0BCF3A, "Skyrim.esm")
    endIf
    return None
EndFunction

string Function FlowerState(Int aiIndex) global
    ObjectReference plant = Flower(aiIndex)
    if !plant
        return "missing_reference"
    endIf
    Form expected = FlowerBase(aiIndex)
    if !expected || plant.GetBaseObject() != expected || !FlowerItem(aiIndex)
        return "wrong_base_or_item"
    endIf
    if plant.IsDisabled() || plant.IsDeleted()
        return "disabled_or_deleted"
    endIf
    if plant.IsHarvested()
        return "harvested"
    endIf
    return "available"
EndFunction

Int Function FlowerCount() global
    Int count = 0
    Int sig = 0
    Int i = 0
    while i < 3
        string availability = FlowerState(i)
        if availability == "available"
            count += 1
        endIf
        sig = sig * 8 + FlowerStateCode(availability)
        i += 1
    endwhile
    ; Callers ask on every panel refresh and route check: one line when any
    ; plant changes state, not three per call.
    if ColdChanged("flowers", sig)
        Debug.Trace("WOSK-PALE flowers available=" + count + " sig=" + sig + " states=" + FlowerState(0) + "," + FlowerState(1) + "," + FlowerState(2))
    endIf
    return count
EndFunction

; Octal digit of one FlowerState answer, for the FlowerCount signature.
Int Function FlowerStateCode(string asState) global
    if asState == "available"
        return 1
    elseIf asState == "harvested"
        return 2
    elseIf asState == "disabled_or_deleted"
        return 3
    elseIf asState == "wrong_base_or_item"
        return 4
    elseIf asState == "missing_reference"
        return 5
    endIf
    return 0
EndFunction

; A positive worldspace identifies an exterior even when its cell is unloaded.
; This is admission only: arrival, loaded 3D and actual harvest remain separate.
Bool Function ExteriorDestinationReady(ObjectReference akDestination) global
    return Live(akDestination) && akDestination.GetWorldSpace() != None
EndFunction

; Readiness and quote selection use the same catalog destination as issuance.
; F40 etapa 18 (D464): the destination is the plant 083CEE itself (persistent through
; HonestWork_F40Sources.esp, a navmesh vertex 121 units away). The marker 0876E7 used
; before is the firewood marker by the chopping block and has no plant near it. With no
; reachable plant to go to the source is not ready and the panel says Unavailable.
; TODO-VERIFY: 083CEE (Skyrim.esm) - persistent plant in Tamriel, read offline.
Bool Function FlowerRouteReady() global
    ObjectReference destination = WOSK_DepletionScript.ResolveFormRef(WOSK_Registry.GetHoldSourceString("The Pale", "dawnstar_common_flowers", "destination", "")) as ObjectReference
    ObjectReference plant = Flower(2)
    WorldSpace expected = PO3_SKSEFunctions.GetFormFromEditorID("Tamriel") as WorldSpace
    ; F40 etapa 14 (D446): no loaded plant needed; the plants are part of the batch.
    string why = "ok"
    Int code = 0
    if !plant
        why = "plant_unresolved"
        code = 1
    elseIf destination != plant
        why = "destination_is_not_the_plant"
        code = 2
    elseIf !ExteriorDestinationReady(destination) || !expected || destination.GetWorldSpace() != expected
        why = "not_live_or_not_tamriel"
        code = 3
    elseIf !FlowerReachable(2)
        why = "unreachable"
        code = 4
    endIf
    if ColdChanged("herbtarget", code)
        Debug.Trace("WOSK-PALE herb-target ready=" + (code == 0) as Int + " chosen=" + destination + " why=" + why + " " + FlowerTargetText())
    endIf
    return code == 0
EndFunction

; F40 etapa 18 (D464): the code a Pale source that resolves and is not ready refuses
; with. The flowers are not ready only when no plant is reachable.
string Function NotReadyCode(string asSource) global
    if asSource == "dawnstar_common_flowers"
        return "UNREACHABLE"
    endIf
    return "NOT_READY"
EndFunction

; F40 etapa 18 (D464): the order the plants are walked. The destination plant (2,
; purple) first, where the worker arrives; then the nearest blue one (0, 1650 units
; away); the other blue one (1) last, and it is skipped (FlowerReachable).
Int Function FlowerVisit(Int aiStep) global
    if aiStep == 0
        return 2
    elseIf aiStep == 1
        return 0
    elseIf aiStep == 2
        return 1
    endIf
    return -1
EndFunction

; F40 etapa 18 (D464): a plant is reachable when a navmesh vertex lies within 256 units
; of it (read offline in cells 6,23 and 6,24: 083CEE 121 u, 0972D3 27 u, 0972D9 300 u
; with none within 256). ASSUMPTION: a vertex that near means a path the worker can walk.
Bool Function FlowerReachable(Int aiIndex) global
    return aiIndex == 0 || aiIndex == 2
EndFunction

; F40 etapa 18 (D464): why a plant is chosen or skipped, for the log.
string Function FlowerWhy(Int aiIndex) global
    if aiIndex == 2
        return "destination_plant_persistent_navmesh_121u"
    elseIf aiIndex == 0
        return "navmesh_27u"
    elseIf aiIndex == 1
        return "no_navmesh_within_256u"
    endIf
    return "none"
EndFunction

string Function FlowerTargetText() global
    return "order=2,0,1 reachable=2,0 skipped=1:" + FlowerWhy(1) + " first=083CEE:" + FlowerWhy(2)
EndFunction
