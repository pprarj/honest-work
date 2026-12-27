; Copyright (C) 2026 Awrawra
; SPDX-License-Identifier: GPL-3.0-only
; This file is part of Honest Work - Workers of Skyrim, free software under the
; GNU General Public License, version 3. See the LICENSE file at the repository root.

ScriptName WOSK_Stump Hidden

; Fase 35 etapa 10 (D319): the firewood contract is cut at the nearest chopping block (the vanilla
; furniture WoodChoppingBlock) instead of the far sawmill. Global helpers only; the contract keeps
; its source (the sawmill, for the veins and the price) and swaps its destination for the block.

; The base form of the block, Skyrim.esm 0x0007022E (EditorID WoodChoppingBlock, keyword
; FurnitureWoodChoppingBlock), read from the record, not from memory.
Form Function BlockBase() global
    return Game.GetFormFromFile(0x0007022E, "Skyrim.esm")
EndFunction

; A placed block of Whiterun (WhiterunWorld) the search falls back to when nothing near the home is
; loaded: 0x00016D05 (cell WhiterunPlainsDistrict04) and 0x000CDD7A (the block of the Plains
; District house); both read from the REFR records, base WoodChoppingBlock. 0 ends the list.
Int Function Candidate(Int aiIndex) global
    if aiIndex == 0
        return 0x00016D05
    elseIf aiIndex == 1
        return 0x000CDD7A
    endIf
    return 0
EndFunction

; Fase 35 etapa 11 (D320): the block is chosen by the distance from the OUTSIDE of the worker's
; house, read from data (PapyrusUtil JSON, SKSE/Plugins/StorageUtilData/HonestWork/stumps.json):
; one door anchor per house and a list of blocks with their world position. Same world only:
; positions of two worldspaces do not compare. Nothing here needs a cell to be loaded.
string Function DataFile() global
    return "HonestWork/stumps.json"
EndFunction

; Firewood uses distance by default, including saves with the legacy switch set to zero.
Bool Function Enabled() global
    return true
EndFunction

; Fase 35 etapa 12 (D321, V107): the file is typed ("float", "stringList", ... sections, keys in lower
; case) because the JsonUtil reads by type; a key it does not find used to fall to the default in
; silence. Now the miss is logged, once per read.
Float Function Param(string asKey, Float afDefault) global
    Float miss = -987654.0
    Float v = JsonUtil.GetFloatValue(DataFile(), asKey, miss)
    if v == miss
        Debug.Trace("WOSK_Stump: STUMP-DADO-VAZIO key='" + asKey + "' not found in " + DataFile() + " - default " + afDefault)
        return afDefault
    endIf
    return v
EndFunction

; A marker this mod places inside the Bannered Mare: the home of a worker hired
; there and of a follower from Whiterun with no house of the player. The same
; markers as candidate_pools/00_whiterun.json with place "The Bannered Mare".
Bool Function IsMareMarker(ObjectReference akHome) global
    if !akHome
        return false
    endIf
    Int[] ids = new Int[8]
    ids[0] = 0x810
    ids[1] = 0x811
    ids[2] = 0x814
    ids[3] = 0x815
    ids[4] = 0x816
    ids[5] = 0x842
    ids[6] = 0x843
    ids[7] = 0x844
    Int i = 0
    while i < ids.Length
        if akHome == Game.GetFormFromFile(ids[i], "HonestWork.esp") as ObjectReference
            return true
        endIf
        i += 1
    endWhile
    return false
EndFunction

; The house a home marker belongs to ("breezehome", "tundra_homestead",
; "windpeak_inn", "bannered_mare"), "" for any other home.
string Function HouseOfHome(ObjectReference akHome) global
    if !akHome
        return ""
    endIf
    if IsMareMarker(akHome)
        return "bannered_mare"
    endIf
    if akHome == WOSK_ControllerScript.RegionalMarker("The Pale", 1)
        return "windpeak_inn"
    endIf
    if akHome == WOSK_PlayerHouse.HomeMarker("breezehome")
        return "breezehome"
    endIf
    if akHome == WOSK_PlayerHouse.HomeMarker("tundra_homestead")
        return "tundra_homestead"
    endIf
    return ""
EndFunction

; ASSUMPTION: without measured path lengths, allow 2.75 times the direct exterior
; distance for routing and pace, plus 9 real seconds per leg for departure/arrival.
; At TimeScale 20 this adds 3 game minutes. The observed round trip took about
; 2.76 times the direct walking estimate; neither leg is a universal house time.
; Both legs use this same fallback, clamped by the existing game-hour limits.
; Valid house/block coordinates are still required; an unresolved reference does
; not discard those coordinates. No estimate is an arrival or completion timer.
Float Function LegHours(Float afDist) global
    return _EstimateLegHours(afDist)
EndFunction

; D498: a leg of the routes of The Pale walked by the jog of the travel package of
; ours (0x867): 140 units a second in a straight line, measured on the road, plus
; 30 real seconds of departure and arrival, at the player's TimeScale. An
; estimate; nothing closes a leg she is still walking in a loaded area.
Float Function LongLegHours(Float afDist) global
    Float ts = 20.0
    GlobalVariable tsVar = Game.GetFormFromFile(0x0000003A, "Skyrim.esm") as GlobalVariable
    if tsVar && tsVar.GetValue() >= 1.0
        ts = tsVar.GetValue()
    endIf
    Float hours = (afDist / 140.0 + 30.0) * ts / 3600.0
    Debug.Trace("WOSK_Stump: PALE-LEG distanceUnits=" + afDist + " speedUnitsPerRealSecond=140 accessRealSeconds=30 timeScale=" + ts + " gameHours=" + hours)
    return hours
EndFunction

