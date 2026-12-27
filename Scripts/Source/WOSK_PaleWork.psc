; Copyright (C) 2026 Awrawra
; SPDX-License-Identifier: GPL-3.0-only
; This file is part of Honest Work - Workers of Skyrim, free software under the
; GNU General Public License, version 3. See the LICENSE file at the repository root.

ScriptName WOSK_PaleWork Hidden

; What a worker of The Pale is seen doing at the site (D497, D500): the fisher
; stands at the marker with a rod in her hands, the miner swings a pickaxe at
; the vein. Both are for the eye only. The clock, the batch and the veins do not
; depend on anything here, and a piece that is missing leaves the worker
; standing. Every start is made on the update of the worker's own alias; Stop
; may be called at any time and any number of times.

; ---------------------------------------------------------------------------
; Keys, on the worker
; ---------------------------------------------------------------------------

; The rod a save of the version before left standing in the world: only to be
; taken away (_StopFishing).
string Function KeyOldRod() global
    return "WOSK_FishRod"
EndFunction

; 1 since the pose was asked for, 2 once the rod was seen in her hand.
string Function KeyHeld() global
    return "WOSK_FishHeld"
EndFunction

string Function KeyPoseAt() global
    return "WOSK_FishPoseAt"
EndFunction

string Function KeyTries() global
    return "WOSK_FishTries"
EndFunction

; The space between her hands at the last look. The engine does not animate a body
; that has not been drawn yet, and there it stays the same, but for the rounding of
; a world position when somebody pushes her.
string Function KeyHands() global
    return "WOSK_FishHands"
EndFunction

; Set when the pose cannot be had at this visit: she stands until the next load
; of the save or of her 3D.
string Function KeyFishOff() global
    return "WOSK_FishOff"
EndFunction

string Function KeyStandX() global
    return "WOSK_FishStandX"
EndFunction

string Function KeyStandY() global
    return "WOSK_FishStandY"
EndFunction

string Function KeyFurniture() global
    return "WOSK_MineFurniture"
EndFunction

string Function KeyMineAt() global
    return "WOSK_MineAt"
EndFunction

string Function KeyMineSeen() global
    return "WOSK_MineSeen"
EndFunction

; Set when the pickaxe did not work out at this visit: he stands until the next
; load of the save or of his 3D.
string Function KeyMineOff() global
    return "WOSK_MineOff"
EndFunction

; A piece of furniture he was still in when the work ended (Sweep).
string Function KeyLeaving() global
    return "WOSK_MineLeaving"
EndFunction

string Function KeyLeavingAt() global
    return "WOSK_MineLeavingAt"
EndFunction

; ---------------------------------------------------------------------------
; Records
; ---------------------------------------------------------------------------

; IdleHandsBehindBack: a loop of the idle graph no other mod asks for here. While
; she is in FishingFaction, Open Animation Replacer plays our fishing clip in its
; place, and that clip hangs the rod on her hand. Without the replacer this idle is
; never played: hands behind the back with no rod is not fishing.
; TODO-VERIFY: 0B240A (Skyrim.esm) - read offline; not yet confirmed in game.
Idle Function RodPose() global
    return Game.GetFormFromFile(0x000B240A, "Skyrim.esm") as Idle
EndFunction

Faction Function FishingFaction() global
    return Game.GetFormFromFile(0x0000086D, "HonestWork.esp") as Faction
EndFunction

; The node the rod hangs under, as our mesh names it.
string Function RodNode() global
    return "WOSK_AnimObjectFishingRod"
EndFunction

; The replacer that plays our clip. Optional: -1 when it is not installed.
Int Function PoseMod() global
    return SKSE.GetPluginVersion("OpenAnimationReplacer")
EndFunction

; TODO-VERIFY: 0E4242 (Skyrim.esm) - IdleStop, read offline; not yet confirmed in game.
Idle Function StopPose() global
    return Game.GetFormFromFile(0x000E4242, "Skyrim.esm") as Idle
EndFunction

; Our copy of the vanilla marker he was sent to, without the script that pays ore
; to whoever mines: floor, table or wall, read from the marker itself.
; TODO-VERIFY: 0613A6, 0613A7, 0E2BC7 (Skyrim.esm) - pickaxe markers read offline; not yet confirmed in game.
Form Function FurnitureFor(ObjectReference akSpot) global
    if !akSpot
        return None
    endIf
    Form kind = akSpot.GetBaseObject()
    if !kind
        return None
    endIf
    if kind == Game.GetFormFromFile(0x000613A6, "Skyrim.esm")
        return Game.GetFormFromFile(0x00000868, "HonestWork.esp")
    elseIf kind == Game.GetFormFromFile(0x000613A7, "Skyrim.esm")
        return Game.GetFormFromFile(0x00000869, "HonestWork.esp")
    elseIf kind == Game.GetFormFromFile(0x000E2BC7, "Skyrim.esm")
        return Game.GetFormFromFile(0x0000086A, "HonestWork.esp")
    endIf
    return None