Float Function _EstimateLegHours(Float afDist) global
    Float speed = Param("walkunitspersecond", 150.0)
    if speed < 10.0
        speed = 10.0
    endIf
    Float ts = 20.0
    GlobalVariable tsVar = Game.GetFormFromFile(0x0000003A, "Skyrim.esm") as GlobalVariable
    if tsVar && tsVar.GetValue() >= 1.0
        ts = tsVar.GetValue()
    endIf
    Float routeFactor = 2.75
    Float accessSeconds = 9.0
    Float hours = (afDist * routeFactor / speed + accessSeconds) * ts / 3600.0
    Float lo = Param("minleghours", 0.1)
    Float hi = Param("maxleghours", 3.0)
    if hours < lo
        hours = lo
    endIf
    if hours > hi
        hours = hi
    endIf
    Debug.Trace("WOSK_Stump: STUMP-LEG distanceUnits=" + afDist + " speedUnitsPerRealSecond=" + speed + " routeFactor=" + routeFactor + " accessRealSeconds=" + accessSeconds + " basis=direct_distance_fallback timeScale=" + ts + " minHours=" + lo + " maxHours=" + hi + " gameHours=" + hours)
    return hours
EndFunction

; Select from the exterior door coordinates without resolving any candidate reference.
; The return value is the winning row, or -1. The distance belongs to that row even if it cannot resolve.
; TODO-VERIFY: 0876E1 (Skyrim.esm) - Windpeak Inn chopping block reference read offline; not yet confirmed in game.
Int Function SelectBlock(ObjectReference akHome, Float[] afDistance) global
    string file = DataFile()
    string house = HouseOfHome(akHome)
    string space = AnchorSpace(akHome)
    Float[] anchor = AnchorCoordinates(akHome)
    if space == "" || anchor[2] != 1.0
        Debug.Trace("WOSK_Stump: STUMP-DADO-VAZIO home=" + akHome + " result=no_valid_anchor")
        return -1
    endIf
    Float ax = anchor[0]
    Float ay = anchor[1]
    Debug.Trace("WOSK_Stump: STUMP-ANCHOR house=" + house + " home=" + akHome + " world=" + space + " x=" + ax + " y=" + ay)
    Int n = JsonUtil.IntListCount(file, "stumpformid")
    if space == "" || JsonUtil.StringListCount(file, "stumpspace") != n || JsonUtil.StringListCount(file, "stumplabel") != n || JsonUtil.FloatListCount(file, "stumpx") != n || JsonUtil.FloatListCount(file, "stumpy") != n
        Debug.Trace("WOSK_Stump: STUMP-PICK house=" + house + " result=incomplete_candidates")
        return -1
    endIf

    Int best = -1
    Float bestD = 0.0
    Int i = 0
    while i < n
        if JsonUtil.StringListGet(file, "stumpspace", i) == space && (house != "windpeak_inn" || JsonUtil.IntListGet(file, "stumpformid", i) == 0x0876E1)
            Float x = JsonUtil.FloatListGet(file, "stumpx", i)
            Float y = JsonUtil.FloatListGet(file, "stumpy", i)
            Float dx = x - ax
            Float dy = y - ay
            Float d = Math.sqrt(dx * dx + dy * dy)
            Debug.Trace("WOSK_Stump: STUMP-CANDIDATE house=" + house + " world=" + space + " block=" + JsonUtil.StringListGet(file, "stumplabel", i) + " x=" + x + " y=" + y + " dist2D=" + d)
            if best < 0 || d < bestD
                best = i
                bestD = d
            endIf
        endIf
        i += 1
    endWhile
    if best < 0
        Debug.Trace("WOSK_Stump: STUMP-PICK house=" + house + " world=" + space + " result=no_candidate")
        return -1
    endIf

    afDistance[0] = bestD
    Debug.Trace("WOSK_Stump: STUMP-PICK house=" + house + " world=" + space + " chosen=" + JsonUtil.StringListGet(file, "stumplabel", best) + " dist2D=" + bestD)
    return best
EndFunction

; Validate the parallel catalog before resolving a row. BlockProblem additionally
; checks the real reference, base, world and XY. The first distance choice stays
; unchanged; only the explicit acquisition recovery can select another row.
string Function ChoiceProblem(Int aiChoice) global
    string file = DataFile()
    Int n = JsonUtil.IntListCount(file, "stumpformid")
    if aiChoice < 0 || aiChoice >= n
        return "no_selection"
    endIf
    if JsonUtil.StringListCount(file, "stumpspace") != n || JsonUtil.StringListCount(file, "stumplabel") != n || JsonUtil.FloatListCount(file, "stumpx") != n || JsonUtil.FloatListCount(file, "stumpy") != n
        return "incomplete_candidates"
    endIf
    if JsonUtil.IntListGet(file, "stumpformid", aiChoice) <= 0 || JsonUtil.StringListGet(file, "stumplabel", aiChoice) == "" || JsonUtil.StringListGet(file, "stumpspace", aiChoice) == ""
        return "invalid_candidate"
    endIf
    ; Every selected row is also checked by BlockProblem against the actual
    ; reference, base, world and XY before it can acquire furniture.
    return ""
EndFunction

; TODO-VERIFY: 0876E1, 0A91BF (Skyrim.esm) - chopping block reference and snowy base read offline; not yet confirmed in game.
string Function BlockProblem(Int aiChoice) global
    string problem = ChoiceProblem(aiChoice)
    if problem != ""
        return problem
    endIf
    Form picked = Game.GetFormFromFile(JsonUtil.IntListGet(DataFile(), "stumpformid", aiChoice), "Skyrim.esm")
    if !picked
        return "temporary_unavailable"
    endIf
    ObjectReference blockRef = picked as ObjectReference
    if !blockRef
        return "not_a_reference"
    endIf
    if blockRef.IsDeleted() || blockRef.IsDisabled()
        return "disabled_or_deleted"
    endIf
    if !BlockBase()
        return "block_base_unavailable"
    endIf
    if blockRef.GetBaseObject() != BlockBase() && !(JsonUtil.IntListGet(DataFile(), "stumpformid", aiChoice) == 0x0876E1 && blockRef.GetBaseObject() == Game.GetFormFromFile(0x0A91BF, "Skyrim.esm"))
        return "wrong_base"
    endIf
    WorldSpace expected = PO3_SKSEFunctions.GetFormFromEditorID(JsonUtil.StringListGet(DataFile(), "stumpspace", aiChoice)) as WorldSpace
    if !expected || blockRef.GetWorldSpace() != expected
        return "wrong_world"
    endIf
    ; F40 etapa 17 (D461): a later plugin may nudge the same block (a landscape
    ; overhaul moved 0876E1 by about 118 units). Within MOVED_BLOCK_TOLERANCE in the
    ; same world it is the same block; past it the data no longer describes it.
    Float dx = blockRef.GetPositionX() - JsonUtil.FloatListGet(DataFile(), "stumpx", aiChoice)
    Float dy = blockRef.GetPositionY() - JsonUtil.FloatListGet(DataFile(), "stumpy", aiChoice)
    Float offset = Math.sqrt(dx * dx + dy * dy)
    if offset > MovedBlockTolerance()
        return "moved_destination"
    endIf
    if offset > 1.0
        Debug.Trace("WOSK_Stump: STUMP-MOVED-ACCEPTED chosen=" + JsonUtil.StringListGet(DataFile(), "stumplabel", aiChoice) + " offset=" + offset + " tolerance=" + MovedBlockTolerance())
    endIf
    return ""
EndFunction

; ASSUMPTION: 256 units (about 3.6 m) keeps a nudged block and refuses a
; different one; a block is never placed that close to another of its kind here.
Float Function MovedBlockTolerance() global
    return 256.0
EndFunction

ObjectReference Function ResolveBlock(Int aiChoice, Bool abTrace = true) global
    string problem = BlockProblem(aiChoice)
    ObjectReference blockRef = None
    if problem == ""
        blockRef = Game.GetFormFromFile(JsonUtil.IntListGet(DataFile(), "stumpformid", aiChoice), "Skyrim.esm") as ObjectReference
    endIf
    if abTrace
        string attached = "unknown"
        Cell destinationCell = None
        if blockRef
            destinationCell = blockRef.GetParentCell()
            if destinationCell
                attached = (destinationCell.IsAttached() as Int) as String
            endIf
        endIf
        string label = ""
        if aiChoice >= 0 && aiChoice < JsonUtil.IntListCount(DataFile(), "stumpformid")
            label = JsonUtil.StringListGet(DataFile(), "stumplabel", aiChoice)
        endIf
        Debug.Trace("WOSK_Stump: STUMP-RESOLVE build=F37E3 chosen=" + label + " ref=" + blockRef + " reason=" + problem + " cell=" + destinationCell + " cellAttached=" + attached + " replacement=none")
    endIf
    return blockRef
EndFunction

; Find the real exterior side of a home door and cross-check it against the door
; anchor. No invented world or Z coordinate is used to cross the interior boundary.
; TODO-VERIFY: 017636, 013D41 (Skyrim.esm) - Windpeak Inn door pair read offline; not yet confirmed in game.
ObjectReference Function ExteriorOfHome(ObjectReference akHome) global
    if !akHome
        return None
    endIf
    if HouseOfHome(akHome) == "windpeak_inn"
        ObjectReference outside = Game.GetFormFromFile(0x017636, "Skyrim.esm") as ObjectReference
        ObjectReference insideDoor = Game.GetFormFromFile(0x013D41, "Skyrim.esm") as ObjectReference
        if outside && insideDoor && PO3_SKSEFunctions.GetDoorDestination(outside) == insideDoor && PO3_SKSEFunctions.GetDoorDestination(insideDoor) == outside && insideDoor.GetParentCell() == akHome.GetParentCell()
            return outside
        endIf
        return None
    endIf
    if IsHallHome(akHome)
        return HallExterior(akHome)
    endIf
    string file = DataFile()
    Int a = JsonUtil.StringListFind(file, "anchorhouse", HouseOfHome(akHome))
    if a < 0
        return None
    endIf
    WorldSpace expected = PO3_SKSEFunctions.GetFormFromEditorID(JsonUtil.StringListGet(file, "anchorspace", a)) as WorldSpace
    if !expected
        return None
    endIf
    ObjectReference[] doors = PO3_SKSEFunctions.FindAllReferencesOfFormType(akHome, 29, 4000.0)
    Int i = 0
    while i < doors.Length
        ObjectReference other = None
        if doors[i] && PO3_SKSEFunctions.IsLoadDoor(doors[i])
            other = PO3_SKSEFunctions.GetDoorDestination(doors[i])
        endIf
        if other && other.GetWorldSpace() == expected
            Float dx = other.GetPositionX() - JsonUtil.FloatListGet(file, "anchorx", a)
            Float dy = other.GetPositionY() - JsonUtil.FloatListGet(file, "anchory", a)
            if Math.sqrt(dx * dx + dy * dy) < 256.0
                return other
            endIf
        endIf
        i += 1
    endWhile
    return None
EndFunction