EndFunction

; Sits on the reference linked by LinkCustom02 and nowhere else: a sandbox could
; pick the vanilla marker standing on the same spot.
Package Function MinePackage() global
    return Game.GetFormFromFile(0x0000086B, "HonestWork.esp") as Package
EndFunction

Keyword Function _Link() global
    return Game.GetFormFromFile(0x0005D5E7, "Skyrim.esm") as Keyword
EndFunction

; ---------------------------------------------------------------------------
; Fishing
; ---------------------------------------------------------------------------

Bool Function HasRod(Actor akWorker) global
    return akWorker && StorageUtil.GetIntValue(akWorker, KeyHeld(), 0) > 0
EndFunction

; The rod is on her hand and both hands are on it. An idle of somebody else can
; leave the rod hanging from an arm at her side.
Bool Function RodInHands(Actor akWorker) global
    return NetImmerse.HasNode(akWorker, RodNode(), false) && HandSpace(akWorker) < 30.0
EndFunction

; Distance between her hands, in units.
Float Function HandSpace(Actor akWorker) global
    string r = "NPC R Hand [RHnd]"
    string l = "NPC L Hand [LHnd]"
    Float x = NetImmerse.GetNodeWorldPositionX(akWorker, r, false) - NetImmerse.GetNodeWorldPositionX(akWorker, l, false)
    Float y = NetImmerse.GetNodeWorldPositionY(akWorker, r, false) - NetImmerse.GetNodeWorldPositionY(akWorker, l, false)
    Float z = NetImmerse.GetNodeWorldPositionZ(akWorker, r, false) - NetImmerse.GetNodeWorldPositionZ(akWorker, l, false)
    return Math.Sqrt(x * x + y * y + z * z)
EndFunction