; A persistent, invisible route proxy carries the package toward the reviewed XY while
; the temporary furniture is unavailable. Arrival at this proxy NEVER starts cutting.
ObjectReference Function TravelProxy(ObjectReference akHome, Int aiChoice) global
    ObjectReference outside = ExteriorOfHome(akHome)
    if !outside || ChoiceProblem(aiChoice) != ""
        return None
    endIf
    ObjectReference proxy = akHome.PlaceAtMe(akHome.GetBaseObject(), 1, true, false)
    if !proxy
        return None
    endIf
    Float x = JsonUtil.FloatListGet(DataFile(), "stumpx", aiChoice)
    Float y = JsonUtil.FloatListGet(DataFile(), "stumpy", aiChoice)
    ; ASSUMPTION: the exterior door's height seeds the navmesh lookup; its result
    ; must be observed in game. The actual block remains the only arrival authority.
    proxy.MoveTo(outside, x - outside.GetPositionX(), y - outside.GetPositionY(), 0.0, false)
    PO3_SKSEFunctions.MoveToNearestNavmeshLocation(proxy)
    Float dx = proxy.GetPositionX() - x
    Float dy = proxy.GetPositionY() - y
    Debug.Trace("WOSK_Stump: STUMP-PROXY chosen=" + JsonUtil.StringListGet(DataFile(), "stumplabel", aiChoice) + " outside=" + outside + " ref=" + proxy + " x=" + proxy.GetPositionX() + " y=" + proxy.GetPositionY() + " z=" + proxy.GetPositionZ() + " cell=" + proxy.GetParentCell())
    if proxy.GetWorldSpace() != outside.GetWorldSpace() || Math.sqrt(dx * dx + dy * dy) > 400.0
        proxy.Delete()
        return None
    endIf
    return proxy
EndFunction

Float[] Function Estimate(ObjectReference akHome, Float afMultiplier) global
    Float[] result = new Float[5]
    Float[] distance = new Float[1]
    Int choice = SelectBlock(akHome, distance)
    result[0] = choice as Float
    if choice < 0
        return result
    endIf
    if afMultiplier <= 0.0 || afMultiplier > 1.0
        afMultiplier = 1.0
    endIf
    result[1] = distance[0]
    result[2] = LegHours(distance[0])
    result[3] = Param("workhours", 1.0) * afMultiplier
    if result[3] <= 0.0
        Debug.Trace("WOSK_Stump: STUMP-ESTIMATE invalid_workhours - refused")
        result[0] = -1.0
        return result
    endIf
    result[4] = result[2] * 2.0 + result[3]
    Debug.Trace("WOSK_Stump: STUMP-ESTIMATE unit=game_hours dist2D=" + result[1] + " legOut=" + result[2] + " work=" + result[3] + " legBack=" + result[2] + " total=" + result[4])
    return result
EndFunction

ObjectReference Function Pick(Actor akWorker, ObjectReference akHome) global
    StorageUtil.UnsetFloatValue(akWorker, "WOSK_StumpDist")
    Float[] distance = new Float[1]
    Int choice = SelectBlock(akHome, distance)
    if choice < 0
        return None
    endIf
    StorageUtil.SetFloatValue(akWorker, "WOSK_StumpDist", distance[0])
    return ResolveBlock(choice)
EndFunction

; Diagnostic at issue time with stump travel disabled. No contract state is written here.
Function ProbeSelection(ObjectReference akHome) global
    Debug.Trace("WOSK_Stump: STUMP-PROBE home=" + akHome + " playerCell=" + Game.GetPlayer().GetParentCell() + " travel=off")
    Float[] distance = new Float[1]
    Int choice = SelectBlock(akHome, distance)
    if choice >= 0
        ResolveBlock(choice)
    endIf
EndFunction

; The block's reference: from the nearest one the engine finds around the home (loaded cells), else
; the nearest placed one of the list, else None. The worker's position decides when he stands
; outdoors; indoors the first candidate (the one nearest to the city gate) stands for the home.
ObjectReference Function Nearest(Actor akWorker, ObjectReference akHome) global
    Form base = BlockBase()
    if !base
        Debug.Trace("WOSK_Stump: STUMP-BUSCA the base form does not resolve")
        return None
    endIf
    ObjectReference found = None
    if akHome && akHome.Is3DLoaded()
        found = Game.FindClosestReferenceOfTypeFromRef(base, akHome, 6000.0)
    endIf
    if !found && akWorker && akWorker.Is3DLoaded() && !akWorker.IsInInterior()
        found = Game.FindClosestReferenceOfTypeFromRef(base, akWorker, 6000.0)
    endIf
    if found
        Debug.Trace("WOSK_Stump: STUMP-BUSCA found by the engine around the home/worker: " + found)
        return found
    endIf
    Bool outdoors = akWorker && !akWorker.IsInInterior()
    ObjectReference best = None
    Float bestDist = 0.0
    Int i = 0
    while Candidate(i) != 0
        ObjectReference c = Game.GetFormFromFile(Candidate(i), "Skyrim.esm") as ObjectReference
        if c && c.GetBaseObject() == base
            Float d = 0.0
            if outdoors && akWorker.GetWorldSpace() == c.GetWorldSpace()
                d = akWorker.GetDistance(c)
            endIf
            if !best || (outdoors && d > 0.0 && d < bestDist)
                best = c
                bestDist = d
            endIf
        endIf
        i += 1
    endwhile
    Debug.Trace("WOSK_Stump: STUMP-BUSCA from the list: " + best + " dist=" + (bestDist as Int) + " outdoors=" + outdoors as Int)
    return best
EndFunction

; Fase 35 etapa 12 (D321): the firewood legs are ALWAYS computed. The distance Pick measured from the
; door anchor when there is one; otherwise from the real position, in the same world as the block:
; the house marker, else the worker. No usable position (another world, an unloaded cell): the data's
; defaultdistance, traced. Never the old thirds of the task length.
Float Function DistanceFor(Actor akWorker, ObjectReference akHome, ObjectReference akBlock, Float afPicked) global
    if afPicked > 0.0
        return afPicked
    endIf
    Float d = 0.0
    string from = "none"
    if akBlock
        WorldSpace ws = akBlock.GetWorldSpace()
        if akHome && ws && akHome.GetWorldSpace() == ws
            d = akHome.GetDistance(akBlock)
            from = "home marker"
        endIf
        if d <= 0.0 && akWorker && ws && akWorker.GetWorldSpace() == ws
            d = akWorker.GetDistance(akBlock)
            from = "worker"
        endIf
        if d <= 0.0 && akHome && akHome.GetParentCell() && akHome.GetParentCell() == akBlock.GetParentCell()
            d = akHome.GetDistance(akBlock)
            from = "same cell"
        endIf
    endIf
    if d <= 0.0
        d = Param("defaultdistance", 3000.0)
        from = "default (no position that compares)"
    endIf
    Debug.Trace("WOSK_Stump: STUMP-DIST no door anchor - distance " + (d as Int) + " from " + from)
    return d
EndFunction

; Fase 35 etapa 12 (D321, V107 "Activate does not put him on the block"): the cut is a PACK of ours,
; WOSK_Package_ChopAtBlock (HonestWork.esp 0x853), Sandbox template, radius 200 around the actor's
; LinkCustom02 reference, special furniture allowed - the cook's package aimed at the block instead
; of the pot. Vanilla precedent: HalfmoonMillHertChoppingSandbox7x11 (0x00083D8F).
Package Function ChopPackage() global
    return Game.GetFormFromFile(0x00000853, "HonestWork.esp") as Package
EndFunction

; Apply the linked chop package once. The caller owns observation, retries and
; work-clock confirmation; no latent diagnostic can outlive this application.
; A request is not a grant. The native journal serializes reference/worker/
; ticket and marshals ownership writes to the game thread. An applying consumer
; pins the ticket across its package/link calls, including cancellation in flight.
; TODO-VERIFY: 000235E2 (Skyrim.esm) - package read offline; not yet confirmed in game.
Function Use(Actor akWorker, ObjectReference akBlock) global
    if !akWorker || !akBlock
        return
    endIf
    if StorageUtil.GetStringValue(akWorker, "WOSK_TaskId", "") != "labor_firewood" || StorageUtil.GetStringValue(akWorker, "WOSK_Contract", "IDLE") != "WORKING" || StorageUtil.GetIntValue(akWorker, "WOSK_ContractStump", 0) != 1 || StorageUtil.GetFormValue(akWorker, "WOSK_ContractDestination", None) != akBlock || akWorker.IsDead()
        return
    endIf
    Package pack = ChopPackage()
    if !pack
        return
    endIf
    Int permit = WOSK_Native.RequestChopPermit(akWorker, akBlock)
    if permit <= 0 || !WOSK_Native.BeginChopApply(permit)
        return
    endIf
    ; F40: keep travel until the native grant is pinned. An unloaded target
    ; or a pending/refused request must not release the worker to his home AI.
    ActorUtil.RemovePackageOverride(akWorker, Game.GetFormFromFile(0x000235E2, "Skyrim.esm") as Package)
    Package routeWalk = Game.GetFormFromFile(0x00000867, "HonestWork.esp") as Package
    if routeWalk
        ActorUtil.RemovePackageOverride(akWorker, routeWalk)
    endIf
    StorageUtil.SetFormValue(akWorker, "WOSK_CutLinked", akBlock)
    WOSK_Native.SetLinkedRef(akWorker, akBlock, Game.GetFormFromFile(0x0005D5E7, "Skyrim.esm") as Keyword)
    ActorUtil.RemovePackageOverride(akWorker, pack)
    ActorUtil.AddPackageOverride(akWorker, pack, 30, 0)
    akWorker.EvaluatePackage()
    if !WOSK_Native.EndChopApply(permit)
        ; Cancellation cannot restore or grant to anybody else before this
        ; writer removes its last effects and acknowledges the pinned ticket.
        _CleanupUse(akWorker)
        WOSK_Native.AckChopCleanup(permit)
    endIf
    Debug.Trace("WOSK_Stump: STUMP-USO build=F37E15 ticket=" + permit + " worker=" + akWorker + " block=" + akBlock + " package=" + akWorker.GetCurrentPackage())
EndFunction

Function StopUse(Actor akWorker) global
    if !akWorker
        return
    endIf
    Int expected = WOSK_Native.CurrentChopPermit(akWorker)
    Int cleanup = WOSK_Native.StopChopPermit(akWorker, expected)
    if cleanup <= 0
        return
    endIf
    _CleanupUse(akWorker)
    WOSK_Native.AckChopCleanup(cleanup)
EndFunction

; Caller must own the cleanup pin; no unguarded package/link removal is allowed.
Function _CleanupUse(Actor akWorker) global
    Package pack = ChopPackage()
    if pack
        ActorUtil.RemovePackageOverride(akWorker, pack)
    endIf
    ObjectReference owned = StorageUtil.GetFormValue(akWorker, "WOSK_CutLinked", None) as ObjectReference
    Keyword link = Game.GetFormFromFile(0x0005D5E7, "Skyrim.esm") as Keyword
    if owned && akWorker.GetLinkedRef(link) == owned
        WOSK_Native.SetLinkedRef(akWorker, None, link)
    endIf
    StorageUtil.UnsetFormValue(akWorker, "WOSK_CutLinked")
EndFunction