; One look at the fisher, every few seconds while the work runs. She takes the
; pose once she has stopped at the marker, facing the water.
Function FishTick(Actor akWorker, ObjectReference akSpot) global
    if !akWorker || !akSpot
        return
    endIf
    if !akWorker.Is3DLoaded() || akWorker.IsDead() || akWorker.IsInCombat()
        Stop(akWorker, "not there")
        StorageUtil.UnsetIntValue(akWorker, KeyFishOff())
        return
    endIf
    if akWorker.GetWorldSpace() != akSpot.GetWorldSpace() || akWorker.GetDistance(akSpot) > 200.0
        Stop(akWorker, "away from the marker")
        return
    endIf
    ; Only a marker with a heading faces the water. A contract issued before the
    ; fishing point was moved ends on the old one, with no rod.
    ; TODO-VERIFY: 000034 (Skyrim.esm) - XMarkerHeading, read offline; not yet confirmed in game.
    if akSpot.GetBaseObject() != Game.GetFormFromFile(0x00000034, "Skyrim.esm")
        return
    endIf
    if StorageUtil.GetIntValue(akWorker, KeyFishOff(), 0) == 1
        return
    endIf
    Float now = Utility.GetCurrentRealTime()
    Float x = akWorker.GetPositionX()
    Float y = akWorker.GetPositionY()
    Int held = StorageUtil.GetIntValue(akWorker, KeyHeld(), 0)
    ; An idle asked of a body that is not being animated is lost: with the player
    ; looking elsewhere since she arrived, it waits for her to be on the screen.
    ; Breathing moves the hands more than this even with the arms crossed; a still
    ; body only shows the rounding of its coordinates, under 0.06.
    Float hands = HandSpace(akWorker)
    Bool animated = Math.abs(hands - StorageUtil.GetFloatValue(akWorker, KeyHands(), hands)) > 0.1
    StorageUtil.SetFloatValue(akWorker, KeyHands(), hands)
    if held == 0
        ; Only once she has stopped: the same place on two looks in a row.
        Bool still = StorageUtil.HasFloatValue(akWorker, KeyStandX()) && Math.abs(x - StorageUtil.GetFloatValue(akWorker, KeyStandX(), 0.0)) < 4.0 && Math.abs(y - StorageUtil.GetFloatValue(akWorker, KeyStandY(), 0.0)) < 4.0
        StorageUtil.SetFloatValue(akWorker, KeyStandX(), x)
        StorageUtil.SetFloatValue(akWorker, KeyStandY(), y)
        if !still
            return
        endIf
        Float angle = akSpot.GetAngleZ()
        Float turn = akWorker.GetAngleZ() - angle
        if Math.abs(turn) > 10.0 && Math.abs(turn) < 350.0
            akWorker.SetAngle(0.0, 0.0, angle)
        endIf
        Int poseMod = PoseMod()
        Faction fishing = FishingFaction()
        if poseMod < 0 || !fishing
            StorageUtil.SetIntValue(akWorker, KeyFishOff(), 1)
            Debug.Trace("WOSK-PALE-FISH pose=standing rod=none why=OpenAnimationReplacer not installed worker=" + akWorker)
            return
        endIf
        if !animated
            return
        endIf
        akWorker.AddToFaction(fishing)
        StorageUtil.SetIntValue(akWorker, KeyHeld(), 1)
        StorageUtil.SetFloatValue(akWorker, KeyPoseAt(), now)
        _HideCarriedRod(akWorker)
        Bool posed = akWorker.PlayIdle(RodPose())
        Debug.Trace("WOSK-PALE-FISH pose=own clip replacer=" + poseMod + " worker=" + akWorker + " spot=" + akSpot + " dist=" + akWorker.GetDistance(akSpot) + " angle=" + angle + " played=" + posed)
        return
    endIf
    if Math.abs(x - StorageUtil.GetFloatValue(akWorker, KeyStandX(), x)) > 48.0 || Math.abs(y - StorageUtil.GetFloatValue(akWorker, KeyStandY(), y)) > 48.0
        Stop(akWorker, "moved off the place")
        return
    endIf
    _HideCarriedRod(akWorker)
    Float waited = now - StorageUtil.GetFloatValue(akWorker, KeyPoseAt(), now)
    if RodInHands(akWorker)
        if held == 1
            StorageUtil.SetIntValue(akWorker, KeyHeld(), 2)
            Debug.Trace("WOSK-PALE-FISH rod=in hand worker=" + akWorker + " afterSeconds=" + waited)
        endIf
        StorageUtil.UnsetIntValue(akWorker, KeyTries())
        StorageUtil.SetFloatValue(akWorker, KeyPoseAt(), now)
        return
    endIf
    if waited < 0.0 || !animated
        StorageUtil.SetFloatValue(akWorker, KeyPoseAt(), now)
    elseIf waited >= 5.0
        Int tries = StorageUtil.GetIntValue(akWorker, KeyTries(), 0) + 1
        if tries >= 3
            Debug.Trace("WOSK-PALE-FISH pose=standing rod=none why=no rod in the hands after " + tries + " tries worker=" + akWorker, 1)
            Stop(akWorker, "no rod in the hands")
            StorageUtil.SetIntValue(akWorker, KeyFishOff(), 1)
            return
        endIf
        StorageUtil.SetIntValue(akWorker, KeyTries(), tries)
        StorageUtil.SetFloatValue(akWorker, KeyPoseAt(), now)
        Bool again = akWorker.PlayIdle(RodPose())
        Debug.Trace("WOSK-PALE-FISH pose=again try=" + tries + " played=" + again + " worker=" + akWorker)
    endIf
EndFunction

; The rod she carries hangs at the waist: with the other one in her hands she
; would have two.
Function _HideCarriedRod(Actor akWorker) global
    WOSK_Outfits.RemoveRod(akWorker)
EndFunction