; Superseded in F37E15: package/link writes need an exclusive native ticket.
; Function Use(Actor akWorker, ObjectReference akBlock) global
;     if !akWorker || !akBlock
;         return
;     endIf
;     Package pack = ChopPackage()
;     if !pack
;         Debug.Trace("WOSK_Stump: STUMP-USO chop package unavailable")
;         return
;     endIf
;     ; No latent probe can resume after cancellation or a destination switch.
;     StorageUtil.SetFormValue(akWorker, "WOSK_CutLinked", akBlock)
;     WOSK_Native.SetLinkedRef(akWorker, akBlock, Game.GetFormFromFile(0x0005D5E7, "Skyrim.esm") as Keyword)
;     ActorUtil.RemovePackageOverride(akWorker, pack)
;     ActorUtil.AddPackageOverride(akWorker, pack, 30, 0)
;     akWorker.EvaluatePackage()
;     Debug.Trace("WOSK_Stump: STUMP-USO build=F37E11 worker=" + akWorker + " block=" + akBlock + " package=" + akWorker.GetCurrentPackage())
; EndFunction
;
; ; The end of the work: the package goes off (safe when it was never on).
; Function StopUse(Actor akWorker) global
;     if !akWorker
;         return
;     endIf
;     Package pack = ChopPackage()
;     if pack
;         ActorUtil.RemovePackageOverride(akWorker, pack)
;     endIf
;     ObjectReference owned = StorageUtil.GetFormValue(akWorker, "WOSK_CutLinked", None) as ObjectReference
;     Keyword link = Game.GetFormFromFile(0x0005D5E7, "Skyrim.esm") as Keyword
;     if owned && akWorker.GetLinkedRef(link) == owned
;         WOSK_Native.SetLinkedRef(akWorker, None, link)
;     endIf
;     StorageUtil.UnsetFormValue(akWorker, "WOSK_CutLinked")
; EndFunction
;

; Legacy 1.1 issue path, superseded by the default distance route in F37E2.
; ; Fase 35 etapa 13 (D322, V109): the whole block flow (Pick, legs by distance, wait, cut, home tick) is
; ; off unless "stumpenabled" is 1.0 in the data file. Off (the default, also when the key is missing):
; ; firewood is fixed hours by the clock and closes at the end of them wherever the worker is.
; Bool Function Enabled() global
;     return JsonUtil.GetFloatValue(DataFile(), "stumpenabled", 0.0) >= 0.5
; EndFunction
;

; Superseded in F37E3: missing runtime form used to make a valid route unissuable.
; ; Resolve only the chosen row. A missing reference cannot tell us whether its cell is attached.
; ObjectReference Function ResolveBlock(Int aiChoice) global
;     string file = DataFile()
;     string label = JsonUtil.StringListGet(file, "stumplabel", aiChoice)
;     Form picked = Game.GetFormFromFile(JsonUtil.IntListGet(file, "stumpformid", aiChoice), "Skyrim.esm")
;     ObjectReference blockRef = picked as ObjectReference
;     string reason = ""
;     if !picked
;         reason = "form_unavailable"
;     elseIf !blockRef
;         reason = "not_a_reference"
;     else
;         Form base = BlockBase()
;         if !base
;             reason = "block_base_unavailable"
;         elseIf blockRef.GetBaseObject() != base
;             reason = "wrong_base"
;         endIf
;     endIf
;
;     string attached = "unknown"
;     string loaded3D = "unknown"
;     Cell destinationCell = None
;     if blockRef
;         destinationCell = blockRef.GetParentCell()
;         loaded3D = (blockRef.Is3DLoaded() as Int) as String
;         if destinationCell
;             attached = (destinationCell.IsAttached() as Int) as String
;         endIf
;     endIf
;     if reason != ""
;         Debug.Trace("WOSK_Stump: STUMP-RESOLVE chosen=" + label + " result=unresolved reason=" + reason + " cell=" + destinationCell + " cellAttached=" + attached + " loaded3D=" + loaded3D + " replacement=none")
;         return None
;     endIf
;
;     Debug.Trace("WOSK_Stump: STUMP-RESOLVE chosen=" + label + " result=resolved ref=" + blockRef + " cell=" + destinationCell + " cellAttached=" + attached + " loaded3D=" + loaded3D)
;     return blockRef
; EndFunction
;

; The legacy Estimate/LegHours surface above is retained for compatibility.
; New emissions use catalog work and separate route distances. No calibration
; is inferred from a single observed route. Direct XY travel is only a rough
; geometric estimate at the existing configured pace; no path length is known.
Float[] Function EstimateRoute(ObjectReference akOrigin, ObjectReference akHome, Float afWork) global
    Float[] result = new Float[7]
    Float[] distance = new Float[1]
    Int choice = SelectBlock(akHome, distance)
    result[0] = choice as Float
    result[2] = -1.0
    result[3] = afWork
    result[5] = -1.0
    if choice < 0 || afWork <= 0.0
        result[0] = -1.0
        return result
    endIf
    Float outDistance = -1.0
    string outBasis = "origin"
    string file = DataFile()
    WorldSpace routeSpace = PO3_SKSEFunctions.GetFormFromEditorID(JsonUtil.StringListGet(file, "stumpspace", choice)) as WorldSpace
    if akOrigin && routeSpace && akOrigin.GetWorldSpace() == routeSpace
        Float dx = akOrigin.GetPositionX() - JsonUtil.FloatListGet(file, "stumpx", choice)
        Float dy = akOrigin.GetPositionY() - JsonUtil.FloatListGet(file, "stumpy", choice)
        outDistance = Math.sqrt(dx * dx + dy * dy)
    else
        ; F40 etapa 15 (D454): from anywhere else (the home's cell, or an
        ; interior that is not it) the way out is taken as the way back: the
        ; reviewed home-door anchor to the block. A leg left out of the promise
        ; was an hour the player was not told about.
        outDistance = distance[0]
        outBasis = "home_anchor"
    endIf
    result[1] = outDistance
    result[6] = distance[0]
    ; F40 etapa 15 (D454): both legs by LegHours, the method of every exterior
    ; route (D444): route factor over the direct line, the door and loading
    ; seconds, the min/max leg hours. Each leg is the clock budget of that leg.
    result[2] = LegHours(outDistance)
    result[5] = LegHours(distance[0])
    result[4] = afWork + result[2] + result[5]
    Debug.Trace("WOSK-TIME estimate route=firewood basis=" + outBasis + " method=LegHours unit=game_hours origin=" + akOrigin + " return=" + akHome + " outDistance=" + result[1] + " backDistance=" + result[6] + " out=" + result[2] + " work=" + result[3] + " back=" + result[5] + " total=" + result[4])
    return result
EndFunction


; Same home-distance ordering as the initial choice; tried form IDs survive loads.
; -2 means the nearest untried row is unresolved, not proven invalid/exhausted.
; TODO-VERIFY: 0876E1 (Skyrim.esm) - Windpeak Inn chopping block reference read offline; not yet confirmed in game.
Int Function NextBlock(Actor akWorker, ObjectReference akHome) global
    string file = DataFile()
    string space = AnchorSpace(akHome)
    Float[] anchor = AnchorCoordinates(akHome)
    if space == "" || anchor[2] != 1.0
        return -1
    endIf
    Float ax = anchor[0]
    Float ay = anchor[1]
    Int best = -1
    Float bestD = 0.0
    Int i = 0
    while i < JsonUtil.IntListCount(file, "stumpformid")
        Int fid = JsonUtil.IntListGet(file, "stumpformid", i)
        if JsonUtil.StringListGet(file, "stumpspace", i) == space && (HouseOfHome(akHome) != "windpeak_inn" || fid == 0x0876E1) && StorageUtil.IntListFind(akWorker, "WOSK_CutTried", fid) < 0
            string problem = BlockProblem(i)
            if problem == "" || problem == "temporary_unavailable"
                Float dx = JsonUtil.FloatListGet(file, "stumpx", i) - ax
                Float dy = JsonUtil.FloatListGet(file, "stumpy", i) - ay
                Float d = Math.sqrt(dx * dx + dy * dy)
                if best < 0 || d < bestD
                    best = i
                    bestD = d
                endIf
            endIf
        endIf
        i += 1
    endWhile
    if best >= 0 && BlockProblem(best) == "temporary_unavailable"
        return -2
    endIf
    return best
EndFunction

; Re-estimate only the new physical legs. Price, source reservation and work
; budget belong to the issued contract and are never recalculated here.
Float[] Function RecoveryLegs(Actor akWorker, ObjectReference akHome, Int aiChoice) global
    Float[] result = new Float[2]
    result[0] = -1.0
    result[1] = -1.0
    string file = DataFile()
    Float[] anchor = AnchorCoordinates(akHome)
    string space = AnchorSpace(akHome)
    if anchor[2] != 1.0 || space == "" || ChoiceProblem(aiChoice) != ""
        return result
    endIf
    if JsonUtil.StringListGet(file, "stumpspace", aiChoice) != space
        return result
    endIf
    GlobalVariable ts = Game.GetFormFromFile(0x0000003A, "Skyrim.esm") as GlobalVariable
    if !ts
        return result
    endIf
    Float speed = Param("walkunitspersecond", 150.0)
    Float bx = JsonUtil.FloatListGet(file, "stumpx", aiChoice)
    Float by = JsonUtil.FloatListGet(file, "stumpy", aiChoice)
    Float dx = bx - anchor[0]
    Float dy = by - anchor[1]
    result[1] = WOSK_WorkerState.TravelHours(Math.sqrt(dx * dx + dy * dy), speed, ts.GetValue())
    WorldSpace expected = PO3_SKSEFunctions.GetFormFromEditorID(space) as WorldSpace
    if expected && akWorker.GetWorldSpace() == expected
        dx = bx - akWorker.GetPositionX()
        dy = by - akWorker.GetPositionY()
        result[0] = WOSK_WorkerState.TravelHours(Math.sqrt(dx * dx + dy * dy), speed, ts.GetValue())
    endIf
    return result
EndFunction


; Superseded by bounded acquisition recovery, F37E11.
; string Function ChoiceProblem(Int aiChoice) global
;     string file = DataFile()
;     if aiChoice < 0 || aiChoice >= JsonUtil.IntListCount(file, "stumpformid")
;         return "no_selection"
;     endIf
;     Int fid = JsonUtil.IntListGet(file, "stumpformid", aiChoice)
;     string label = JsonUtil.StringListGet(file, "stumplabel", aiChoice)
;     string space = JsonUtil.StringListGet(file, "stumpspace", aiChoice)
;     Float x = JsonUtil.FloatListGet(file, "stumpx", aiChoice)
;     Float y = JsonUtil.FloatListGet(file, "stumpy", aiChoice)
;     if fid == 0x000CDD7A && label == "Skyrim.esm|0x000CDD7A" && space == "WhiterunWorld" && Math.abs(x - 23483.504) < 1.0 && Math.abs(y + 8305.269) < 1.0
;         return ""
;     endIf
;     if fid == 0x000FE2AF && label == "Skyrim.esm|0x000FE2AF" && space == "Tamriel" && Math.abs(x - 34393.953) < 1.0 && Math.abs(y + 5438.2686) < 1.0
;         return ""
;     endIf
;     return "unreviewed_destination"
; EndFunction