Function _StopFishing(Actor akWorker, string asWhy) global
    ObjectReference old = StorageUtil.PluckFormValue(akWorker, KeyOldRod(), None) as ObjectReference
    if old
        old.Disable(false)
        old.Delete()
        StorageUtil.UnsetFloatValue(akWorker, "WOSK_FishRodAt")
        StorageUtil.UnsetIntValue(akWorker, "WOSK_FishRodStep")
        Debug.Trace("WOSK-PALE-FISH old rod=gone ref=" + old + " worker=" + akWorker)
    endIf
    Int held = StorageUtil.PluckIntValue(akWorker, KeyHeld(), 0)
    StorageUtil.UnsetFloatValue(akWorker, KeyPoseAt())
    StorageUtil.UnsetIntValue(akWorker, KeyTries())
    StorageUtil.UnsetFloatValue(akWorker, KeyHands())
    StorageUtil.UnsetFloatValue(akWorker, KeyStandX())
    StorageUtil.UnsetFloatValue(akWorker, KeyStandY())
    Bool there = akWorker.Is3DLoaded() && !akWorker.IsDead()
    if (held > 0 || old) && there && !akWorker.IsInCombat()
        akWorker.PlayIdle(StopPose())
        if held > 0
            ; The way out of the pose is ours too: the replacer reads the faction
            ; when that clip starts.
            Utility.WaitMenuMode(0.3)
        endIf
    endIf
    if held <= 0
        if old && !akWorker.IsDead()
            WOSK_Outfits.WearRod(akWorker, "fisher")
        endIf
        return
    endIf
    ; The clip lets go of the rod by itself; asked again for the ways out in which
    ; it does not play.
    if akWorker.Is3DLoaded()
        Debug.SendAnimationEvent(akWorker, "AnimObjectUnequip")
    endIf
    Faction fishing = FishingFaction()
    if fishing
        akWorker.RemoveFromFaction(fishing)
    endIf
    if !akWorker.IsDead()
        WOSK_Outfits.WearRod(akWorker, "fisher")
    endIf
    Debug.Trace("WOSK-PALE-FISH rod=gone why=" + asWhy + " worker=" + akWorker)
EndFunction

; ---------------------------------------------------------------------------
; Mining
; ---------------------------------------------------------------------------

Bool Function IsMining(Actor akWorker) global
    return akWorker && StorageUtil.GetFormValue(akWorker, KeyFurniture(), None) != None
EndFunction

; One look at the miner. True while the pickaxe owns his orders (its package and
; the link); false leaves him to the caller, who keeps him walking to the marker
; or standing on it.
Bool Function MineTick(Actor akWorker, ObjectReference akSpot) global
    if !akWorker || !akSpot
        return false
    endIf
    if !akWorker.Is3DLoaded() || akWorker.IsDead() || akWorker.IsInCombat()
        Stop(akWorker, "not there")
        StorageUtil.UnsetIntValue(akWorker, KeyMineOff())
        return false
    endIf
    ObjectReference furn = StorageUtil.GetFormValue(akWorker, KeyFurniture(), None) as ObjectReference
    Float now = Utility.GetCurrentRealTime()
    if !furn
        if StorageUtil.GetIntValue(akWorker, KeyMineOff(), 0) == 1
            return false
        endIf
        return _StartMining(akWorker, akSpot, now)
    endIf
    ObjectReference inUse = akWorker.GetFurnitureReference()
    if inUse == furn
        if StorageUtil.GetIntValue(akWorker, KeyMineSeen(), 0) == 0
            StorageUtil.SetIntValue(akWorker, KeyMineSeen(), 1)
            Debug.Trace("WOSK-PALE-MINE furniture=ours ref=" + furn + " base=" + furn.GetBaseObject() + " worker=" + akWorker + " sit=" + akWorker.GetSitState() + " afterSeconds=" + (now - StorageUtil.GetFloatValue(akWorker, KeyMineAt(), now)))
        endIf
        StorageUtil.SetFloatValue(akWorker, KeyMineAt(), now)
        return true
    endIf
    if inUse && FurnitureFor(inUse)
        ; The vanilla marker pays ore to whoever sits on it: never that one.
        _GiveUp(akWorker, "vanilla marker " + inUse)
        return false
    endIf
    Float waited = now - StorageUtil.GetFloatValue(akWorker, KeyMineAt(), now)
    if waited < 0.0
        StorageUtil.SetFloatValue(akWorker, KeyMineAt(), now)
    elseIf waited >= 60.0
        _GiveUp(akWorker, "not seated in 60 s, furniture=" + inUse + " package=" + akWorker.GetCurrentPackage())
        return false
    endIf
    return true
EndFunction