; Superseded by bounded acquisition recovery, F37E11.
; Function Use(Actor akWorker, ObjectReference akBlock) global
;     if !akWorker || !akBlock
;         return
;     endIf
;     Package pack = ChopPackage()
;     if !pack
;         Debug.Trace("WOSK_Stump: STUMP-USO the chop package does not resolve (HonestWork.esp 0x853) - nothing to do")
;         return
;     endIf
;     WOSK_Native.SetLinkedRef(akWorker, akBlock, Game.GetFormFromFile(0x0005D5E7, "Skyrim.esm") as Keyword)
;     ActorUtil.RemovePackageOverride(akWorker, pack)
;     ActorUtil.AddPackageOverride(akWorker, pack, 30, 0)
;     akWorker.EvaluatePackage()
;     Utility.Wait(2.0)
;     if StorageUtil.GetIntValue(akWorker, "WOSK_RouteClockVersion", 0) == 1 && akWorker.GetFurnitureReference() == akBlock && akWorker.GetCurrentPackage() == pack
;         WOSK_WorkerState.RouteMark(akWorker, "WORKING")
;         StorageUtil.SetFloatValue(akWorker, "WOSK_StumpWorkStart", StorageUtil.GetFloatValue(akWorker, "WOSK_RouteStart_WORKING", -1.0))
;         WOSK_PanelBridgeScript.PushPanelState()
;     endIf
;     Debug.Trace("WOSK_Stump: STUMP-USO worker=" + akWorker + " block=" + akBlock + " inUse=" + akBlock.IsFurnitureInUse() as Int + " dist=" + (akWorker.GetDistance(akBlock) as Int) + " package=" + akWorker.GetCurrentPackage() + " ours=" + (akWorker.GetCurrentPackage() == pack) as Int)
;     Utility.Wait(6.0)
;     Debug.Trace("WOSK_Stump: STUMP-USO-2 worker=" + akWorker + " inUse=" + akBlock.IsFurnitureInUse() as Int + " dist=" + (akWorker.GetDistance(akBlock) as Int) + " package=" + akWorker.GetCurrentPackage() + " ours=" + (akWorker.GetCurrentPackage() == pack) as Int)
; EndFunction

; Superseded by bounded acquisition recovery, F37E11.
; Function StopUse(Actor akWorker) global
;     Package pack = ChopPackage()
;     if akWorker && pack
;         ActorUtil.RemovePackageOverride(akWorker, pack)
;     endIf
; EndFunction

; Both sides are published Interiors1 references. No loaded-cell scan is needed.
Bool Function IsHallHome(ObjectReference akHome) global
    ; Optional leaves must guard both files before resolving either form.
    if !akHome || !Game.IsPluginInstalled("HonestWork_AoT.esp") || !Game.IsPluginInstalled("AdventurersOfTamriel_Interiors1.esp")
        return false
    endIf
    ObjectReference hall = Game.GetFormFromFile(0x80A, "HonestWork_AoT.esp") as ObjectReference
    Cell inside = Game.GetFormFromFile(0x805, "AdventurersOfTamriel_Interiors1.esp") as Cell
    return akHome && hall && inside && akHome == hall && akHome.GetParentCell() == inside
EndFunction

ObjectReference Function HallExterior(ObjectReference akHome) global
    if !IsHallHome(akHome)
        return None
    endIf
    ; TODO-VERIFY: published door pair and geometry; runtime navigation is separate.
    ObjectReference hallDoor = Game.GetFormFromFile(0x982, "AdventurersOfTamriel_Interiors1.esp") as ObjectReference
    ObjectReference outside = Game.GetFormFromFile(0x804, "AdventurersOfTamriel_Interiors1.esp") as ObjectReference
    WorldSpace expected = PO3_SKSEFunctions.GetFormFromEditorID("Tamriel") as WorldSpace
    if !hallDoor || !outside || !expected
        return None
    endIf
    if hallDoor.IsDeleted() || hallDoor.IsDisabled() || outside.IsDeleted() || outside.IsDisabled()
        return None
    endIf
    if hallDoor.GetParentCell() != akHome.GetParentCell() || outside.GetWorldSpace() != expected
        return None
    endIf
    if !PO3_SKSEFunctions.IsLoadDoor(hallDoor) || !PO3_SKSEFunctions.IsLoadDoor(outside)
        return None
    endIf
    if PO3_SKSEFunctions.GetDoorDestination(hallDoor) != outside || PO3_SKSEFunctions.GetDoorDestination(outside) != hallDoor
        return None
    endIf
    if Math.abs(hallDoor.GetPositionX() + 124.4) > 8.0 || Math.abs(hallDoor.GetPositionY() + 999.0) > 8.0 || Math.abs(hallDoor.GetPositionZ() - 158.3) > 8.0
        return None
    endIf
    if Math.abs(outside.GetPositionX() - 25974.4004) > 8.0 || Math.abs(outside.GetPositionY() + 17791.6992) > 8.0 || Math.abs(outside.GetPositionZ() + 3957.8999) > 8.0
        return None
    endIf
    return outside
EndFunction

string Function AnchorSpace(ObjectReference akHome) global
    if IsHallHome(akHome)
        if HallExterior(akHome)
            return "Tamriel"
        endIf
        return ""
    endIf
    Int a = JsonUtil.StringListFind(DataFile(), "anchorhouse", HouseOfHome(akHome))
    if a < 0
        return ""
    endIf
    return JsonUtil.StringListGet(DataFile(), "anchorspace", a)
EndFunction

; XY and a validity flag. A missing/moved reference never becomes a zero origin.
Float[] Function AnchorCoordinates(ObjectReference akHome) global
    Float[] result = new Float[3]
    if IsHallHome(akHome)
        ObjectReference outside = HallExterior(akHome)
        if outside
            result[0] = outside.GetPositionX()
            result[1] = outside.GetPositionY()
            result[2] = 1.0
        endIf
        return result
    endIf
    string file = DataFile()
    Int n = JsonUtil.StringListCount(file, "anchorhouse")
    Int a = JsonUtil.StringListFind(file, "anchorhouse", HouseOfHome(akHome))
    if a < 0 || JsonUtil.StringListCount(file, "anchorspace") != n || JsonUtil.FloatListCount(file, "anchorx") != n || JsonUtil.FloatListCount(file, "anchory") != n
        return result
    endIf
    result[0] = JsonUtil.FloatListGet(file, "anchorx", a)
    result[1] = JsonUtil.FloatListGet(file, "anchory", a)
    result[2] = 1.0
    return result
EndFunction