Bool Function _StartMining(Actor akWorker, ObjectReference akSpot, Float afNow) global
    if akWorker.GetParentCell() != akSpot.GetParentCell() && (!akWorker.GetWorldSpace() || akWorker.GetWorldSpace() != akSpot.GetWorldSpace())
        return false
    endIf
    if akWorker.GetDistance(akSpot) > 400.0
        return false
    endIf
    Form base = FurnitureFor(akSpot)
    Package pack = MinePackage()
    if !base || !pack
        StorageUtil.SetIntValue(akWorker, KeyMineOff(), 1)
        Debug.Trace("WOSK-PALE-MINE furniture=none spot=" + akSpot + " base=" + akSpot.GetBaseObject() + " package=" + pack + " worker=" + akWorker + " - he stands", 1)
        return false
    endIf
    Sweep(akWorker, true)
    ; At the marker as the load order left it, not at coordinates of our own.
    ObjectReference furn = akSpot.PlaceAtMe(base, 1, true, true)
    if !furn
        return false
    endIf
    StorageUtil.SetFormValue(akWorker, KeyFurniture(), furn)
    StorageUtil.SetFloatValue(akWorker, KeyMineAt(), afNow)
    StorageUtil.UnsetIntValue(akWorker, KeyMineSeen())
    furn.MoveTo(akSpot)
    furn.Enable(false)
    WOSK_Native.SetLinkedRef(akWorker, furn, _Link())
    ActorUtil.AddPackageOverride(akWorker, pack, 35, 0)
    akWorker.EvaluatePackage()
    Debug.Trace("WOSK-PALE-MINE furniture=placed ref=" + furn + " base=" + base + " spot=" + akSpot + " worker=" + akWorker + " dist=" + akWorker.GetDistance(akSpot) + " package=" + akWorker.GetCurrentPackage())
    return true
EndFunction

Function _GiveUp(Actor akWorker, string asWhy) global
    StorageUtil.SetIntValue(akWorker, KeyMineOff(), 1)
    Debug.Trace("WOSK-PALE-MINE furniture=refused why=" + asWhy + " worker=" + akWorker + " - he stands", 1)
    _StopMining(akWorker, "gave up")
EndFunction

Function _StopMining(Actor akWorker, string asWhy) global
    ObjectReference furn = StorageUtil.PluckFormValue(akWorker, KeyFurniture(), None) as ObjectReference
    StorageUtil.UnsetFloatValue(akWorker, KeyMineAt())
    StorageUtil.UnsetIntValue(akWorker, KeyMineSeen())
    if !furn
        return
    endIf
    Package pack = MinePackage()
    if pack
        ActorUtil.RemovePackageOverride(akWorker, pack)
    endIf
    ; Only while the link is still ours: the road home may have it by now.
    if akWorker.GetLinkedRef(_Link()) == furn
        WOSK_Native.SetLinkedRef(akWorker, None, _Link())
    endIf
    if akWorker.Is3DLoaded() && !akWorker.IsDead() && !akWorker.IsInCombat() && akWorker.GetFurnitureReference() == furn
        ; Seated: he gets up by himself first (Sweep takes the piece away).
        StorageUtil.SetFormValue(akWorker, KeyLeaving(), furn)
        StorageUtil.SetFloatValue(akWorker, KeyLeavingAt(), Utility.GetCurrentRealTime())
        akWorker.EvaluatePackage()
    else
        furn.Disable(false)
        furn.Delete()
    endIf
    Debug.Trace("WOSK-PALE-MINE furniture=gone why=" + asWhy + " worker=" + akWorker)
EndFunction

; Takes away the piece he was getting up from, once he is out of it (or out of
; sight, or 15 s later). abNow does not wait.
Function Sweep(Actor akWorker, Bool abNow = false) global
    if !akWorker
        return
    endIf
    ObjectReference furn = StorageUtil.GetFormValue(akWorker, KeyLeaving(), None) as ObjectReference
    if !furn
        return
    endIf
    Float waited = Utility.GetCurrentRealTime() - StorageUtil.GetFloatValue(akWorker, KeyLeavingAt(), 0.0)
    if !abNow && akWorker.Is3DLoaded() && !akWorker.IsDead() && akWorker.GetFurnitureReference() == furn && waited >= 0.0 && waited < 15.0
        return
    endIf
    StorageUtil.UnsetFormValue(akWorker, KeyLeaving())
    StorageUtil.UnsetFloatValue(akWorker, KeyLeavingAt())
    furn.Disable(false)
    furn.Delete()
EndFunction

; ---------------------------------------------------------------------------
; The way out of both
; ---------------------------------------------------------------------------

; End of the work, combat, death, cancel, unload, load of a save. Nothing of ours
; stays in the world nor in his orders.
Function Stop(Actor akWorker, string asWhy) global
    if !akWorker
        return
    endIf
    _StopFishing(akWorker, asWhy)
    _StopMining(akWorker, asWhy)
EndFunction

; The same, with no waiting for him to get up and the refusals forgotten.
Function Reset(Actor akWorker, string asWhy) global
    if !akWorker
        return
    endIf
    Stop(akWorker, asWhy)
    Sweep(akWorker, true)
    StorageUtil.UnsetIntValue(akWorker, KeyMineOff())
    StorageUtil.UnsetIntValue(akWorker, KeyFishOff())
EndFunction
